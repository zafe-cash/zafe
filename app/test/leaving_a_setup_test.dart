import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/storage/join_invite.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/onboarding/setup_of_open_vault.dart';
import 'package:zafe/src/notifications/notification_primer.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/link.dart' as link_api;
import 'package:zafe/src/rust/api/vault.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';

import 'support/fakes.dart';
import 'support/payments.dart';

class _Api extends FakeApi {
  final steps = <String, Completer<rust.SetupProgress>>{};
  final confirmed = <(String, String)>[];
  Completer<rust.KeysProgress>? keys;
  final mayExist = <String>{};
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
  }) async => kept[key] = value;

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
        creatorHex: maya,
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
    api.steps.clear();
    api.confirmed.clear();
    api.keys = null;
    api.kept.clear();
    api.mayExist.clear();
    api.cancelled.clear();
  });
  tearDownAll(() => support.deleteSync(recursive: true));

  Future<ProviderContainer> two() async {
    final store = ZafeSecureStore.instance;
    await store.add(id: 'a', identity: Uint8List(32), invite: 'a');
    await store.add(id: 'b', identity: Uint8List(32), invite: 'b');
    final c = ProviderContainer(
      overrides: [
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
        GoRoute(path: '/setup', builder: (_, _) => const SetupOfOpenVault()),
        for (final p in ['/welcome', '/home', '/backup-prompt'])
          GoRoute(
            path: p,
            builder: (_, _) => Scaffold(body: Text('at $p')),
          ),
      ],
    );
    addTearDown(router.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 1600);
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

  Future<bool> hasKey(WidgetTester tester, String id) async =>
      (await tester.runAsync(
        () async => (await ZafeSecureStore.instance.read(id)).identity != null,
      ))!;

  Future<ProviderContainer> confirmed(WidgetTester tester) async {
    late ProviderContainer c;
    await tester.runAsync(() async => c = await two());
    await show(tester, c);
    await calm(tester);
    await tester.tap(find.text('We both read them. They match.'));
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
    await tester.tap(find.text('Abandon setup'));
    await calm(tester);
    expect(find.text('Abandon "Vault a"?'), findsOneWidget);
    await tester.tap(find.text('Abandon setup').last);
    await calm(tester, 60);
    expect(await hasKey(tester, 'a'), isFalse);
    await finish(tester);
  });

  testWidgets('after it signed, the key is only put aside', (tester) async {
    api.mayExist.add('a');
    api.keys = Completer()..complete(waiting());
    final c = await confirmed(tester);
    expect(find.text('Abandon setup'), findsNothing);
    await tester.tap(find.text('Set aside'));
    await calm(tester);
    expect(find.text('Set "Vault a" aside?'), findsOneWidget);
    expect(find.textContaining('No keys or funds'), findsNothing);
    await tester.tap(find.text('Set aside').last);
    await calm(tester, 60);
    expect(await hasKey(tester, 'a'), isTrue);
    final v = c.read(vaultProvider);
    expect(v.vaults.map((v) => v.id), ['b']);
    expect(v.aside.map((v) => v.id), ['a']);
    expect(api.confirmed.last.$2, 'words of a now', reason: 'looked once more');
    await finish(tester);
  });

  testWidgets('a vault put aside comes back once it is finished', (
    tester,
  ) async {
    api.mayExist.add('a');
    api.keys = Completer()..complete(waiting());
    final c = await confirmed(tester);
    unawaited(c.read(vaultProvider.notifier).setSetupAside('a'));
    await calm(tester, 60);
    expect(c.read(vaultProvider).aside, isNotEmpty);
    api.keys = Completer()..complete(made);
    unawaited(c.read(vaultProvider.notifier).lookForFinished());
    await calm(tester, 60);
    final v = c.read(vaultProvider);
    expect(v.aside, isEmpty);
    expect(v.vaults.firstWhere((v) => v.id == 'a').material, [7]);
    expect(v.activeId, 'b', reason: 'it never takes over the screen');
    await finish(tester);
  });

  testWidgets('a vault finished behind the dialog opens instead', (
    tester,
  ) async {
    await confirmed(tester);
    api.mayExist.add('a');
    await tester.tap(find.text('Abandon setup'));
    await calm(tester);
    api.keys!.complete(made);
    await tester.tap(find.text('Abandon setup').last);
    await calm(tester, 60);
    final stored = await tester.runAsync(
      () => ZafeSecureStore.instance.read('a'),
    );
    expect(stored!.material, [7]);
    expect(stored.identity, isNotNull);
    expect(find.text('at /backup-prompt'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a signature sent behind the dialog asks again', (tester) async {
    await confirmed(tester);
    await tester.tap(find.text('Abandon setup'));
    await calm(tester);
    api.mayExist.add('a');
    api.keys!.complete(waiting());
    await tester.tap(find.text('Abandon setup').last);
    await calm(tester, 40);
    expect(find.text('Set "Vault a" aside?'), findsOneWidget);
    await tester.tap(find.text('Keep waiting'));
    await calm(tester);
    expect(await hasKey(tester, 'a'), isTrue);
    expect(find.text('Set aside'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a wrong message names its sender and keeps the key', (
    tester,
  ) async {
    api.mayExist.add('a');
    api.keys = Completer()..complete(waiting(wrong: const [maya]));
    await confirmed(tester);
    await calm(tester);
    expect(find.textContaining('Something is wrong with'), findsOneWidget);
    expect(find.textContaining('nobody should pay in'), findsOneWidget);
    expect(find.text('Set aside'), findsOneWidget);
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
    await calm(tester);
    final stored = await tester.runAsync(
      () => ZafeSecureStore.instance.read('a'),
    );
    expect(stored!.material, [7]);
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
    expect(find.text('Set aside'), findsOneWidget);
    expect(api.confirmed.first, ('a', 'words of a now'));
    await finish(tester);
  });

  testWidgets('a dialog about one setup never acts on another', (tester) async {
    late ProviderContainer c;
    await tester.runAsync(() async => c = await two());
    final router = await show(tester, c);
    await calm(tester);
    await tester.tap(find.text('They don\'t match'));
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

  test('opening the same invite brings a vault put aside back', () async {
    final c = await two();
    api.mayExist.add('a');
    final vaults = c.read(vaultProvider.notifier);
    await vaults.setSetupAside('a');
    expect(c.read(vaultProvider).activeId, 'b');
    await vaults.joinVault('a');
    final v = c.read(vaultProvider);
    expect(v.activeId, 'a');
    expect(v.aside, isEmpty);
  });
}
