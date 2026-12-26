import 'dart:async';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/security/device_auth.dart';
import 'package:zafe/src/core/storage/join_invite.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/core/storage/vault_summaries.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/action_button.dart';
import 'package:zafe/src/core/widgets/app_confirm.dart';
import 'package:zafe/src/features/onboarding/setup_of_open_vault.dart';
import 'package:zafe/src/core/security/desktop_secrets.dart'
    show isDesktopPlatform;
import 'package:zafe/src/desktop/desk_unlinked.dart';
import 'package:zafe/src/features/backup/restore_screen.dart';
import 'package:zafe/src/features/vaults/manage_vaults_screen.dart';
import 'package:zafe/src/rust/api/backup.dart' show ImportedVault;
import 'package:zafe/src/features/vaults/vault_actions.dart';
import 'package:zafe/src/notifications/notification_primer.dart';
import 'package:zafe/src/providers/device_lock_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/link.dart' as link_api;
import 'package:zafe/src/rust/api/members.dart' as members_api;
import 'package:zafe/src/rust/api/vault.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';

import '../tool/screens/ui3_kit.dart' show loadFonts;
import 'support/desktop.dart' show offLinux, onLinux;
import 'support/fakes.dart';
import 'support/payments.dart';

class _Api extends FakeApi {
  final steps = <String, Completer<rust.SetupProgress>>{};
  final confirmed = <(String, String)>[];
  Completer<rust.KeysProgress>? keys;
  final mayExist = <String>{};

  @override
  Future<ImportedVault> crateApiBackupImportVaultBackup({
    required List<int> data,
    required String passphrase,
    required List<String> present,
  }) async => ImportedVault(
    vaultId: 'b',
    name: 'Vault b',
    identitySeeds: Uint8List.fromList(List.filled(32, 9)),
    material: Uint8List.fromList([7]),
    invite: 'b',
    names: const [],
    alreadyHere: false,
  );
  String creator = maya;
  Completer<members_api.JoinStep>? join;

  @override
  rust.VaultSummary crateApiVaultVaultSummary({required List<int> material}) =>
      crateApiLinkedLinkedVaultSummary(view: material);

  @override
  rust.VaultSummary crateApiLinkedLinkedVaultSummary({
    required List<int> view,
  }) => const rust.VaultSummary(
    name: 'Vault a',
    vaultId: 'a',
    threshold: 2,
    members: [],
    network: 'main',
  );

  @override
  Future<void> crateApiLinkedUnlinkThisComputer({
    required List<int> seeds,
    required List<int> view,
  }) async {}

  @override
  Future<void> crateApiLinkedForgetLinkedVault({
    required List<int> view,
  }) async {}

  @override
  Future<members_api.JoinStep> crateApiMembersJoinStep({
    required List<int> seeds,
    required String invite,
    required String stateDir,
    required String confirmedWords,
  }) => (join ??= Completer()).future;

  final cancelled = <String>[];
  final kept = <String, String>{};

  @override
  Future<String?> crateApiDesktopStoreDesktopStoreRead({
    required String key,
  }) async => kept[key];

  @override
  Future<void> crateApiDesktopStoreDesktopStoreWrite({
    required String key,
    required String value,
  }) async {
    if (key.endsWith('_material')) await materialWrite?.call();
    kept[key] = value;
  }

  Future<void> Function()? materialWrite;

  @override
  Future<void> crateApiDesktopStoreDesktopStoreDelete({
    required String key,
  }) async => kept.remove(key);

  @override
  String crateApiVaultIdentityPublicKey({required List<int> seeds}) => me;

  @override
  rust.InviteInfo crateApiVaultParseInvite({required String invite}) =>
      rust.InviteInfo(
        vaultId: invite,
        name: 'Vault $invite',
        threshold: 2,
        members: 2,
        creatorHex: creator,
        relayUrl: 'https://relay.example.org',
      );

  @override
  Future<rust.SetupProgress> crateApiVaultSetupStep({
    required List<int> seeds,
    required String invite,
    required String stateDir,
  }) => steps[invite]?.future ?? Future.value(progress('words of $invite now'));

  @override
  Future<rust.KeysProgress> crateApiVaultMakeKeysStep({
    required List<int> seeds,
    required String invite,
    required String stateDir,
    required String confirmedWords,
    String? createToken,
  }) {
    confirmed.add((invite, confirmedWords));
    return (keys ??= Completer()).future;
  }

  @override
  Future<bool> crateApiVaultVaultMayExist({required String stateDir}) async =>
      mayExist.any((id) => stateDir.contains('/vaults/$id/'));

  @override
  Future<bool> crateApiVaultCancelSetup({
    required List<int> seeds,
    required String invite,
  }) async {
    cancelled.add(invite);
    return true;
  }

