import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/rust/api/payees.dart' as payees_api;
import 'package:zafe/src/rust/api/payments.dart' as payments_api;
import 'package:zafe/src/core/config/endpoints.dart';
import 'package:zafe/src/core/storage/member_names.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/backup/backup_prompt_screen.dart'
    show backupStatusProvider;
import 'package:zafe/src/notifications/notification_primer.dart';
import 'package:zafe/src/providers/device_lock_provider.dart';
import 'package:zafe/src/providers/endpoints_provider.dart';
import 'package:zafe/src/providers/member_names_provider.dart';
import 'package:zafe/src/providers/other_vaults_waiting_provider.dart';
import 'package:zafe/src/providers/privacy_mode_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/received_provider.dart';
import 'package:zafe/src/providers/sent_before_provider.dart';
import 'package:zafe/src/providers/unapproved_spends_provider.dart';
import 'package:zafe/src/providers/vault_address_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/desktop_store.dart';
import 'package:zafe/src/rust/api/vault.dart' as rust;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';

const me = 'a3f09c41d2e87b5566c0de19f4a2b7c8e1d0937a6b5c4d3e2f1a0b9c8d7e6f50';
const maya = '5e17b2c9a4d86f3310ab77e2c4d9f1086b3a2c5d7e9f0a1b2c3d4e5f6a7b8c9d';
const ravi = 'c84d1e0f2a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5d6e7f8091a2be8d7';
const nina = '0b92e4a1c3d5e7f9012a4b6c8d0e2f4a6b8c0d2e4f6a8b0c2d4e6f8a0b2c9d8c';
const members3 = [me, maya, ravi];
final names = SignerNames(
  local: const {maya: 'Maya', ravi: 'Ravi', nina: 'Nina'},
  shared: const {},
);
const vaultId =
    '7b2e9c41d0a8f3e6b5c4d3e2f1a0b9c8d7e6f5a4b3c2d1e0f9a8b7c6d5e4f3a2';
const payee =
    'u1k3v8m2q9x7h5f4d6s8a0p2o4i6u8y0t2r4e6w8q0z9x7c5v3b1n2m4l6k8j0h2g4f6d8s0a';
const vaultAddress = 't3Vz22vK5z2LcKEdg16Yv4FFneEL1zg9ojd';
const tipHeight = 3700000;

int zec(num amount) => (amount * 100000000).round();

