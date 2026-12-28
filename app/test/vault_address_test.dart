import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/errors/zafe_error_copy.dart'
    show kBackUpOnPhone, kFinishOnPhone, needsBackup, whyBackupFirst;
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/copy_button.dart';
import 'package:zafe/src/desktop/desk_receive.dart';
import 'package:zafe/src/desktop/desk_unlinked.dart' show kHasNewAddress;
import 'package:zafe/src/desktop/desktop_frame.dart'
    show DeskLocation, deskPlaces;
import 'package:zafe/src/desktop/desktop_kit.dart';
import 'package:zafe/src/desktop/desktop_status.dart' show DeskStrip;
import 'package:zafe/src/features/receive/receive_screen.dart';
import 'package:zafe/src/features/signers/change_model.dart';
import 'package:zafe/src/core/security/device_auth.dart';
import 'package:zafe/src/providers/device_lock_provider.dart';
import 'package:zafe/src/providers/endpoints_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/vault_address_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/linked.dart' as linked_api;
import 'package:zafe/src/rust/api/members.dart' as members;
import 'package:zafe/src/rust/api/vault.dart';
import 'package:zafe/src/rust/api/vault_log.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as ops;
import 'package:zafe/src/rust/frb_generated.dart';

import '../tool/screens/ui3_kit.dart' show me;
import 'support/fakes.dart';
import 'support/payments.dart' show members3;

const _old = 't3oldAddressOfTheVault4TnB7cRf2HsD8';
const _new = 't3newAddressOfTheVault4TnB7cRf2HsD8';

class _Api implements RustLibApi {
  bool moved = false;
  bool offline = false;
  bool needsBackup = false;
  bool isSaved = false;
  bool settled = false;
  bool canFollow = true;
  bool phoneTold = true;
  List<members.MemberChangeInfo> changes = const [];
  ZafeErrorKind? refused;
  final servers = <String>[];
  int asked = 0;
  final held = <int, Completer<String>>{};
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

  ZafeError get _changed => ZafeError(
    kind: phoneTold
        ? ZafeErrorKind.linkedVaultChanged
        : ZafeErrorKind.linkedVaultPhoneFirst,
    message: '',
    endpoint: ZafeEndpoint.none,
  );

  @override
  Future<List<members.MemberChangeInfo>> crateApiMembersMemberChanges({
    required ops.VaultSource source,
    required String lightwalletdUrl,
  }) async {
    if (source.bytes.first == 2) return const [];
    if (settled && source.kind == ops.VaultSourceKind.linked) throw _changed;
    return changes;
  }

  @override
  Future<Uint8List?> crateApiMembersFollowMemberChange({
    required ops.VaultSource source,
    required String lightwalletdUrl,
  }) async => canFollow ? Uint8List.fromList([2]) : null;

  @override
  Future<Uint8List> crateApiLinkedFollowLinkedMove({
    required List<int> seeds,
    required List<int> view,
    required String lightwalletdUrl,
  }) async => canFollow
      ? Uint8List.fromList([2])
      : throw const ZafeError(
          kind: ZafeErrorKind.linkedVaultPhoneFirst,
          message: '',
          endpoint: ZafeEndpoint.none,
        );

  @override
  linked_api.LinkedVaultInfo crateApiLinkedLinkedVaultInfo({
    required List<int> view,
  }) => const linked_api.LinkedVaultInfo(
    ownerHex: me,
    relayUrl: 'https://relay.example',
    labelHex: 'aa',
  );

  @override
  Future<VaultLog> crateApiLinkedLoadLinkedVaultLog({
    required List<int> seeds,
    required List<int> view,
  }) async {
    if (moved && settled && view.first == 1) throw _changed;
    if (refused case final kind?) {
      throw ZafeError(kind: kind, message: '', endpoint: ZafeEndpoint.none);
    }
    return VaultLog(
      newerVersionEntries: 0,
      sharedNames: const [],
      backedUp: const [me],
      moves: const [],
    );
  }

  @override
  Future<VaultLog> crateApiVaultLogLoadVaultLog({
    required List<int> seeds,
    required List<int> material,
  }) async => VaultLog(
    newerVersionEntries: 0,
    sharedNames: const [],
    backedUp: const [me],
    moves: const [],
  );

