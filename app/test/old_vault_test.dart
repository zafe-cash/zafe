import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/features/onboarding/setup_words.dart' show kGetBackIn;
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/app.dart';
import 'package:zafe/src/core/security/app_lock.dart';
import 'package:zafe/src/core/storage/old_vault.dart';
import 'package:zafe/src/core/storage/vault_summaries.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/notifications/vault_watch.dart';
import 'package:zafe/src/providers/other_vaults_waiting_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/old_vault.dart';

import 'support/old_phone.dart';

const _words =
    'orbit velvet canyon lantern meadow flame harbor quiet sketch tunnel amber violin';

const _started = ['setup', 'grants', 'garden', 'moved'];

void main() {
  late OldPhone phone;
  setUpAll(() async => phone = await OldPhone.start());
  tearDownAll(() => phone.dispose());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<ProviderContainer> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final container = (await tester.runAsync(phone.launch))!;
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ZafeApp()),
    );
    addTearDown(() => tester.pumpWidget(const SizedBox()));
    await settle(tester);
    return container;
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    if (find.text(text).evaluate().isEmpty) {
      await tester.scrollUntilVisible(find.text(text), 200);
    }
    await tester.ensureVisible(find.text(text).last);
    await tester.pump();
    await tester.tap(find.text(text).last);
    await settle(tester);
  }

  for (final (vault, name, title) in const [
    ('grants', 'Grants', 'Move this money out soon'),
    ('setup', 'Treasury', 'This setup can\'t be finished here'),
  ]) {
    testWidgets('$name opens on its own page and stays untouched', (t) async {
      late Map<String, String> before;
      await t.runAsync(() async {
        await phone.updatedFrom0131(vaults: [vault], active: vault);
        before = await phone.kept();
      });
      expect(before, isNotEmpty);
      final container = await open(t);
      expect(find.text(title), findsOneWidget);
      expect(find.text(name), findsWidgets);
      await t.runAsync(() async {
        await container.read(vaultProvider.notifier).sync();
        await container
            .read(vaultProvider.notifier)
            .removeVault(phone.vault(vault));
        await container
            .read(vaultProvider.notifier)
            .abandonSetup(phone.vault(vault));
        await container
            .read(vaultProvider.notifier)
            .cancelSetup(phone.vault(vault));
        await checkVaultAndNotify();
        await checkVaultAndNotify();
        expect(await phone.kept(), before);
      });
      expect(phone.notified, isEmpty);
      expect(phone.diagnostics(), isEmpty);
    });
  }

  testWidgets('a recovery that was under way is shown, not lost', (t) async {
    late Map<String, String> before;
    await t.runAsync(() async {
      await phone.updatedFrom0131(vaults: [], recovering: true);
      before = await phone.kept();
    });
    expect(before.keys, contains('secure:zafe_recovery_identity'));
    final container = await open(t);
    expect(find.text('This recovery can\'t be finished here'), findsOneWidget);
    await t.runAsync(() async {
      await checkVaultAndNotify();
      expect(await phone.kept(), before);
      await container
          .read(vaultProvider.notifier)
          .removeOldVault(kOldRecoveryId);
      expect(await phone.kept(), isEmpty);
    });
    expect(container.read(vaultProvider).landing, '/welcome');
  });

  testWidgets('a new vault can be added beside an old one', (t) async {
    await t.runAsync(
      () => phone.updatedFrom0131(vaults: ['grants'], active: 'grants'),
    );
    final container = await open(t);
    await tapText(t, 'Add a new vault');
    expect(find.text('Create a vault'), findsOneWidget);
    expect(container.read(vaultProvider).isAdding, isTrue);
    await t.runAsync(
      () => container.read(vaultProvider.notifier).cancelAddVault(),
    );
    expect(container.read(vaultProvider).landing, '/old-vault');
  });

  test('old vaults sit in the list beside a new one', () async {
    await phone.updatedFrom0131(vaults: _started, alsoNew: true);
    final container = await phone.launch();
    addTearDown(container.dispose);
    final state = container.read(vaultProvider);
    expect(state.vaults, hasLength(5));
    expect(state.activeId, newVaultId);
    expect(state.landing, '/home');
    for (final v in state.vaults.where((v) => v.old != null)) {
      expect([v.identity, v.invite, v.material, v.view], everyElement(isNull));
      expect(v.ready || v.usable || v.linked, isFalse);
    }
    container.listen(otherVaultsWaitingProvider, (_, _) {});
    expect(await container.read(otherVaultsWaitingProvider.future), isFalse);
  }, skip: bridgeLibrary != null);

  test('background checks skip old vaults and still reach new ones', () async {
    await phone.updatedFrom0131(vaults: _started, alsoNew: true);
    final before = await phone.kept();
    phone.api.calls.clear();
    phone.api.checked.clear();
    await checkVaultAndNotify();
    expect(phone.api.checked, [newMaterial, newMaterial]);
    expect(
      phone.api.calls.where((c) => c.contains('VaultBalance')),
      hasLength(1),
    );
    expect(phone.api.calls.where((c) => c.contains('SetupStep')), isEmpty);
    expect(await phone.kept(), before);
    expect(phone.notified, isEmpty);
    expect(phone.diagnostics(), isEmpty);
  }, skip: bridgeLibrary != null);

  test('removing an old vault takes only what belongs to it', () async {
    await phone.updatedFrom0131(vaults: _started, active: 'grants');
    final before = await phone.kept();
    final container = await phone.launch();
    addTearDown(container.dispose);
    final id = phone.vault('grants');
    await container.read(vaultProvider.notifier).removeOldVault(id);
    expect(await phone.kept(), {
      for (final MapEntry(:key, :value) in before.entries)
        if (!key.contains(id)) key: value,
    });
    expect([
      for (final f in phone.support.listSync(recursive: true))
        if (f.path.contains(id)) f.path,
    ], isEmpty);
    expect(container.read(vaultProvider).vaults, hasLength(3));
  });

  testWidgets('the page says to move the money, and how', (t) async {
    await t.runAsync(
      () => phone.updatedFrom0131(vaults: ['grants'], active: 'grants'),
    );
    await open(t);
    for (final line in [
      'could lose money left in it',
      'Restore the backup in Zafe $kLastOldVersion',
      'if 2 other signers still have',
      'Nothing on this phone was deleted',
    ]) {
      final text = find.textContaining(line);
      if (text.evaluate().isEmpty) await t.scrollUntilVisible(text, 200);
      expect(text, findsOneWidget, reason: line);
    }
  });

  testWidgets('remove asks first, and says what is lost', (t) async {
    await t.runAsync(
      () => phone.updatedFrom0131(vaults: ['grants'], active: 'grants'),
    );
    await open(t);
    await tapText(t, 'Remove');
    expect(find.textContaining('No backup was made'), findsOneWidget);
    await tapText(t, 'Keep it');
    await t.runAsync(() async {
      expect((await phone.kept()).keys, contains(contains('_material')));
      await VaultSummaries.write(phone.vault('grants'), backedUp: true);
    });
    await settle(t);
    await tapText(t, 'Remove');
    expect(find.textContaining('Only your backup'), findsOneWidget);
  });

  test('app settings from 0.1.31 still read', () async {
    await phone.updatedFrom0131(
      vaults: ['grants'],
      prefs: {
        'zafe_app_lock': 'fiveMinutes',
        'zafe_privacy_mode_enabled': true,
        'zafe_use_tor': true,
      },
    );
    final boot = await VaultBootstrap.load();
    expect(boot.appLock, AppLockDelay.fiveMinutes);
    expect(boot.privacyMode, isTrue);
    expect(boot.useTor, isTrue);
  });

  test('a backup keeps every key, and this version names it as old', () async {
    await phone.updatedFrom0131(vaults: _started, active: 'grants');
    final before = await phone.kept();
    final out = Platform.environment['ZAFE_OLD_BACKUPS'];
    for (final name in ['grants', 'garden', 'moved']) {
      final stored = await ZafeSecureStore.instance.read(phone.vault(name));
      final old = stored.old!;
      expect(old.canBackUp, isTrue);
      final backup = await exportOldVaultBackup(
        seeds: old.identity!,
        material: old.material!,
        invite: old.invite!,
        defaultRelay: 'https://relay.example',
        names: const [],
        passphrase: _words,
      );
      expect(isOldBackup(data: backup.bytes), isTrue);
      expect(isOldBackup(data: utf8.encode(backup.text)), isTrue);
      if (out != null) {
        File('$out/$name.zafebackup').writeAsBytesSync(backup.bytes);
        File('$out/$name.words').writeAsStringSync(_words);
      }
    }
    expect(await phone.kept(), before);
  }, skip: needsBridge);

  testWidgets('an old invite or backup ends in a clear sentence', (t) async {
    await t.runAsync(
      () => phone.updatedFrom0131(vaults: ['grants'], active: 'grants'),
    );
    await open(t);
    await tapText(t, 'Add a new vault');
    await tapText(t, 'Join with an invite');
    final invite = phone.secure['zafe_vault_${phone.vault('setup')}_invite']!;
    await t.enterText(find.byType(EditableText).first, invite);
    await settle(t);
    expect(find.text(kOldInviteMessage), findsOneWidget);
    await t.binding.handlePopRoute();
    await settle(t);
    await tapText(t, kGetBackIn);
    final text = 'zafe-backup-v1:$oldBackupText';
    await t.enterText(find.byType(EditableText).first, text);
    await settle(t);
    expect(find.text(kOldBackupMessage), findsOneWidget);
  });

  test('codes from earlier versions get a sentence, new ones do not', () {
    for (final text in [
      'zafe-invite-v3:00ff',
      'Join us: zafe://join?invite=zafe-invite-v2:00ff',
      'https://zafe.cash/join#zafe-invite-v3:00ff',
    ]) {
      expect(oldCodeMessage(text), kOldInviteMessage, reason: text);
    }
    for (final text in ['zafe-seat-v1:00', 'code zafe-recover-v1:00']) {
      expect(oldCodeMessage(text), kOldSeatCodeMessage, reason: text);
    }
    for (final text in ['zafe-invite-v4:00', 'zafe-join-v2:00', 'hello']) {
      expect(oldCodeMessage(text), isNull, reason: text);
    }
  });

  test('only what 0.1.31 could write counts as old', () {
    Uint8List tagged(int tag) =>
        Uint8List.fromList([tag & 0xff, tag >> 8, 1, 2]);
    expect([1, 2].map(tagged).map(isOldMaterial), everyElement(isTrue));
    expect(
      [0, 3, 4, 5, 257, 258].map(tagged).map(isOldMaterial),
      everyElement(isFalse),
    );
    expect(isOldMaterial(Uint8List(0)), isFalse);
  });
}
