import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/backup/backup_prompt_screen.dart';
import 'package:zafe/src/features/old_vault/old_vault_notice.dart';
import 'package:zafe/src/features/old_vault/old_vault_words.dart';
import 'package:zafe/src/features/settings/settings_screen.dart';
import 'package:zafe/src/notifications/notification_primer.dart';
import 'package:zafe/src/providers/device_lock_provider.dart';
import 'package:zafe/src/providers/relay_move_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/providers/vault_relay.dart';
import 'package:zafe/src/rust/api/vault.dart' show VaultSummary;

class _Vault extends VaultNotifier {
  @override
  VaultState build() => const VaultState(activeId: 'aa');

  void open(String id) => state = VaultState(activeId: id);
}

class _ReadyVault extends VaultNotifier {
  @override
  VaultState build() => const _Ready();
}

class _Ready extends VaultState {
  const _Ready() : super(activeId: 'aa');

  @override
  VaultSummary? get summary => const VaultSummary(
    vaultId: 'aa',
    name: 'Ops fund',
    network: 'test',
    address: 'u1',
    threshold: 2,
    members: ['a', 'b', 'c'],
    birthdayHeight: 2,
  );
}

class _NoMove extends RelayMoveNotifier {
  @override
  RelayMoveView build() => const RelayMoveView();
}

void main() {
  late Directory support;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    support = Directory.systemTemp.createTempSync('zafe_old_vault');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => support.path,
        );
  });

  tearDownAll(() => support.deleteSync(recursive: true));

  test('the words work without a date and name it once there is one', () {
    expect(oldVaultCardBody(null), contains('Your money is safe'));
    expect(oldVaultMoveBody(null), contains('There is no date yet.'));
    expect(oldVaultMoveTitle(null), 'Plan to move it out');
    const end = '1 March 2099';
    expect(oldVaultCardBody(end), contains('by $end.'));
    expect(oldVaultMoveTitle(end), 'Move it out by $end');
    expect(oldVaultMoveBody(end), isNot(contains('no date')));
  });

  test('a date set later shows the notice again', () async {
    final file = File('${support.path}/seen/old_vault_seen.txt');
    expect(await OldVaultSeen.readFrom(file), isFalse);
    await OldVaultSeen.writeTo(file);
    expect(await OldVaultSeen.readFrom(file), isTrue);
    expect(await OldVaultSeen.readFrom(file, end: '1 March 2099'), isFalse);
    await OldVaultSeen.writeTo(file, end: '1 March 2099');
    expect(await OldVaultSeen.readFrom(file, end: '1 March 2099'), isTrue);
  });

  testWidgets('Got it hides the card for this vault only', (tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: OldVaultCard()),
        ),
        GoRoute(
          path: kOldVaultPath,
          builder: (_, _) => const OldVaultNoticeScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);
    final container = ProviderContainer(
      overrides: [vaultProvider.overrideWith(_Vault.new)],
    );
    addTearDown(container.dispose);
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(done(), isTrue);
    }

    bool shows(Finder f) => f.evaluate().isNotEmpty;
    final title = find.text(kOldVaultTitle);
    final page = find.byType(OldVaultNoticeScreen);
    bool settled() => container.read(oldVaultSeenProvider).value != null;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router,
          builder: (_, child) =>
              AppTheme(data: AppThemeData.light, child: child!),
        ),
      ),
    );
    await until(() => shows(title));
    await tester.tap(title);
    await until(() => shows(find.text('Got it')));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Got it'));
    await until(() => !shows(page) && settled() && !shows(title));
    expect(await tester.runAsync(() => OldVaultSeen.read('aa')), isTrue);

    (container.read(vaultProvider.notifier) as _Vault).open('bb');
    await until(() => shows(title));
    (container.read(vaultProvider.notifier) as _Vault).open('aa');
    await until(() => settled() && !shows(title));
  });

  testWidgets(
    'Settings keeps a way back to the page after Got it',
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.linux,
    }),
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = defaultTargetPlatform == TargetPlatform.linux
          ? const Size(1280, 1600)
          : const Size(390, 1600);
      addTearDown(tester.view.reset);
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const SettingsScreen()),
          GoRoute(
            path: kOldVaultPath,
            builder: (_, _) => const Scaffold(body: Text('Notice stand-in')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            vaultProvider.overrideWith(_ReadyVault.new),
            relayMoveProvider.overrideWith(_NoMove.new),
            activeVaultRelayProvider.overrideWithValue(null),
            oldVaultSeenProvider.overrideWith((ref) async => true),
            backupStatusProvider.overrideWith((ref) async => true),
            notificationsEnabledProvider.overrideWith((ref) async => true),
            hasScreenLockProvider.overrideWith((ref) async => true),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            builder: (_, child) =>
                AppTheme(data: AppThemeData.light, child: child!),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text(kOldVaultRow));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Notice stand-in'), findsOneWidget);
    },
  );
}