  @override
  Future<String> crateApiVaultOpsVaultAddress({
    required ops.VaultSource source,
    required bool savedHere,
    required String lightwalletdUrl,
  }) async {
    asked++;
    servers.add(lightwalletdUrl);
    if (needsBackup && !savedHere) {
      throw const ZafeError(
        kind: ZafeErrorKind.backupFirst,
        message: '',
        endpoint: ZafeEndpoint.none,
      );
    }
    if (offline) throw offlineError;
    if (held[source.bytes.first] case final answer?) return answer.future;
    if (source.bytes.first == 2) return _new;
    if (moved && source.kind == ops.VaultSourceKind.linked) throw _changed;
    return _old;
  }

  @override
  RelayStatusInfo crateApiVaultVaultRelayStatus({required String vaultId}) =>
      const RelayStatusInfo();

  @override
  VaultSummary crateApiVaultVaultSummary({required List<int> material}) =>
      _summary(material.first);

  @override
  VaultSummary crateApiLinkedLinkedVaultSummary({required List<int> view}) =>
      _summary(view.first);

  VaultSummary _summary(int which) => VaultSummary(
    vaultId: which == 1 ? vaultId : 'next',
    name: 'Grants',
    network: 'main',
    threshold: 2,
    members: members3,
  );

  @override
  BigInt? crateApiPaymentsParseZec({required String text}) =>
      text.isEmpty ? null : BigInt.from(1);

  @override
  String crateApiPaymentsPaymentRequestUri({
    required String address,
    required BigInt amountZat,
    required String memo,
  }) => 'zcash:$address';

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString();
    if (name.contains('IdentityPublicKey')) return me;
    return Future<Never>.error(offlineError);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _Api();
  final support = Directory.systemTemp.createTempSync('zafe-address');

