import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/desktop/desktop_kit.dart';
import 'package:zafe/src/features/backup/backup_prompt_screen.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/old_vault/old_vault_notice.dart';
import 'package:zafe/src/features/old_vault/old_vault_words.dart';
import 'package:zafe/src/features/receive/receive_screen.dart';
import 'package:zafe/src/notifications/notification_primer.dart';
import 'package:zafe/src/providers/linked_computers_provider.dart';
import 'package:zafe/src/providers/other_vaults_waiting_provider.dart';
import 'package:zafe/src/providers/privacy_mode_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/received_provider.dart';
import 'package:zafe/src/providers/tx_chain_facts_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/proposals.dart' as rust;
import 'package:zafe/src/rust/api/received.dart' as rust;
import 'package:zafe/src/rust/api/vault.dart' show Balance, VaultSummary;
import 'package:zafe/src/rust/frb_generated.dart';

const _height = 1000;
const _address =
    'u1k3v8m2q9x7h5f4d6s8a0p2o4i6u8y0t2r4e6w8q0z9x7c5v3b1n2m4l6k8j0h2g4f6d8s0a';

class _Api implements RustLibApi {
  @override
  int? crateApiProposalsNu7ActivationHeight({required String network}) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

rust.ProposalInfo _proposal(
  rust.ProposalStage stage, {
  bool stillSendable = false,
  int expiry = _height + 500,
}) => rust.ProposalInfo(
  id: 'p1',
  author: 'a',
  isMine: true,
  payments: [
    rust.PaymentInfo(
      address: _address,
      amountZat: BigInt.from(2999994000),
      memo: '',
    ),
  ],
  totalZat: BigInt.from(2999994000),
  stage: stage,
  approvals: const ['a', 'b'],
  rejections: const [],
  myVote: rust.MyVote.approved,
  threshold: 2,
  rejectionThreshold: 2,
  createdAt: BigInt.from(1796000000),
  txid: stage == rust.ProposalStage.sent ? 'ab' : null,
  signingStarted: false,
  oneTap: true,
  ready: false,
  completedByMe: false,
  autoSend: true,
  expiryHeight: expiry,
  needsReapproval: false,
  stillSendable: stillSendable,
  maybeSigned: stillSendable,
  sentAnyway: false,
  needsNewProposal: false,
  canApproveAgain: false,
);

class _State extends VaultState {
  _State({required int zat, required int incoming, required super.syncedAt})
    : super(
        activeId: 'aa',
        balances: {
          'aa': Balance(
            height: _height,
            spendableZat: BigInt.from(zat),
            lockedZat: BigInt.zero,
            changePendingZat: BigInt.zero,
            incomingPendingZat: BigInt.from(incoming),
            totalZat: BigInt.from(zat),
          ),
        },
      );

  @override
  bool get hasVault => true;

  @override
  String? get myKeyHex => 'a';

  @override
  VaultSummary? get summary => const VaultSummary(
    vaultId: 'aa',
    name: 'Ops fund',
    network: 'test',
    address: _address,
    threshold: 2,
    members: ['a', 'b', 'c'],
    birthdayHeight: 2,
  );
}

class _Vault extends VaultNotifier {
  _Vault(this.start);
  final VaultState start;

  @override
  VaultState build() => start;

  void show(VaultState next) => state = next;

  @override
  Future<void> sync({bool force = false}) async {}
}

class _Proposals extends ProposalsNotifier {
  _Proposals(this.items);
  final List<rust.ProposalInfo> items;

  @override
  ProposalsState build() => ProposalsState(items: items, loaded: true);

  @override
  Future<void> refresh() async {}
}

class _Received extends ReceivedNotifier {
  _Received(this.items);
  final List<rust.ReceivedInfo> items;