  @override
  Future<void> crateApiVaultForgetSetup({required String stateDir}) async {}

  @override
  Future<List<link_api.LinkedComputer>> crateApiLinkLinkedComputers({
    required List<int> seeds,
    required List<int> material,
  }) async => const [];
}

final made = rust.KeysProgress(
  material: Uint8List.fromList([7]),
  waitingFor: const [],
  wrong: const [],
  stage: rust.KeysStage.done,
  vaultMayExist: true,
);

rust.SetupProgress progress(String words) => rust.SetupProgress(
  members: const [me, maya],
  sealed: true,
  isCreator: false,
  safetyNumber: words,
  waitingFor: const [],
);

class _Unlock implements DeviceAuthenticator {
  static var passes = true;
  static var asked = 0;

  @override
  Future<bool> hasScreenLock() async => true;

  @override
  Future<bool> authenticate(String reason) async {
    asked++;
    return passes;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _Api();
  final support = Directory.systemTemp.createTempSync('zafe-leaving');
  setUpAll(() {
    RustLib.initMock(api: api);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => support.path,
        );
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({kNotificationsPrimedKey: true});
    FlutterSecureStorage.setMockInitialValues({});
    VaultSummaries.forgetQueue();
    ZafeSecureStore.instance.forgetTurns();
    _Unlock.passes = true;
    _Unlock.asked = 0;
    api.steps.clear();
    api.confirmed.clear();
    api.keys = null;
    api.kept.clear();
    api.materialWrite = null;
    api.mayExist.clear();
    api.cancelled.clear();
    api.creator = maya;
    api.join = null;
  });
  tearDownAll(() => support.deleteSync(recursive: true));

