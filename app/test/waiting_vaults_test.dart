import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/app.dart';
import 'package:zafe/src/core/storage/join_invite.dart';
import 'package:zafe/src/core/storage/vault_summaries.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/vaults/manage_vaults_screen.dart';
import 'package:zafe/src/features/vaults/vault_switcher_sheet.dart';
import 'package:zafe/src/notifications/notification_primer.dart';
import 'package:zafe/src/providers/app_notices_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/link.dart' as link_api;
import 'package:zafe/src/rust/api/members.dart' as members_api;
import 'package:zafe/src/rust/api/vault.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';

import 'support/desktop.dart' show offLinux, onLinux;
import 'support/fakes.dart';
import 'support/payments.dart';

class _Api extends FakeApi {
  final kept = <String, String>{};
  final mayExist = <String>{};

  @override
  Future<String?> crateApiDesktopStoreDesktopStoreRead({
    required String key,
  }) async => kept[key];

  @override
  Future<void> crateApiDesktopStoreDesktopStoreWrite({
    required String key,
    required String value,
  }) async => kept[key] = value;

  @override
  Future<void> crateApiDesktopStoreDesktopStoreDelete({
    required String key,
  }) async => kept.remove(key);

  @override
  String crateApiVaultIdentityPublicKey({required List<int> seeds}) => me;

  @override
  rust.InviteInfo crateApiVaultParseInvite({required String invite}) {
    if (!invite.trim().startsWith('zafe-invite-v4')) {
      throw const ZafeError(
        kind: ZafeErrorKind.invalidInput,
        message: 'not an invite',
        endpoint: ZafeEndpoint.relay,
      );
    }
    return const rust.InviteInfo(
      vaultId: 'a',
      name: 'Family',
      threshold: 2,
      members: 3,
      creatorHex: maya,
      relayUrl: 'https://relay.example.org',
    );
  }

  @override
  rust.HeldIds crateApiVaultHeldVaultIds({required List<int> material}) =>
      const rust.HeldIds(current: 'ready', earlier: []);

  @override
  rust.VaultSummary crateApiVaultVaultSummary({required List<int> material}) =>
      const rust.VaultSummary(
        vaultId: 'ready',
        name: 'Grants',
        network: 'main',
        threshold: 2,
        members: members3,
      );

  String? joinWords;
  Uint8List? joined;
  final said = <String>[];

  @override
  Future<members_api.JoinStep> crateApiMembersJoinStep({
    required List<int> seeds,
    required String invite,
    required String stateDir,
    required String confirmedWords,
  }) async {
    said.add(confirmedWords);
    return members_api.JoinStep(
      peers: [
        members_api.JoinPeer(member: maya, isProposer: true, words: joinWords),
      ],
      wordsConfirmed: confirmedWords.isNotEmpty,
      material: confirmedWords.isEmpty ? null : joined,
    );
  }

  @override
  Future<bool> crateApiVaultVaultMayExist({required String stateDir}) async =>
      mayExist.any((id) => stateDir.contains('/vaults/$id/'));

  @override
  Future<List<link_api.LinkedComputer>> crateApiLinkLinkedComputers({
    required List<int> seeds,
    required List<int> material,
  }) async => const [];
}