  @override
  ReceivedState build() => ReceivedState(items: items, loaded: true);
}

class _Shown extends PrivacyModeNotifier {
  @override
  bool build() => false;
}

class _NoComputers extends LinkedComputersNotifier {
  @override
  LinkedComputersState build() => const LinkedComputersState();
}

rust.TxChainFacts _facts(int confirmations) => rust.TxChainFacts(
  minedHeight: confirmations == 0 ? 0 : _height - confirmations + 1,
  blockTimeSecs: 1796000000,
  confirmations: confirmations,
);

VaultState _state({
  int zat = 0,
  int incoming = 0,
  bool synced = true,
  Duration age = Duration.zero,
}) => _State(
  zat: zat,
  incoming: incoming,
  syncedAt: synced ? {'aa': DateTime.now().subtract(age)} : const {},
);

List<Override> _overrides({
  VaultState? vault,
  List<rust.ProposalInfo> proposals = const [],
  List<rust.ReceivedInfo> received = const [],
  int confirmations = kOldVaultSettled,
}) => [
  vaultProvider.overrideWith(() => _Vault(vault ?? _state())),
  proposalsProvider.overrideWith(() => _Proposals(proposals)),
  receivedProvider.overrideWith(() => _Received(received)),
  txChainFactsProvider.overrideWith((ref, id) async => _facts(confirmations)),
  privacyModeProvider.overrideWith(_Shown.new),
  linkedComputersProvider.overrideWith(_NoComputers.new),
  otherVaultsWaitingProvider.overrideWith((ref) async => false),
  notificationsEnabledProvider.overrideWith((ref) async => true),
  backupStatusProvider.overrideWith((ref) async => true),
];

final _sent = _proposal(rust.ProposalStage.sent);

Future<OldVaultRest> _rest(List<Override> overrides) async {
  final container = ProviderContainer(overrides: overrides);
  container.listen(oldVaultRestProvider, (_, _) {});
  await pumpEventQueue();
  final rest = container.read(oldVaultRestProvider);
  container.dispose();
  return rest;
}

Future<void> _fonts() async {
  for (final (family, weights) in [
    ('DM Sans', ['Regular', 'Medium', 'SemiBold']),
    ('Space Grotesk', ['Medium', 'SemiBold']),
  ]) {
    final loader = FontLoader(family);
    for (final w in weights) {
      final file = 'assets/fonts/${family.replaceAll(' ', '')}-$w.ttf';
      loader.addFont(
        Future.value(ByteData.sublistView(File(file).readAsBytesSync())),
      );
    }
    await loader.load();
  }
}

void main() {
  setUpAll(() {
    RustLib.initMock(api: _Api());
    TestWidgetsFlutterBinding.ensureInitialized();
    final support = Directory.systemTemp.createTempSync('zafe_empty_vault');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => support.path,
        );
    SharedPreferences.setMockInitialValues({});
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dexterous.com/flutter/local_notifications'),
          (_) async => true,
        );
  });

  test('a vault is removable only once nothing can move any more', () async {
    expect(await _rest(_overrides()), OldVaultRest.removable);
    expect(await _rest(_overrides(proposals: [_sent])), OldVaultRest.removable);
    for (final confirmations in [0, 1, kOldVaultSettled - 1]) {
      expect(
        await _rest(
          _overrides(proposals: [_sent], confirmations: confirmations),
        ),
        OldVaultRest.confirming,
      );
    }
    expect(
      await _rest(_overrides(vault: _state(incoming: 5000))),
      OldVaultRest.confirming,
    );
    for (final p in [
      _proposal(rust.ProposalStage.open),
      _proposal(rust.ProposalStage.approved),
      _proposal(rust.ProposalStage.approved, expiry: _height - 5),
      _proposal(rust.ProposalStage.cancelled, stillSendable: true),
    ]) {
      expect(await _rest(_overrides(proposals: [p])), OldVaultRest.waiting);
    }
    for (final p in [
      _proposal(rust.ProposalStage.cancelled),
      _proposal(rust.ProposalStage.approved, expiry: _height - 100),
    ]) {
      expect(await _rest(_overrides(proposals: [p])), OldVaultRest.removable);
    }
    expect(
      await _rest(_overrides(vault: _state(synced: false))),
      OldVaultRest.checking,
    );
    expect(
      await _rest(_overrides(vault: _state(age: const Duration(hours: 1)))),
      OldVaultRest.checking,
    );
  });

  testWidgets(
    'after a payment that left money, the vault still asks for the rest and is never removable',
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.linux,
    }),
    (tester) async {
      final desk = defaultTargetPlatform == TargetPlatform.linux;
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = desk
          ? const Size(1280, 900)
          : const Size(390, 844);
      for (final confirmations in [0, 1, kOldVaultSettled]) {
        for (final path in ['/home', kOldVaultPath]) {
          final router = GoRouter(
            initialLocation: path,
            routes: [
              for (final (at, screen) in [
                ('/home', const HomeScreen()),
                (kOldVaultPath, const OldVaultNoticeScreen()),
                ('/send', const Text('compose')),
              ])
                GoRoute(
                  path: at,
                  builder: (context, _) => desk
                      ? Material(color: context.desk.window, child: screen)
                      : screen,
                ),
            ],
          );
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey('$path$confirmations'),
              overrides: _overrides(
                vault: _state(zat: 10 * 1000000),
                proposals: [_sent],
                confirmations: confirmations,
              ),
              child: MaterialApp.router(
                routerConfig: router,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(disableAnimations: true),
                  child: AppTheme(data: AppThemeData.light, child: child!),
                ),
              ),
            ),
          );
          for (var i = 0; i < 6; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump(const Duration(milliseconds: 200));
          }
          final where = '$path $confirmations';
          expect(find.text(kOldVaultEmptyTitle), findsNothing, reason: where);
          expect(find.text(kOldVaultRemovable), findsNothing, reason: where);
          expect(find.textContaining('Remove from'), findsNothing);
          expect(find.text(kOldVaultMove), findsOneWidget, reason: where);
          await tester.tap(find.text(kOldVaultMove));
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(find.text('compose'), findsOneWidget, reason: where);
          await tester.pumpWidget(const SizedBox());
          router.dispose();
        }
      }
    },
  );

  testWidgets(
    'an empty vault says so, never asks for money, and wakes when it comes',
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.linux,
    }),
    (tester) async {
      final desk = defaultTargetPlatform == TargetPlatform.linux;
      final out = Platform.environment['SCREEN_PREVIEW_OUT'];
      if (out != null) await tester.runAsync(_fonts);
      addTearDown(tester.view.reset);

      for (final (size, scale, tag) in [
        if (desk) (const Size(1280, 900), 1.0, 'desk'),
        if (desk) (const Size(940, 560), 2.0, 'desk_200'),
        if (!desk) (const Size(390, 844), 1.0, '390'),
        if (!desk) (const Size(360, 640), 2.0, '360x2'),
      ]) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        for (final (theme, data) in [
          ('light', AppThemeData.light),
          ('dark', AppThemeData.dark),
        ]) {
          for (final (name, path, confirmations) in [
            ('home', '/home', kOldVaultSettled),
            ('home_confirming', '/home', 1),
            ('page', kOldVaultPath, kOldVaultSettled),
            ('receive', '/receive', kOldVaultSettled),
          ]) {
            final boundary = GlobalKey();
            final router = GoRouter(
              initialLocation: path,
              routes: [
                for (final (at, screen) in [
                  ('/home', const HomeScreen()),
                  (kOldVaultPath, const OldVaultNoticeScreen()),
                  ('/receive', const ReceiveScreen()),
                ])
                  GoRoute(
                    path: at,
                    builder: (context, _) => desk
                        ? Material(color: context.desk.window, child: screen)
                        : screen,
                  ),
              ],
            );
            await tester.pumpWidget(
              ProviderScope(
                key: ValueKey('$name$tag$theme'),
                overrides: _overrides(
                  proposals: [_sent],
                  confirmations: confirmations,
                ),
                child: RepaintBoundary(
                  key: boundary,
                  child: MaterialApp.router(
                    debugShowCheckedModeBanner: false,
                    routerConfig: router,
                    builder: (context, child) => MediaQuery(
                      data: MediaQuery.of(context).copyWith(
                        textScaler: TextScaler.linear(scale),
                        disableAnimations: true,
                      ),
                      child: AppTheme(data: data, child: child!),
                    ),
                  ),
                ),
              ),
            );
            for (var i = 0; i < 6; i++) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 20)),
              );
              await tester.pump(const Duration(milliseconds: 200));
            }
            expect(tester.takeException(), isNull, reason: '$name $tag');
            if (out != null) {
              final png = await tester.runAsync(() async {
                final image =
                    await (boundary.currentContext!.findRenderObject()!
                            as RenderRepaintBoundary)
                        .toImage(pixelRatio: 2);
                return (await image.toByteData(
                  format: ui.ImageByteFormat.png,
                ))!.buffer.asUint8List();
              });
              File(
                '$out/empty_vault_${name}_${tag}_$theme.png',
              ).writeAsBytesSync(png!);
            }
            if (scale == 1) {
              expect(find.textContaining('Receive your first'), findsNothing);
              if (path == '/receive') {
                expect(find.text(kOldVaultReceiveTitle), findsOneWidget);
              } else {
                expect(find.text(kOldVaultEmptyTitle), findsOneWidget);
                expect(
                  find.text(
                    confirmations == 1
                        ? kOldVaultConfirming
                        : kOldVaultRemovable,
                  ),
                  findsOneWidget,
                );
              }
              if (name == 'home') {
                final container = ProviderScope.containerOf(
                  tester.element(find.text(kOldVaultEmptyTitle)),
                );
                (container.read(vaultProvider.notifier) as _Vault).show(
                  _state(zat: 5000000),
                );
                for (var i = 0; i < 6; i++) {
                  await tester.runAsync(
                    () =>
                        Future<void>.delayed(const Duration(milliseconds: 20)),
                  );
                  await tester.pump(const Duration(milliseconds: 200));
                }
                expect(find.text(kOldVaultEmptyTitle), findsNothing);
                expect(find.text(oldVaultTitle(null)), findsOneWidget);
              }
            }
            await tester.pumpWidget(const SizedBox());
            router.dispose();
          }
        }
      }
    },
  );
}