  Future<ProviderContainer> two({bool isAdded = false}) async {
    final store = ZafeSecureStore.instance;
    if (!isAdded) {
      await store.add(id: 'a', identity: Uint8List(32), invite: 'a');
    }
    await store.add(id: 'b', identity: Uint8List(32), invite: 'b');
    final c = ProviderContainer(
      overrides: [
        deviceAuthProvider.overrideWithValue(DeviceAuth(_Unlock())),
        vaultBootstrapProvider.overrideWithValue(
          VaultBootstrap(activeId: 'a', vaults: await store.readAll()),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('a late setup answer stays with its own vault', () async {
    final c = await two();
    final held = api.steps['a'] = Completer();
    final late = c.read(vaultProvider.notifier).setupStep();
    await pumpEventQueue(times: 50);
    await c.read(vaultProvider.notifier).showVault('b');
    held.complete(progress('words of a'));
    await late;
    final v = c.read(vaultProvider);
    expect(v.activeId, 'b');
    expect(v.membership?.safetyNumber, isNot('words of a'));
  });

  Future<GoRouter> show(WidgetTester tester, ProviderContainer c) async {
    final router = GoRouter(
      initialLocation: '/setup',
      routes: [
        GoRoute(path: '/restore', builder: (_, _) => const RestoreScreen()),
        GoRoute(path: '/vaults', builder: (_, _) => const ManageVaultsScreen()),
        GoRoute(path: '/setup', builder: (_, _) => const SetupOfOpenVault()),
        GoRoute(
          path: '/unlinked',
          builder: (_, _) => Scaffold(
            body: DeskUnlinked(vaultId: 'a', on: DateTime(2026, 12, 9)),
          ),
        ),
        for (final p in ['/welcome', '/home', '/backup-prompt'])
          GoRoute(
            path: p,
            builder: (_, _) => Scaffold(body: Text('at $p')),
          ),
      ],
    );
    addTearDown(router.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = isDesktopPlatform
        ? const Size(1280, 800)
        : const Size(420, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp.router(
          routerConfig: router,
          builder: (_, child) =>
              AppTheme(data: AppThemeData.light, child: child!),
        ),
      ),
    );
    return router;
  }

  Future<void> calm(WidgetTester tester, [int n = 20]) async {
    for (var i = 0; i < n; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> reach(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 2000 && finder.evaluate().isEmpty; i++) {
      await calm(tester, 1);
    }
    expect(finder, findsWidgets);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> press(WidgetTester tester, Finder finder) async {
    await reach(tester, finder);
    await tester.tap(finder.first);
    await tester.pump();
  }

  Future<void> comes(WidgetTester tester, bool Function() isSo) async {
    for (var i = 0; i < 2000 && !isSo(); i++) {
      await calm(tester, 1);
    }
    expect(isSo(), isTrue);
  }

  Future<List<int>?> savedMaterial(WidgetTester tester) =>
      tester.runAsync<List<int>?>(
        () async => (await ZafeSecureStore.instance.read('a')).material,
      );

  Future<void> saves(WidgetTester tester) async {
    for (var i = 0; i < 2000 && await savedMaterial(tester) == null; i++) {
      await calm(tester, 1);
    }
    expect(await savedMaterial(tester), [7]);
  }

  Future<bool> hasKey(WidgetTester tester, String id) async =>
      (await tester.runAsync(
        () async => (await ZafeSecureStore.instance.read(id)).identity != null,
      ))!;

  Future<void> loses(WidgetTester tester, String id) async {
    for (var i = 0; i < 2000 && await hasKey(tester, id); i++) {
      await calm(tester, 1);
    }
    expect(await hasKey(tester, id), isFalse);
    await calm(tester);
  }

  Future<ProviderContainer> confirmed(WidgetTester tester) async {
    late ProviderContainer c;
    await tester.runAsync(() async => c = await two());
    await show(tester, c);
    await press(tester, find.text('We both read them. They match.'));
    await calm(tester);
    return c;
  }

  Future<void> finish(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 20));

  rust.KeysProgress waiting({
    List<String> wrong = const [],
    bool mayExist = true,
  }) => rust.KeysProgress(
    waitingFor: const [maya],
    wrong: wrong,
    stage: rust.KeysStage.signatures,
    vaultMayExist: mayExist,
  );

  testWidgets('before this device signs, abandoning deletes the setup', (
    tester,
  ) async {
    api.keys = Completer()..complete(waiting(mayExist: false));
    await confirmed(tester);
    await press(tester, find.text('Abandon setup'));
    await reach(tester, find.text('Abandon "Vault a"?'));
    await tester.tap(find.text('Abandon setup').last);
    await loses(tester, 'a');
    await finish(tester);
  });

  Future<void> deleteInManageVaults(WidgetTester tester) async {
    await press(tester, find.text('Manage vaults'));
    await press(tester, find.bySemanticsLabel('More'));
    await press(tester, find.text('Remove from this phone'));
    await calm(tester);
  }

  Future<void> deleteAgain(WidgetTester tester) async {
    await press(tester, find.bySemanticsLabel('More'));
    await press(tester, find.text('Remove from this phone'));
    await press(tester, find.text('Delete my key'));
  }

  testWidgets('after it signed, only Manage vaults deletes the key', (
    tester,
  ) async {
    api.mayExist.add('a');
    api.keys = Completer()..complete(waiting());
    final c = await confirmed(tester);
    expect(find.text('Abandon setup'), findsNothing);
    await deleteInManageVaults(tester);
    await reach(tester, find.text('Delete your key to "Vault a"?'));
    await reach(tester, find.textContaining('lost for good'));
    await tester.tap(find.text('Keep it'));
    await calm(tester);
    expect(await hasKey(tester, 'a'), isTrue);
    await tester.tap(find.bySemanticsLabel('More').first);
    await press(tester, find.text('Remove from this phone'));
    await calm(tester);
    _Unlock.passes = false;
    await press(tester, find.text('Delete my key'));
    await comes(tester, () => _Unlock.asked == 1);
    await calm(tester);
    expect(await hasKey(tester, 'a'), isTrue, reason: 'not unlocked');
    _Unlock.passes = true;
    await tester.tap(find.bySemanticsLabel('More').first);
    await press(tester, find.text('Remove from this phone'));
    await press(tester, find.text('Delete my key'));
    await loses(tester, 'a');
    expect(_Unlock.asked, 2);
    expect(c.read(vaultProvider).vaults.map((v) => v.id), ['b']);
    expect(api.cancelled, isEmpty);
    await finish(tester);
  });

  testWidgets('a vault finished at the last look is never deleted', (
    tester,
  ) async {
    api.mayExist.add('a');
    api.keys = Completer()..complete(waiting());
    await confirmed(tester);
    await deleteInManageVaults(tester);
    api.keys = Completer()..complete(made);
    await press(tester, find.text('Delete my key'));
    await reach(tester, find.text('at /backup-prompt'));
    expect(await savedMaterial(tester), [7]);
    await finish(tester);
  });

  testWidgets('a computer says what deleting costs, asks, then deletes', (
    tester,
  ) async {
    onLinux();
    try {
      api.mayExist.add('a');
      api.keys = Completer()..complete(waiting());
      final c = (await tester.runAsync(two))!;
      await tester.runAsync(() => JoinWords.write('a', 'words of a now'));
      final router = await show(tester, c);
      router.go('/vaults');
      await press(tester, find.bySemanticsLabel('More'));
      await press(tester, find.text('Remove from this computer'));
      await reach(tester, find.textContaining('lost for good'));
      await tester.tap(find.text('Delete my key'));
      await loses(tester, 'a');
      expect(_Unlock.asked, 1);
      await finish(tester);
    } finally {
      offLinux();
    }
  });

  testWidgets('leaving gives up nothing and the setup goes on', (tester) async {
    api.mayExist.add('a');
    api.keys = Completer()..complete(waiting());
    final c = await confirmed(tester);
    unawaited(c.read(vaultProvider.notifier).switchTo('b'));
    await comes(tester, () => c.read(vaultProvider).activeId == 'b');
    await calm(tester);
    var isLooked = false;
    unawaited(
      c
          .read(vaultProvider.notifier)
          .lookAtWaiting()
          .then((_) => isLooked = true),
    );
    await comes(tester, () => isLooked);
    expect(
      c.read(vaultProvider).waits['a']!.line,
      startsWith('Waiting for 5e1'),
    );
    api.keys = Completer()..complete(made);
    isLooked = false;
    unawaited(
      c
          .read(vaultProvider.notifier)
          .lookAtWaiting()
          .then((_) => isLooked = true),
    );
    await comes(tester, () => isLooked);
    final v = c.read(vaultProvider);
    expect(v.vaults.firstWhere((v) => v.id == 'a').material, [7]);
    expect(v.waits['a']!.line, 'Ready. Back up your key.');
    expect(v.waitingElsewhere.map((v) => v.id), ['a']);
    expect(v.activeId, 'b', reason: 'it never takes over the screen');
    await finish(tester);
  });

  test('a setup left before its safety words calls for them', () async {
    final c = await two();
    await c.read(vaultProvider.notifier).switchTo('b');
    await c.read(vaultProvider.notifier).lookAtWaiting();
    final v = c.read(vaultProvider);
    expect(v.waits['a']!.line, 'Compare safety words');
    expect(v.waits['a']!.asks, isTrue);
    expect((await VaultSummaries.read('a')).actionable, 1);
    expect(api.confirmed, isEmpty);
  });

  testWidgets('restoring over an unfinished setup offers to open it', (
    tester,
  ) async {
    api.mayExist.add('b');
    final c = (await tester.runAsync(two))!;
    final router = await show(tester, c);
    router.go('/restore');
    await reach(tester, find.text('Paste'));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? {'text': 'zafe-backup-v1:WkFGRUJBSwQAAAAAAAAAAAAAAAAA'}
          : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await press(tester, find.text('Paste'));
    await reach(tester, find.byType(EditableText));
    await tester.enterText(find.byType(EditableText).last, 'words');
    await calm(tester);
    await tester.tap(find.text('Restore vault').last);
    await reach(
      tester,
      find.text('This phone has an unfinished setup of this vault'),
    );
    await press(tester, find.text('Open it'));
    await comes(tester, () => c.read(vaultProvider).activeId == 'b');
    final kept = await tester.runAsync(
      () => ZafeSecureStore.instance.read('b'),
    );
    expect(kept!.identity, Uint8List(32));
    expect(kept.material, isNull);
    await finish(tester);
  });

  testWidgets('what deleting costs is read without scrolling', (tester) async {
    await tester.runAsync(loadFonts);
    final body = deletingCosts(threshold: 3, signers: 3);
    await pumpRoute(
      tester,
      location: '/',
      size: const Size(360, 640),
      textScale: 2,
      routes: {
        '/': (_) => Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppConfirm(
              context,
              title: 'Delete your key to "Family savings"?',
              body: body,
              confirmLabel: 'Delete my key',
            ),
            child: const Text('Open'),
          ),
        ),
      },
      overrides: vaultOverrides(items: const [], calls: []),
    );
    await tester.tap(find.text('Open'));
    await settleTaps(tester);
    final shown = find.text(body);
    final words = tester.renderObject<RenderParagraph>(
      find.descendant(of: shown, matching: find.byType(RichText)),
    );
    final line = words
        .getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: body.indexOf('.') + 1),
        )
        .last;
    final view = tester.getRect(
      find.ancestor(of: shown, matching: find.byType(SingleChildScrollView)),
    );
    expect(
      words.localToGlobal(Offset(0, line.bottom)).dy,
      lessThanOrEqualTo(view.bottom),
    );
  });

  for (final (where, size, warnings) in [
    (
      'phone',
      const Size(360, 640),
      {
        'delete': deletingCosts(threshold: 3, signers: 3),
        'remove':
            'This deletes your key from this phone. If fewer than 3 signers keep '
            'theirs, the funds are lost for good. It also unlinks the 2 linked '
            'computers.',
      },
    ),
    (
      'computer',
      const Size(940, 640),
      {'delete': deletingCosts(threshold: 3, signers: 3)},
    ),
  ]) {
    for (final MapEntry(key: what, value: body) in warnings.entries) {
      testWidgets('$where: $what only counts once its end was in view', (
        tester,
      ) async {
        if (where == 'computer') onLinux();
        await tester.runAsync(loadFonts);
        final answers = <bool>[];
        await pumpRoute(
          tester,
          location: '/',
          size: size,
          textScale: 2,
          routes: {
            '/': (_) => Builder(
              builder: (context) => TextButton(
                onPressed: () async => answers.add(
                  await showAppConfirm(
                    context,
                    title: 'Delete your key to "Family savings"?',
                    body: body,
                    confirmLabel: 'Delete my key',
                    cancelLabel: 'Keep it',
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          },
          overrides: vaultOverrides(items: const [], calls: []),
        );
        await tester.tap(find.text('Open'));
        await settleTaps(tester);
        final shown = find.text(body);
        bool endShows() =>
            tester.getRect(shown).bottom <=
            tester
                    .getRect(
                      find
                          .ancestor(
                            of: shown,
                            matching: find.byType(SingleChildScrollView),
                          )
                          .first,
                    )
                    .bottom +
                1;
        expect(endShows(), isFalse, reason: 'this size must need scrolling');
        for (var i = 0; i < 12; i++) {
          final rest = find.text(ActionButton.seeRest);
          if (rest.evaluate().isEmpty) break;
          expect(find.text('Delete my key'), findsNothing);
          await tester.tap(rest);
          await settleTaps(tester);
          expect(answers, isEmpty);
        }
        expect(endShows(), isTrue);
        await tester.tap(find.text('Delete my key'));
        await settleTaps(tester);
        expect(answers, [true]);
        if (where == 'computer') offLinux();
      });
    }
  }

  testWidgets('a vault finished behind the dialog opens instead', (
    tester,
  ) async {
    await confirmed(tester);
    api.mayExist.add('a');
    await press(tester, find.text('Abandon setup'));
    await reach(tester, find.text('Abandon "Vault a"?'));
    api.keys!.complete(made);
    await tester.tap(find.text('Abandon setup').last);
    await reach(tester, find.text('at /backup-prompt'));
    expect(await savedMaterial(tester), [7]);
    expect(await hasKey(tester, 'a'), isTrue);
    await finish(tester);
  });

  testWidgets('a signature sent behind the dialog keeps the key', (
    tester,
  ) async {
    await confirmed(tester);
    await press(tester, find.text('Abandon setup'));
    await reach(tester, find.text('Abandon "Vault a"?'));
    api.mayExist.add('a');
    api.keys!.complete(waiting());
    await tester.tap(find.text('Abandon setup').last);
    await reach(tester, find.text('Manage vaults'));
    expect(await hasKey(tester, 'a'), isTrue);
    await finish(tester);
  });

  testWidgets('a wrong message names its sender and keeps the key', (
    tester,
  ) async {
    api.mayExist.add('a');
    api.keys = Completer()..complete(waiting(wrong: const [maya]));
    await confirmed(tester);
    await reach(tester, find.textContaining('Wrong vault from'));
    await reach(tester, find.textContaining('nobody should pay in'));
    await reach(tester, find.text('Manage vaults'));
    await finish(tester);
  });

  testWidgets('an error after signing keeps trying', (tester) async {
    api.mayExist.add('a');
    final failed = api.keys = Completer<rust.KeysProgress>();
    unawaited(failed.future.then((_) {}, onError: (_) {}));
    failed.completeError(
      ZafeError(
        kind: ZafeErrorKind.verification,
        message: 'differs',
        endpoint: ZafeEndpoint.values.first,
      ),
    );
    await confirmed(tester);
    expect(find.textContaining('start again with a new invite'), findsNothing);
    api.keys = Completer()..complete(made);
    await tester.pump(const Duration(seconds: 3));
    await saves(tester);
    await finish(tester);
  });

  testWidgets('a restarted app goes on without asking for the words again', (
    tester,
  ) async {
    late ProviderContainer c;
    await tester.runAsync(() async {
      c = await two();
      await JoinWords.write('a', 'words of a now');
    });
    api.mayExist.add('a');
    api.keys = Completer()..complete(waiting());
    await show(tester, c);
    await calm(tester);
    expect(find.text('They don\'t match'), findsNothing);
    await reach(tester, find.text('Manage vaults'));
    expect(api.confirmed.first, ('a', 'words of a now'));
    await finish(tester);
  });

  testWidgets('a dialog about one setup never acts on another', (tester) async {
    late ProviderContainer c;
    await tester.runAsync(() async => c = await two());
    final router = await show(tester, c);
    await press(tester, find.text('They don\'t match'));
    await calm(tester);
    await tester.runAsync(() => c.read(vaultProvider.notifier).showVault('b'));
    router.go('/setup');
    await calm(tester);
    final yes = find.text('Abandon setup');
    if (yes.evaluate().isNotEmpty) await tester.tap(yes.last);
    await calm(tester, 40);
    expect(await hasKey(tester, 'a'), isTrue);
    expect(await hasKey(tester, 'b'), isTrue);
    await finish(tester);
  });

  Future<(ProviderContainer, List<void Function()>)> signed() async {
    final c = await two();
    await JoinWords.write('a', 'words of a now');
    api.mayExist.add('a');
    return (c, <void Function()>[]);
  }

  Future<T> withHeldLimits<T>(
    List<void Function()> limits,
    Future<T> Function() act,
  ) => runZoned(
    act,
    zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, after, ring) {
        if (after != const Duration(seconds: 20)) {
          return parent.createTimer(zone, after, ring);
        }
        final held = parent.createTimer(zone, const Duration(days: 1), () {});
        limits.add(() {
          held.cancel();
          ring();
        });
        return held;
      },
    ),
  );

  Future<void> until(bool Function() isSo) async {
    for (var i = 0; i < 20000 && !isSo(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(isSo(), isTrue);
  }

  Future<List<int>?> keyMaterial() async =>
      (await ZafeSecureStore.instance.read('a')).material;

  group('deleting while the vault finishes:', () {
    test('an answer already on its way when the last look starts', () async {
      final (c, _) = await signed();
      final notifier = c.read(vaultProvider.notifier);
      await notifier.switchTo('b');
      final looked = notifier.lookAtWaiting();
      await until(() => api.confirmed.length == 1);
      final deleted = notifier.deleteSetup('a');
      await pumpEventQueue();
      api.keys!.complete(made);
      expect(await deleted, SetupLeft.finished);
      await looked;
      expect(await keyMaterial(), [7]);
      expect(api.confirmed, hasLength(1), reason: 'nothing left to ask');
    });

    test('its material is still being saved when time runs out', () async {
      final (c, limits) = await signed();
      final saved = Completer<void>();
      var isSaving = false;
      api.materialWrite = () {
        isSaving = true;
        return saved.future;
      };
      api.keys = Completer()..complete(made);
      final deleted = withHeldLimits(
        limits,
        () => c.read(vaultProvider.notifier).deleteSetup('a'),
      );
      await until(() => isSaving);
      limits.single();
      await pumpEventQueue();
      saved.complete();
      expect(await deleted, SetupLeft.finished);
      expect(await keyMaterial(), [7]);
    });

    test('its material can\'t be saved', () async {
      final (c, _) = await signed();
      api.materialWrite = () async => throw StateError('no room');
      api.keys = Completer()..complete(made);
      expect(
        await c.read(vaultProvider.notifier).deleteSetup('a'),
        SetupLeft.unsaved,
      );
      expect(
        await c.read(vaultProvider.notifier).deleteSetup('a', unchecked: true),
        SetupLeft.unsaved,
      );
      final stored = await ZafeSecureStore.instance.read('a');
      expect(stored.identity, isNotNull, reason: 'the vault needs this key');
      expect(await JoinWords.read('a'), 'words of a now');
      api.materialWrite = null;
      await c.read(vaultProvider.notifier).switchTo('b');
      await c.read(vaultProvider.notifier).lookAtWaiting();
      expect(await keyMaterial(), [7], reason: 'saved at the next look');
    });

    test('no answer in time deletes nothing, and a late one is kept', () async {
      final (c, limits) = await signed();
      final notifier = c.read(vaultProvider.notifier);
      final deleted = withHeldLimits(limits, () => notifier.deleteSetup('a'));
      await until(() => api.confirmed.length == 1 && limits.length == 1);
      limits.single();
      expect(await deleted, SetupLeft.unchecked);
      expect((await ZafeSecureStore.instance.read('a')).identity, isNotNull);
      api.keys!.complete(made);
      await until(() => api.kept.keys.any((k) => k.endsWith('_material')));
      expect(
        await notifier.deleteSetup('a', unchecked: true),
        SetupLeft.finished,
        reason: 'it finished while the second question was open',
      );
      expect(await keyMaterial(), [7]);
    });

    test('told it is unchecked, deleting again deletes; a late answer brings '
        'nothing back', () async {
      final (c, limits) = await signed();
      final notifier = c.read(vaultProvider.notifier);
      final looked = withHeldLimits(limits, () => notifier.deleteSetup('a'));
      await until(() => api.confirmed.length == 1 && limits.length == 1);
      limits.single();
      expect(await looked, SetupLeft.unchecked);
      expect(await notifier.deleteSetup('a', unchecked: true), SetupLeft.gone);
      api.keys!.complete(made);
      await pumpEventQueue(times: 200);
      final stored = await ZafeSecureStore.instance.read('a');
      expect(stored.identity, isNull);
      expect(stored.material, isNull);
      expect(c.read(vaultProvider).vaults.map((v) => v.id), ['b']);
    });

    test('the server can\'t be reached', () async {
      final (c, _) = await signed();
      final failed = api.keys = Completer<rust.KeysProgress>();
      unawaited(failed.future.then((_) {}, onError: (_) {}));
      failed.completeError(offlineError);
      expect(
        await c.read(vaultProvider.notifier).deleteSetup('a'),
        SetupLeft.unchecked,
      );
      expect((await ZafeSecureStore.instance.read('a')).identity, isNotNull);
    });

    test('its answer is in but its save waits behind the deletion', () async {
      final (c, limits) = await signed();
      final notifier = c.read(vaultProvider.notifier);
      final looked = withHeldLimits(limits, () => notifier.deleteSetup('a'));
      await until(() => api.confirmed.length == 1 && limits.length == 1);
      limits.single();
      expect(await looked, SetupLeft.unchecked);
      final busy = Completer<void>();
      unawaited(ZafeSecureStore.instance.change((_) => busy.future));
      final deleted = notifier.deleteSetup('a', unchecked: true);
      await pumpEventQueue();
      api.keys!.complete(made);
      await pumpEventQueue();
      busy.complete();
      expect(await deleted, SetupLeft.finished);
      expect(await keyMaterial(), [7]);
    });
  });

  for (final isJoin in [false, true]) {
    testWidgets('${isJoin ? 'a join' : 'a setup'} that finishes behind "leaves '
        'the setup" opens instead', (tester) async {
      late ProviderContainer c;
      await tester.runAsync(() async {
        await ZafeSecureStore.instance.add(
          id: 'a',
          identity: Uint8List(32),
          invite: isJoin ? '${kJoinInvitePrefix}a' : 'a',
        );
        c = await two(isAdded: true);
      });
      final router = await show(tester, c);
      router.go('/vaults');
      await press(tester, find.bySemanticsLabel('More'));
      await press(tester, find.text('Remove from this phone'));
      await reach(tester, find.text('This phone leaves the setup.'));
      await tester.runAsync(
        () => c.read(vaultProvider.notifier).replaceMaterial('a', [
          7,
        ], madeFrom: null),
      );
      await press(tester, find.text('Remove from this phone'));
      await reach(tester, find.text(isJoin ? 'at /home' : 'at /backup-prompt'));
      final stored = await tester.runAsync(
        () => ZafeSecureStore.instance.read('a'),
      );
      expect(stored!.identity, isNotNull);
      expect(stored.material, [7]);
      await finish(tester);
    });
  }

  testWidgets('when the server can\'t be asked, it says so and asks again', (
    tester,
  ) async {
    api.mayExist.add('a');
    api.keys = Completer()..complete(waiting());
    await confirmed(tester);
    await deleteInManageVaults(tester);
    final failed = api.keys = Completer<rust.KeysProgress>();
    unawaited(failed.future.then((_) {}, onError: (_) {}));
    failed.completeError(offlineError);
    await press(tester, find.text('Delete my key'));
    await reach(tester, find.text('Couldn\'t check "Vault a"'));
    expect(await hasKey(tester, 'a'), isTrue);
    await press(tester, find.text('Keep it'));
    await calm(tester);
    expect(await hasKey(tester, 'a'), isTrue);
    await deleteAgain(tester);
    await reach(tester, find.text('Couldn\'t check "Vault a"'));
    await press(tester, find.text('Delete anyway'));
    await loses(tester, 'a');
    await finish(tester);
  });

  testWidgets('a vault that can\'t be saved keeps its key and says why', (
    tester,
  ) async {
    api.mayExist.add('a');
    api.keys = Completer()..complete(waiting());
    await confirmed(tester);
    await deleteInManageVaults(tester);
    api
      ..materialWrite = (() async => throw StateError('no room'))
      ..keys = (Completer()..complete(made));
    await press(tester, find.text('Delete my key'));
    await reach(tester, find.text('Couldn\'t save "Vault a"'));
    expect(await hasKey(tester, 'a'), isTrue);
    api.materialWrite = null;
    await press(tester, find.text('Try again'));
    await saves(tester);
    expect(await hasKey(tester, 'a'), isTrue);
    await finish(tester);
  });

  for (final (where, isBackedUp) in [
    ('phone', true),
    ('phone', false),
    ('computer', true),
    ('computer', false),
  ]) {
    testWidgets('$where: removing a finished vault tells of its backup only '
        'when there is none (backed up: $isBackedUp)', (tester) async {
      if (where == 'computer') onLinux();
      try {
        late ProviderContainer c;
        await tester.runAsync(() async {
          await ZafeSecureStore.instance.add(
            id: 'a',
            identity: Uint8List(32),
            invite: 'a',
            material: [7],
          );
          await VaultSummaries.write('a', backedUp: isBackedUp);
          c = await two(isAdded: true);
        });
        final router = await show(tester, c);
        router.go('/vaults');
        await press(tester, find.bySemanticsLabel('More'));
        await press(tester, find.text('Remove from this $where'));
        await reach(tester, find.textContaining('This deletes your key'));
        expect(
          find.textContaining('No backup was made on this $where.'),
          isBackedUp ? findsNothing : findsOneWidget,
        );
        await press(tester, find.text('Keep it'));
        await finish(tester);
        expect(await hasKey(tester, 'a'), isTrue);
      } finally {
        offLinux();
      }
    });
  }

  testWidgets('removing a setup made here says it ends for everyone', (
    tester,
  ) async {
    api.creator = me;
    final c = (await tester.runAsync(two))!;
    final router = await show(tester, c);
    router.go('/vaults');
    await press(tester, find.bySemanticsLabel('More'));
    await press(tester, find.text('Remove from this phone'));
    await reach(tester, find.textContaining('those who joined see that you'));
    expect(find.text('This phone leaves the setup.'), findsNothing);
    await press(tester, find.text('Remove from this phone'));
    await loses(tester, 'a');
    expect(api.cancelled, ['a']);
    await finish(tester);
  });

  for (final where in ['phone', 'computer']) {
    for (final (what, isStored, arrives) in [
      ('keeps a vault saved behind the dialog', true, false),
      ('stops when the vault arrives behind the dialog', false, true),
      ('deletes a join still waiting', false, false),
    ]) {
      testWidgets('$where: leaving from the join screen $what', (tester) async {
        if (where == 'computer') onLinux();
        try {
          late ProviderContainer c;
          await tester.runAsync(() async {
            await ZafeSecureStore.instance.add(
              id: 'a',
              identity: Uint8List(32),
              invite: '${kJoinInvitePrefix}a',
            );
            c = await two(isAdded: true);
          });
          await show(tester, c);
          await comes(tester, () => api.join != null);
          await press(
            tester,
            find.text(where == 'phone' ? 'Leave' : 'Leave this setup'),
          );
          await reach(tester, find.text('This $where leaves the setup.'));
          if (isStored) {
            await tester.runAsync(
              () => ZafeSecureStore.instance.change(
                (keys) => keys.writeMaterial('a', [7], over: null),
              ),
            );
          }
          if (arrives) {
            api.join!.complete(
              members_api.JoinStep(
                peers: const [],
                wordsConfirmed: true,
                material: Uint8List.fromList([7]),
              ),
            );
          } else {
            await press(tester, find.text('Remove from this $where'));
          }
          if (isStored || arrives) {
            await reach(tester, find.text('at /home'));
            expect(find.text('This $where leaves the setup.'), findsNothing);
            expect(await savedMaterial(tester), [7]);
            expect(await hasKey(tester, 'a'), isTrue);
          } else {
            await loses(tester, 'a');
          }
          await finish(tester);
        } finally {
          offLinux();
        }
      });
    }
  }

  for (final becameSigner in [true, false]) {
    testWidgets(
      'an unlinked computer '
      '${becameSigner ? 'that became a signer keeps its key and opens the vault' : 'removes the vault'}',
      (tester) async {
        onLinux();
        try {
          late ProviderContainer c;
          await tester.runAsync(() async {
            await ZafeSecureStore.instance.addLinked(
              id: 'a',
              identity: Uint8List(32),
              view: [5],
            );
            c = await two(isAdded: true);
          });
          final router = await show(tester, c);
          router.go('/unlinked');
          await reach(tester, find.text('Remove vault'));
          if (becameSigner) {
            await tester.runAsync(
              () => ZafeSecureStore.instance.change(
                (keys) => keys.writeMaterial('a', [7], over: null),
              ),
            );
          }
          await press(tester, find.text('Remove vault'));
          if (becameSigner) {
            await reach(tester, find.text('at /home'));
            expect(await savedMaterial(tester), [7]);
            expect(await hasKey(tester, 'a'), isTrue);
            expect(c.read(vaultProvider).activeId, 'a');
          } else {
            await loses(tester, 'a');
          }
          await finish(tester);
        } finally {
          offLinux();
        }
      },
    );
  }

  test('opening the same invite brings the setup back', () async {
    final c = await two();
    api.mayExist.add('a');
    final vaults = c.read(vaultProvider.notifier);
    await vaults.switchTo('b');
    await vaults.joinVault('a');
    expect(c.read(vaultProvider).activeId, 'a');
    expect((await ZafeSecureStore.instance.read('a')).identity, Uint8List(32));
  });
}