Future<void> loadFonts() async {
  final families = <String, List<String>>{
    'DM Sans': ['Regular', 'Medium', 'SemiBold'],
    'JetBrains Mono': ['Regular', 'Medium'],
    'Space Grotesk': ['Medium', 'SemiBold'],
  };
  for (final MapEntry(key: family, value: weights) in families.entries) {
    final loader = FontLoader(family);
    final file = family.replaceAll(' ', '');
    for (final w in weights) {
      final bytes = File('assets/fonts/$file-$w.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }
}

rust.ProposalInfo payment(
  String id,
  num amount, {
  String memo = '',
  rust.ProposalStage stage = rust.ProposalStage.open,
  List<String> approvals = const [],
  List<String> rejections = const [],
  rust.MyVote myVote = rust.MyVote.none,
  String author = maya,
  int createdAt = 1798106400,
  int expiryHeight = tipHeight + 7 * 3456,
  int sendsAtHeight = 0,
  bool oneMemberCancels = false,
  String? canceller,
  String? txid,
  bool sentAnyway = false,
  int threshold = 2,
}) => rust.ProposalInfo(
  id: id,
  author: author,
  isMine: author == me,
  payments: [
    rust.PaymentInfo(
      address: payee,
      amountZat: BigInt.from(zec(amount)),
      memo: memo,
    ),
  ],
  totalZat: BigInt.from(zec(amount)),
  stage: stage,
  approvals: approvals,
  rejections: rejections,
  myVote: myVote,
  threshold: threshold,
  rejectionThreshold: 2,
  createdAt: BigInt.from(createdAt),
  txid: txid,
  expiryHeight: expiryHeight,
  sendsAtHeight: sendsAtHeight,
  holdsZat: BigInt.zero,
  steps: const [],
  cancelSigners: const [],
  competesWith: const [],
  nobodyAskedToCancel: false,
  sentAnyway: sentAnyway,
  oneMemberCancels: oneMemberCancels,
  canceller: canceller,
);

class FakeVaultState extends VaultState {
  const FakeVaultState({
    this.total = 142.3748,
    this.held = 0,
    this.threshold = 2,
    this.memberKeys = members3,
    this.name = 'Grants',
  });

  final num total;
  final num held;
  final int threshold;
  final List<String> memberKeys;
  final String name;

  @override
  String? get activeId => vaultId;

  @override
  Uint8List? get identity => Uint8List(32);

  @override
  Uint8List? get material => Uint8List(32);

  @override
  rust.VaultSummary? get summary => rust.VaultSummary(
    vaultId: vaultId,
    name: name,
    network: 'main',
    threshold: threshold,
    members: memberKeys,
    birthdayHeight: 2,
  );

  @override
  String? get myKeyHex => me;

  @override
  rust.Balance? get balance => rust.Balance(
    height: tipHeight,
    tipTimeSecs: BigInt.from(1798106400),
    spendableZat: BigInt.from(zec(total) - zec(held)),
    heldZat: BigInt.from(zec(held)),
    totalZat: BigInt.from(zec(total)),
  );
}

class FakeVault extends VaultNotifier {
  FakeVault(this.fake);
  final VaultState fake;

  @override
  VaultState build() => fake;
}

class FakeProposals extends ProposalsNotifier {
  FakeProposals(this.items, {this.backedUp = const {me, maya, ravi}});
  final List<rust.ProposalInfo> items;
  final Set<String> backedUp;

  @override
  ProposalsState build() => ProposalsState(
    items: items,
    loaded: true,
    backedUp: backedUp,
    payees: const payees_api.PayeeBook(known: []),
  );

  @override
  Future<void> refresh() async {}
}

class FakeReceived extends ReceivedNotifier {
  FakeReceived(this.items);
  final List<rust.ReceivedInfo> items;

  @override
  ReceivedState build() => ReceivedState(items: items, loaded: true);
}

class FakeSentBefore extends SentBeforeNotifier {
  FakeSentBefore(this.before);
  final rust.SentBefore before;

  @override
  SentBeforeState build() => SentBeforeState.of(before);

  @override
  Future<void> refresh() async {}
}

class FakePrivacy extends PrivacyModeNotifier {
  @override
  bool build() => false;
}

class FakeEndpoints extends EndpointsNotifier {
  @override
  ZafeEndpoints build() => const ZafeEndpoints(
    relayUrl: 'https://relay.zafe.cash',
    lightwalletdUrl: 'https://zec.rocks:443',
  );
}

class FakeSpends extends UnapprovedSpendsNotifier {
  @override
  List<rust.UnapprovedSpendDetail> build() => const [];
}

class FakeApi implements RustLibApi {
  static final checks = <String, payees_api.PayeeCheck>{};

  @override
  List<payees_api.PayeeCheck> crateApiPayeesCheckPayees({
    required String networkName,
    required payees_api.PayeeBook book,
    required List<String> addresses,
  }) => [
    for (final address in addresses)
      checks[address] ?? const payees_api.PayeeCheck(),
  ];

  @override
  int? crateApiVaultNu7ActivationHeight({required String network}) => null;

  @override
  BigInt? crateApiPaymentsParseZec({required String text}) {
    final value = double.tryParse(text);
    return value == null ? null : BigInt.from(zec(value));
  }

  @override
  int crateApiPaymentsMemoLength({required String memo}) => memo.length;

  @override
  bool crateApiLinkIsLinkCode({required String text}) => false;

  @override
  Future<rust.PaymentQuote> crateApiVaultOpsQuotePayment({
    required rust.VaultSource source,
    required String lightwalletdUrl,
    required List<rust.PaymentInput> payments,
  }) async => rust.PaymentQuote(
    feeZat: BigInt.from(10000),
    approveByHeight: tipHeight + 7 * 3456,
    countedZat: BigInt.zero,
    competesWith: const [],
    replaces: const [],
  );

  @override
  payments_api.AddressCheck crateApiPaymentsCheckAddress({
    required String networkName,
    required String address,
  }) => payments_api.AddressCheck(
    valid: true,
    isPublic: address.startsWith('t'),
    reason: '',
  );

  @override
  rust.VaultSizes crateApiVaultVaultSizes() =>
      const rust.VaultSizes(fewestMembers: 2, mostMembers: 10);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString();
    if (name.contains('WatchVault')) return const Stream<Never>.empty();
    if (name.contains('StopVaultWatch')) return null;
    if (name.contains('DesktopStoreReadAll')) {
      return Future.value(<DesktopStoreEntry>[]);
    }
    if (name.contains('DesktopStoreRead')) return Future<String?>.value();
    return super.noSuchMethod(invocation);
  }
}

final received = [
  rust.ReceivedInfo(
    txid: 'aa',
    amountZat: BigInt.from(zec(25)),
    minedHeight: tipHeight - 9000,
    blockTimeSecs: 1797900000,
    confirmations: 9000,
    memo: '',
    isCoinbase: false,
  ),
];

List<Override> baseOverrides({
  VaultState vault = const FakeVaultState(),
  List<rust.ProposalInfo> items = const [],
  Set<String> backedUp = const {me, maya, ravi},
  bool waits = false,
  rust.SentBefore before = const rust.SentBefore(payments: [], unlogged: []),
}) => [
  vaultProvider.overrideWith(() => FakeVault(vault)),
  proposalsProvider.overrideWith(
    () => FakeProposals(items, backedUp: backedUp),
  ),
  receivedProvider.overrideWith(() => FakeReceived(received)),
  sentBeforeProvider.overrideWith(() => FakeSentBefore(before)),
  privacyModeProvider.overrideWith(FakePrivacy.new),
  signerNamesProvider.overrideWithValue(names),
  endpointsProvider.overrideWith(FakeEndpoints.new),
  unapprovedSpendsProvider.overrideWith(FakeSpends.new),
  backupStatusProvider.overrideWith((ref) async => true),
  otherVaultsWaitingProvider.overrideWith((ref) async => false),
  notificationsEnabledProvider.overrideWith((ref) async => true),
  hasScreenLockProvider.overrideWith((ref) async => true),
  vaultAddressProvider.overrideWithBuild(
    (_, _) => const AsyncData(vaultAddress),
  ),
  proposalReviewProvider.overrideWith(
    (ref, id) async => rust.ReviewInfo(
      verified: true,
      problem: '',
      feeZat: BigInt.from(10000),
      changeZat: BigInt.from(zec(19.9999)),
      isPublic: false,
      waits: waits,
    ),
  ),
];

class Shot {
  const Shot(
    this.name,
    this.overrides, {
    this.route,
    this.child,
    this.after,
    this.large = true,
  });
  final bool large;
  final String name;
  final List<Override> overrides;
  final GoRouter Function()? route;
  final Widget Function()? child;
  final Future<void> Function(WidgetTester tester)? after;
}

const phone = Size(390, 844);
const smallPhone = Size(360, 640);

Future<void> settle(WidgetTester tester, [int rounds = 6]) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }
}