  setUpAll(() {
    RustLib.initMock(api: api);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => support.path,
        );
  });
  setUp(() {
    api.moved = false;
    api.offline = false;
    api.needsBackup = false;
    api.isSaved = false;
    api.settled = true;
    api.canFollow = true;
    api.phoneTold = true;
    api.changes = const [];
    api.refused = null;
    api.servers.clear();
    api.asked = 0;
    api.held.clear();
    api.kept.clear();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    ZafeSecureStore.instance.forgetTurns();
  });
  tearDownAll(() => support.deleteSync(recursive: true));

  Future<ProviderContainer> open({
    required bool linked,
    bool isWatched = true,
    List<Override> overrides = const [],
  }) async {
    final bytes = Uint8List.fromList([1]);
    final store = ZafeSecureStore.instance;
    if (linked) {
      await store.addLinked(id: vaultId, identity: Uint8List(32), view: bytes);
    } else {
      await store.add(id: vaultId, identity: Uint8List(32), invite: 'zafe');
      await store.change(
        (keys) => keys.writeMaterial(vaultId, bytes, over: null),
      );
    }
    final container = ProviderContainer(
      overrides: [
        vaultBootstrapProvider.overrideWithValue(
          VaultBootstrap(activeId: vaultId, vaults: await store.readAll()),
        ),
        savedHereProvider.overrideWithValue((_) async => api.isSaved),
        ...overrides,
      ],
    );
    addTearDown(container.dispose);
    container.listen(proposalsProvider, (_, _) {});
    if (isWatched) container.listen(vaultAddressProvider, (_, _) {});
    await container.read(proposalsProvider.notifier).refresh();
    container.read(vaultAddressProvider);
    await pumpEventQueue();
    expect(container.read(vaultAddressProvider).value, _old);
    return container;
  }

  test('a computer drops the address once the vault moved', () async {
    final container = await open(linked: true);
    api.moved = true;
    await container.read(proposalsProvider.notifier).refresh();
    await pumpEventQueue();
    final error = container.read(proposalsProvider).error;
    expect((error! as ZafeError).kind, ZafeErrorKind.linkedVaultChanged);
    expect(container.read(vaultAddressProvider).value, isNot(_old));
  });

  for (final kind in [
    ZafeErrorKind.unlinked,
    ZafeErrorKind.notLinkedHere,
    ZafeErrorKind.linkedVaultMoved,
    ZafeErrorKind.linkedVaultChanged,
    ZafeErrorKind.linkedVaultPhoneFirst,
  ]) {
    test('a computer with ${kind.name} shows no address, whoever still '
        'answers', () async {
      final container = await open(linked: true);
      final late = api.held[1] = Completer();
      container.invalidate(vaultAddressProvider);
      await pumpEventQueue();
      api.refused = kind;
      await container.read(proposalsProvider.notifier).refresh();
      late.complete(_old);
      await pumpEventQueue();
      final shown = container.read(vaultAddressProvider);
      expect(shown.value, isNull);
      expect((shown.error! as ZafeError).kind, kind);
      api.refused = null;
      api.held.clear();
      await container.read(proposalsProvider.notifier).refresh();
      await pumpEventQueue();
      expect(container.read(vaultAddressProvider).value, _old);
    });
  }

  test('the address is asked for with the chosen Zcash server', () async {
    final container = await open(linked: true);
    expect(api.servers.toSet(), {
      container.read(endpointsProvider).lightwalletdUrl,
    });
  });

  test('a computer shows the new address after follow', () async {
    final container = await open(linked: true);
    api.moved = true;
    await container.read(vaultProvider.notifier).replaceView(vaultId, [2]);
    await container.read(proposalsProvider.notifier).refreshFresh();
    await pumpEventQueue();
    expect(container.read(vaultProvider).view!.first, 2);
    expect(container.read(vaultAddressProvider).value, _new);
  });

  test('the phone shows the new address after follow', () async {
    final container = await open(linked: false);
    await container
        .read(vaultProvider.notifier)
        .replaceMaterial(vaultId, [2], madeFrom: [1]);
    await container.read(proposalsProvider.notifier).refreshFresh();
    await pumpEventQueue();
    expect(container.read(vaultProvider).material!.first, 2);
    expect(container.read(vaultAddressProvider).value, _new);
  });

  test('no address while the new one is unknown', () async {
    final container = await open(linked: false);
    api.held[2] = Completer();
    await container
        .read(vaultProvider.notifier)
        .replaceMaterial(vaultId, [2], madeFrom: [1]);
    expect(container.read(vaultAddressProvider).value, isNull);
    await container.read(proposalsProvider.notifier).refreshFresh();
    await pumpEventQueue();
    expect(container.read(vaultAddressProvider).value, isNull);
    api.held.remove(2)!.complete(_new);
    await pumpEventQueue();
    expect(container.read(vaultAddressProvider).value, _new);
  });

  test('an error drops the address, the next refresh brings it back', () async {
    final container = await open(linked: false);
    api.offline = true;
    await container.read(proposalsProvider.notifier).refresh();
    await pumpEventQueue();
    expect(container.read(vaultAddressProvider).hasError, isTrue);
    expect(container.read(vaultAddressProvider).value, isNull);
    api.offline = false;
    await container.read(proposalsProvider.notifier).refresh();
    await pumpEventQueue();
    expect(container.read(vaultAddressProvider).value, _old);
  });

  test('the address shows as soon as the backup is saved here, and a new key '
      'needs its own backup', () async {
    final container = await open(linked: false);
    AsyncValue<String?> now() => container.read(vaultAddressProvider);
    api.needsBackup = true;
    await container.read(proposalsProvider.notifier).refresh();
    await pumpEventQueue();
    expect(needsBackup(now().error), isTrue);
    api.isSaved = true;
    container.read(vaultAddressProvider.notifier).backupSaved();
    expect(now().isLoading, isTrue);
    await pumpEventQueue();
    expect(now().value, _old);
    api.isSaved = false;
    await container
        .read(vaultProvider.notifier)
        .replaceMaterial(vaultId, [2], madeFrom: [1]);
    await pumpEventQueue();
    expect(now().value, isNull);
    expect(needsBackup(now().error), isTrue);
  });

  for (final linked in [false, true]) {
    testWidgets('Receive before a backup on a ${linked ? 'linked' : 'signing'} '
        'computer', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = (await tester.runAsync(() => open(linked: linked)))!;
      api.needsBackup = true;
      await tester.runAsync(() async {
        await container.read(proposalsProvider.notifier).refresh();
        await pumpEventQueue();
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            builder: (_, child) =>
                AppTheme(data: AppThemeData.dark, child: child!),
            home: const Scaffold(body: ReceiveScreen()),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Back up your key first'), findsOneWidget);
      expect(find.text('Back up now'), linked ? findsNothing : findsOneWidget);
      expect(
        find.text(linked ? kBackUpOnPhone : whyBackupFirst),
        findsOneWidget,
      );
      debugDefaultTargetPlatformOverride = null;
    });
  }

  test('a late answer about the old vault is not shown', () async {
    final container = await open(linked: false);
    final late = api.held[1] = Completer();
    await container.read(proposalsProvider.notifier).refresh();
    await pumpEventQueue();
    await container
        .read(vaultProvider.notifier)
        .replaceMaterial(vaultId, [2], madeFrom: [1]);
    await pumpEventQueue();
    late.complete(_old);
    await pumpEventQueue();
    expect(container.read(vaultAddressProvider).value, _new);
  });

  test('the address stays while the same vault is asked again', () async {
    final container = await open(linked: false);
    final seen = <String?>[];
    container.listen(vaultAddressProvider, (_, next) => seen.add(next.value));
    await container.read(proposalsProvider.notifier).refresh();
    await pumpEventQueue();
    expect(seen, everyElement(_old));
  });

  test('nobody looking at the address, nobody asking for it', () async {
    final container = await open(linked: false, isWatched: false);
    final before = api.asked;
    await container.read(proposalsProvider.notifier).refresh();
    await container.read(proposalsProvider.notifier).refresh();
    await pumpEventQueue();
    expect(api.asked, before);
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(pumpEventQueue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  for (final desktop in [false, true]) {
    testWidgets(
      'an open Receive changes by itself, ${desktop ? 'computer' : 'phone'}',
      (tester) async {
        debugDefaultTargetPlatformOverride = desktop
            ? TargetPlatform.linux
            : TargetPlatform.android;
        tester.view.physicalSize = desktop
            ? const Size(1280, 900)
            : const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final container = (await tester.runAsync(() => open(linked: false)))!;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: AppTheme(
                data: AppThemeData.dark,
                child: const ReceiveScreen(),
              ),
            ),
          ),
        );
        await settle(tester);
        bool shows(String address) =>
            tester
                .widgetList<PrettyQrView>(find.byType(PrettyQrView))
                .isNotEmpty &&
            (desktop
                ? tester
                          .widget<GroupedAddress>(find.byType(GroupedAddress))
                          .address ==
                      address
                : tester.widget<CopyButton>(find.byType(CopyButton)).text ==
                      address);
        expect(shows(_old), isTrue);

        api.held[2] = Completer();
        await tester.runAsync(
          () => container
              .read(vaultProvider.notifier)
              .replaceMaterial(vaultId, [2], madeFrom: [1]),
        );
        await settle(tester);
        expect(find.byType(PrettyQrView), findsNothing);
        expect(find.textContaining('Copy'), findsNothing);
        expect(find.textContaining('Share'), findsNothing);

        api.held.remove(2)!.complete(_new);
        await settle(tester);
        expect(shows(_new), isTrue);

        api.offline = true;
        await tester.runAsync(
          () => container.read(proposalsProvider.notifier).refresh(),
        );
        await settle(tester);
        expect(find.byType(PrettyQrView), findsNothing);
        expect(find.textContaining('Copy'), findsNothing);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  for (final linked in [false, true]) {
    testWidgets('Receive left open across a change of signers, '
        '${linked ? 'linked computer' : 'computer'}', (tester) async {
      final switchLabel = kSwitchLabel;
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      api.settled = false;
      final calls = <String>[];
      final container = (await tester.runAsync(
        () => open(
          linked: linked,
          overrides: [
            deviceAuthProvider.overrideWithValue(
              DeviceAuth(FakeAuthenticator(calls)),
            ),
          ],
        ),
      ))!;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: AppTheme(
              data: AppThemeData.dark,
              child: DeskLocation(
                path: '/receive',
                place: deskPlaces.first,
                child: const Material(
                  child: Column(
                    children: [
                      DeskStrip(),
                      Expanded(child: ReceiveScreen()),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> now(
        members.MemberChangeStage stage, {
        bool canFollow = false,
      }) async {
        api.changes = [
          change('c1', stage: stage, canFollow: canFollow && !linked),
        ];
        await tester.runAsync(
          () => container.read(proposalsProvider.notifier).refresh(),
        );
        await settle(tester);
        await settle(tester);
      }

      DeskButton copy() =>
          tester.widget(find.widgetWithText(DeskButton, 'Copy vault address'));
      await settle(tester);
      expect(shownText(tester), isNot(contains('being replaced')));
      expect(copy().kind, DeskButtonKind.primary);
      expect(find.text('Request an amount'), findsOneWidget);
      expect(find.text('Save QR image'), findsOneWidget);

      await now(members.MemberChangeStage.waiting);
      expect(shownText(tester), contains('This address is being replaced'));
      expect(shownText(tester), contains('Signers are changing.'));
      expect(find.text('Copy the address being replaced'), findsOneWidget);
      expect(find.text('Copy vault address'), findsNothing);
      expect(find.byType(PrettyQrView), findsNothing);
      expect(find.text('Request an amount'), findsNothing);
      expect(find.text('Save QR image'), findsNothing);
      expect(find.text(kSwitchLabel), findsNothing);

      api.moved = true;
      api.phoneTold = false;
      await now(members.MemberChangeStage.done);
      expect(shownText(tester), isNot(contains('Signers are changing.')));
      expect(find.text(switchLabel), findsNothing);
      if (linked) {
        expect(shownText(tester), contains(kFinishOnPhone));
        expect(find.byType(DeskButton), findsNothing);
        expect(find.byType(PrettyQrView), findsNothing);
        expect(find.textContaining('Copy'), findsNothing);
      } else {
        expect(shownText(tester), contains('The vault has moved.'));
        expect(shownText(tester), contains('in a few minutes'));
        expect(shownText(tester), contains('This is the old address'));
        expect(shownText(tester), contains('Old address'));
        expect(find.byType(PrettyQrView), findsNothing);
        expect(find.textContaining('Copy'), findsNothing);
        expect(find.text('Save QR image'), findsNothing);
      }

      api.settled = true;
      if (linked) {
        await now(members.MemberChangeStage.done);
        expect(find.textContaining(kFinishOnPhone), findsWidgets);
        expect(find.byType(DeskButton), findsNothing);
        expect(find.text('Link again'), findsNothing);
      }
      api.phoneTold = true;
      await now(members.MemberChangeStage.done, canFollow: true);
      expect(
        shownText(tester),
        contains(linked ? kHasNewAddress : 'Switch to see the new address.'),
      );
      expect(find.text(switchLabel), findsOneWidget);
      expect(find.text('Link again'), findsNothing);
      api.canFollow = false;
      await tester.tap(find.text(switchLabel));
      await settle(tester);
      expect(
        shownText(tester),
        contains(
          linked ? 'Open Zafe on your phone' : 'Try again in a few minutes',
        ),
      );
      expect(find.text('Link again'), linked ? findsOneWidget : findsNothing);

      api.canFollow = true;
      await tester.tap(find.text(switchLabel));
      String shownAddress() =>
          tester
              .widgetList<GroupedAddress>(find.byType(GroupedAddress))
              .firstOrNull
              ?.address ??
          '';
      final waited = Stopwatch()..start();
      do {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await settle(tester);
      } while (shownAddress() != _new && waited.elapsed.inSeconds < 20);
      for (var i = 0; i < 10; i++) {
        await settle(tester);
      }
      expect(calls, linked ? isEmpty : ['unlock', 'unlock']);
      expect(
        tester.widget<GroupedAddress>(find.byType(GroupedAddress)).address,
        _new,
      );
      expect(shownText(tester), isNot(contains('The vault has moved.')));
      expect(copy().kind, DeskButtonKind.primary);
      expect(find.text('Request an amount'), findsOneWidget);
      expect(find.text('Save QR image'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('an open amount request changes by itself', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = (await tester.runAsync(() => open(linked: false)))!;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: AppTheme(
            data: AppThemeData.dark,
            child: const Material(child: DeskRequest()),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), '1');
    await tester.pump();
    DeskButton copy() =>
        tester.widget(find.widgetWithText(DeskButton, 'Copy link'));
    expect(find.byType(PrettyQrView), findsOneWidget);
    expect(copy().onPressed, isNotNull);

    api.held[2] = Completer();
    await tester.runAsync(
      () => container
          .read(vaultProvider.notifier)
          .replaceMaterial(vaultId, [2], madeFrom: [1]),
    );
    await settle(tester);
    expect(find.byType(PrettyQrView), findsNothing);
    expect(copy().onPressed, isNull);

    api.held.remove(2)!.complete(_new);
    await settle(tester);
    expect(find.byType(PrettyQrView), findsOneWidget);
    expect(copy().onPressed, isNotNull);

    api.changes = [change('c1', stage: members.MemberChangeStage.waiting)];
    await tester.runAsync(
      () => container
          .read(vaultProvider.notifier)
          .replaceMaterial(vaultId, [1], madeFrom: [2]),
    );
    await tester.runAsync(
      () => container.read(proposalsProvider.notifier).refresh(),
    );
    await settle(tester);
    await settle(tester);
    expect(find.text('This address is being replaced'), findsOneWidget);
    expect(find.byType(PrettyQrView), findsNothing);
    expect(copy().onPressed, isNull);
    debugDefaultTargetPlatformOverride = null;
  });
}