final _setupKey = List<int>.filled(32, 1);
final _otherKey = List<int>.filled(32, 2);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _Api();
  final support = Directory.systemTemp.createTempSync('zafe-review12b');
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
    api.kept.clear();
    api.mayExist.clear();
    api.said.clear();
    api.joinWords = null;
    api.joined = null;
    VaultSummaries.forgetQueue();
  });
  tearDownAll(() => support.deleteSync(recursive: true));

  Future<ProviderContainer> open(String activeId) async {
    final c = ProviderContainer(
      overrides: [
        vaultBootstrapProvider.overrideWithValue(
          VaultBootstrap(
            activeId: activeId,
            vaults: await ZafeSecureStore.instance.readAll(),
          ),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<ProviderContainer> withPending(
    WidgetTester tester,
    String invite,
  ) async => (await tester.runAsync(() async {
    final store = ZafeSecureStore.instance;
    await store.add(
      id: 'ready',
      identity: _otherKey,
      invite: 'zafe-invite-v4:00',
    );
    await store.change((keys) => keys.writeMaterial('ready', [7], over: null));
    await store.add(id: 'pending', identity: _setupKey, invite: invite);
    return open('ready');
  }))!;

  Future<void> show(
    WidgetTester tester,
    ProviderContainer c,
    Widget child,
  ) async {
    final router = GoRouter(
      initialLocation: '/',
      routes: [GoRoute(path: '/', builder: (_, _) => child)],
    );
    addTearDown(router.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 1200);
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
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Widget switcher() => Builder(
    builder: (context) => TextButton(
      onPressed: () => showVaultSwitcher(context),
      child: const Text('Open'),
    ),
  );

  Future<List<Object>> errorsWhile(Future<void> Function() act) async {
    final errors = <Object>[];
    final before = FlutterError.onError;
    FlutterError.onError = (d) => errors.add(d.exception);
    try {
      await act();
    } finally {
      FlutterError.onError = before;
    }
    return errors;
  }

  for (final (what, invite) in [
    ('a setup', 'zafe-invite-v4:00'),
    ('a join to a running vault', 'zafe-join-v2:00'),
    ('an invite nobody can read', 'zafe-invite-v99'),
  ]) {
    testWidgets('$what waiting shows in the vault switcher', (tester) async {
      final c = await withPending(tester, invite);
      final errors = await errorsWhile(() async {
        await show(tester, c, switcher());
        await tester.tap(find.text('Open'));
        await settleTaps(tester);
      });
      final rows = find.textContaining('Setting up').evaluate().length;
      await tester.pumpWidget(const SizedBox.shrink());
      expect(errors, isEmpty);
      expect(rows, 1);
    });

    testWidgets('$what waiting shows in Manage vaults', (tester) async {
      final c = await withPending(tester, invite);
      final errors = await errorsWhile(
        () => show(tester, c, const ManageVaultsScreen()),
      );
      final rows = find.textContaining('Setting up').evaluate().length;
      await tester.pumpWidget(const SizedBox.shrink());
      expect(errors, isEmpty);
      expect(rows, 1);
    });
  }

  Future<ProviderContainer> signedSetup() async {
    final store = ZafeSecureStore.instance;
    await store.add(id: 'a', identity: _setupKey, invite: 'zafe-invite-v4:00');
    await JoinWords.write('a', 'words of a');
    api.mayExist.add('a');
    return open('a');
  }

  Future<void> tryTo(Future<void> Function() act) async {
    try {
      await act();
    } catch (_) {}
    await pumpEventQueue(times: 200);
  }

  test('linking never replaces the key of a signed setup', () async {
    final c = await signedSetup();
    await expectLater(
      c
          .read(vaultProvider.notifier)
          .addLinkedVault(vaultId: 'a', identity: _otherKey, view: [9]),
      throwsA(isA<UnfinishedHere>().having((e) => e.vaultId, 'vault', 'a')),
    );
    expect((await ZafeSecureStore.instance.read('a')).identity, _setupKey);
  });

  test('the store itself never writes over a signer key', () async {
    await signedSetup();
    final store = ZafeSecureStore.instance;
    await expectLater(
      store.add(id: 'a', identity: _otherKey, invite: 'zafe-invite-v4:00'),
      throwsA(isA<KeyIsHere>()),
    );
    await expectLater(
      store.addLinked(id: 'a', identity: _otherKey, view: [9]),
      throwsA(isA<KeyIsHere>()),
    );
    expect((await store.read('a')).identity, _setupKey);
    await store.addLinked(id: 'l', identity: _setupKey, view: [9]);
    await store.addLinked(id: 'l', identity: _otherKey, view: [9]);
    expect((await store.read('l')).identity, _otherKey);
  });

  for (final (what, invite) in [
    ('a setup', 'zafe-invite-v4:00'),
    ('a join', 'zafe-join-v2:00'),
  ]) {
    for (final isDesk in [false, true]) {
      testWidgets('$what on a ${isDesk ? 'computer' : 'phone'} is left for a '
          'finished vault and found again', (tester) async {
        if (isDesk) onLinux();
        try {
          await withPending(tester, invite);
          final c = (await tester.runAsync(() => open('pending')))!;
          final router = c.read(appRouterProvider);
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = isDesk
              ? const Size(1280, 800)
              : const Size(420, 1200);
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
          Future<void> calmDown() async {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 200)),
            );
            await settleTaps(tester);
          }

          String at() => router.routerDelegate.currentConfiguration.uri.path;
          await calmDown();
          expect(at(), '/setup');
          router.go('/vaults');
          await calmDown();
          expect(at(), '/vaults');
          expect(find.text('Activity'), findsNothing);
          router.go('/setup');
          await calmDown();
          if (isDesk) {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          } else {
            await tester.binding.handlePopRoute();
          }
          await calmDown();
          expect(at(), '/home');
          expect(c.read(vaultProvider).activeId, 'ready');
          final row = find.textContaining(
            RegExp('Setting up|Waiting for the signers'),
            findRichText: true,
          );
          expect(row, findsOneWidget);
          await tester.tap(row);
          await calmDown();
          expect(at(), '/setup');
          expect(c.read(vaultProvider).activeId, 'pending');
          await tester.tap(find.bySemanticsLabel('Back').first);
          await calmDown();
          expect(at(), '/home');
          final kept = await tester.runAsync(
            () => ZafeSecureStore.instance.read('pending'),
          );
          expect(kept!.identity, _setupKey);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(seconds: 30));
        } finally {
          offLinux();
        }
      });
    }
  }

  StoredVault stored(String id, {bool usable = false}) => StoredVault(
    id: id,
    identity: Uint8List(32),
    invite: 'zafe-invite-v4:00',
    material: usable ? Uint8List(1) : null,
  );

  test('a restart opens a vault that works', () {
    final vaults = [
      stored('b', usable: true),
      stored('c', usable: true),
      stored('new'),
    ];
    String? opens(String? saved, String? last) =>
        vaultToOpen(vaults, saved: saved, lastUsed: last);
    expect(opens('new', 'c'), 'c');
    expect(opens('new', null), 'b');
    expect(opens('c', 'b'), 'c');
    expect(
      vaultToOpen([stored('x'), stored('new')], saved: 'new', lastUsed: null),
      'new',
    );
  });

  Future<ProviderContainer> joining() async {
    final store = ZafeSecureStore.instance;
    await store.add(
      id: 'ready',
      identity: _otherKey,
      invite: 'zafe-invite-v4:00',
    );
    await store.change((keys) => keys.writeMaterial('ready', [7], over: null));
    await store.add(
      id: 'pending',
      identity: _setupKey,
      invite: 'zafe-join-v2:00',
    );
    return open('ready');
  }

  test('a join left behind calls for its words, then finishes', () async {
    final c = await joining();
    final vaults = c.read(vaultProvider.notifier);
    await vaults.lookAtWaiting();
    String line() => c.read(vaultProvider).waits['pending']!.line;
    expect(line(), 'Waiting for the signers');
    api.joinWords = 'words of maya';
    await vaults.lookAtWaiting();
    expect(line(), 'Compare safety words');
    expect((await VaultSummaries.read('pending')).actionable, 1);
    expect(api.said, ['', ''], reason: 'nobody confirmed anything yet');
    await JoinWords.write('pending', 'words of maya');
    await vaults.lookAtWaiting();
    expect(line(), 'Waiting for the signers');
    expect((await VaultSummaries.read('pending')).actionable, 0);
    api.joined = Uint8List.fromList([8]);
    await vaults.lookAtWaiting();
    expect(line(), 'Ready. Back up your key.');
    final kept = await ZafeSecureStore.instance.read('pending');
    expect(kept.material, [8]);
    expect(c.read(vaultProvider).activeId, 'ready');
    await vaults.showVault('pending');
    expect(c.read(vaultProvider).waitingElsewhere, isEmpty);
    await pumpEventQueue(times: 300);
  });

  test('an invite back to a vault held here says so', () async {
    final c = await joining();
    await ZafeSecureStore.instance.add(
      id: vaultId,
      identity: _otherKey,
      invite: 'zafe-invite-v4:00',
    );
    await ZafeSecureStore.instance.change(
      (keys) => keys.writeMaterial(vaultId, [7], over: null),
    );
    final vaults = c.read(vaultProvider.notifier);
    await vaults.showVault(vaultId);
    await vaults.joinChange('zafe-join-v2:00');
    expect(
      c.read(appNoticesProvider).single.title,
      '"Grants" is already on this phone',
    );
    await pumpEventQueue(times: 300);
  });

  test('restoring never replaces the key of a signed setup', () async {
    final c = await signedSetup();
    await expectLater(
      c
          .read(vaultProvider.notifier)
          .addRestoredVault(
            vaultId: 'a',
            identity: _otherKey,
            material: [7],
            invite: 'zafe-invite-v4:00',
          ),
      throwsA(isA<UnfinishedHere>()),
    );
    final kept = await ZafeSecureStore.instance.read('a');
    expect(kept.identity, _setupKey);
    expect(kept.material, isNull);
  });

  test('control: linking a vault this device never held works', () async {
    final c = await open('none');
    await tryTo(
      () => c
          .read(vaultProvider.notifier)
          .addLinkedVault(vaultId: 'b', identity: _otherKey, view: [9]),
    );
    expect((await ZafeSecureStore.instance.read('b')).identity, _otherKey);
  });
}