bool _ready = false;

Future<List<String>> renderShots(
  WidgetTester tester,
  List<Shot> shots, {
  required String folder,
}) async {
  if (!_ready) {
    RustLib.initMock(api: FakeApi());
    await tester.runAsync(loadFonts);
    _ready = true;
  }
  final root = Platform.environment['UI3_OUT'] ?? 'build/ui3';
  final only = Platform.environment['UI3_ONLY'];
  final matrix = Platform.environment['UI3_MATRIX'] == '1';
  final out = Directory('$root/${matrix ? 'checks' : folder}')
    ..createSync(recursive: true);
  addTearDown(tester.view.reset);
  final problems = <String>[];
  final errors = <FlutterErrorDetails>[];
  final previous = FlutterError.onError;
  FlutterError.onError = errors.add;
  final cases = matrix
      ? [(smallPhone, 1.0, 2.0, '360_1x'), (smallPhone, 2.0, 2.0, '360_2x')]
      : [(phone, 1.0, 3.0, '')];
  for (final shot in shots) {
    if (only != null && !shot.name.contains(only)) continue;
    for (final (size, scale, ratio, tag) in cases) {
      if (scale > 1 && !shot.large) continue;
      for (final (theme, data) in [
        ('dark', AppThemeData.dark),
        ('light', AppThemeData.light),
      ]) {
        tester.view.devicePixelRatio = ratio;
        tester.view.physicalSize = size * ratio;
        final boundary = GlobalKey();
        Widget wrap(BuildContext context, Widget? app) => RepaintBoundary(
          key: boundary,
          child: AppTheme(
            data: data,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
                disableAnimations: true,
              ),
              child: app!,
            ),
          ),
        );
        final behavior = const MaterialScrollBehavior().copyWith(
          scrollbars: false,
        );
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: shot.overrides,
            child: shot.route != null
                ? MaterialApp.router(
                    debugShowCheckedModeBanner: false,
                    scrollBehavior: behavior,
                    routerConfig: shot.route!(),
                    builder: wrap,
                  )
                : MaterialApp(
                    debugShowCheckedModeBanner: false,
                    scrollBehavior: behavior,
                    builder: wrap,
                    home: Builder(builder: (_) => shot.child!()),
                  ),
          ),
        );
        await settle(tester);
        if (shot.after != null) {
          await shot.after!(tester);
          await settle(tester, 3);
        }
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final bytes = await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: ratio);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          return data!.buffer.asUint8List();
        });
        final file = tag.isEmpty
            ? '${shot.name}_$theme.png'
            : '${folder}_${shot.name}_${tag}_$theme.png';
        File('${out.path}/$file').writeAsBytesSync(bytes!);
        if (scale > 1 && theme == 'dark') {
          final lists = find.byType(ListView);
          if (lists.evaluate().isNotEmpty) {
            for (var pass = 0; pass < 3; pass++) {
              await tester.drag(
                lists.first,
                const Offset(0, -4000),
                warnIfMissed: false,
              );
              await settle(tester, 2);
            }
            final end = await tester.runAsync(() async {
              final image = await render.toImage(pixelRatio: ratio);
              final data = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              return data!.buffer.asUint8List();
            });
            File(
              '${out.path}/${folder}_${shot.name}_${tag}_end.png',
            ).writeAsBytesSync(end!);
          }
        }
        for (final e in errors) {
          problems.add(
            '${shot.name} $tag $theme: '
            '${e.exceptionAsString().split('\n').first}',
          );
        }
        errors.clear();
      }
    }
  }
  FlutterError.onError = previous;
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(minutes: 1));
  return problems;
}
