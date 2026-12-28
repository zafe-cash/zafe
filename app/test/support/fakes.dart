import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/core/storage/member_names.dart';
import 'package:zafe/src/features/signers/words_block.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:zafe/src/core/config/endpoints.dart';
import 'package:zafe/src/core/security/device_auth.dart';
import 'package:zafe/src/features/backup/backup_prompt_screen.dart'
    show backupStatusProvider;
import 'package:zafe/src/notifications/notification_primer.dart';
import 'package:zafe/src/providers/chain_clock_provider.dart';
import 'package:zafe/src/providers/other_vaults_waiting_provider.dart';
import 'package:zafe/src/providers/received_provider.dart';
import 'package:zafe/src/providers/sent_before_provider.dart';
import 'package:zafe/src/providers/seen_cancels_provider.dart';
import 'package:zafe/src/providers/unapproved_spends_provider.dart';
import 'package:zafe/src/providers/unproven_spends_provider.dart';
import 'package:zafe/src/providers/device_lock_provider.dart';
import 'package:zafe/src/providers/endpoints_provider.dart';
import 'package:zafe/src/core/storage/member_names.dart' show SignerNames;
import 'package:zafe/src/providers/member_names_provider.dart';
import 'package:zafe/src/providers/policy_provider.dart';
import 'package:zafe/src/providers/privacy_mode_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/providers/zec_price_provider.dart';
import 'package:zafe/src/services/app_update.dart';
import 'package:zafe/src/rust/api/desktop_store.dart';
import 'package:zafe/src/rust/api/backup.dart' show ExportedBackup;
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/features/signers/join_change_screen.dart';
import 'package:zafe/src/providers/member_changes_provider.dart';
import 'package:zafe/src/rust/api/members.dart' as members_api;
import 'package:zafe/src/rust/api/payees.dart' as payees_api;
import 'package:zafe/src/rust/api/payments.dart' as payments_api;
import 'package:zafe/src/rust/api/endpoints.dart' show RelayCheck;
import 'package:zafe/src/rust/api/relay_move.dart';
import 'package:zafe/src/rust/api/vault.dart' show RelayStatusInfo;
import 'package:zafe/src/rust/api/vault.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'payments.dart';

final defaultNames = names;

const vaultId =
    '7b2e9c41d0a8f3e6b5c4d3e2f1a0b9c8d7e6f5a4b3c2d1e0f9a8b7c6d5e4f3a2';

class FakeVaultState extends VaultState {
  FakeVaultState({
    this.total = 142.3748,
    this.held = 0,
    DateTime? at,
    this.error,
  }) : at = at ?? now;

  final Object? error;

  @override
  Object? get syncError => error;

  @override
  Map<String, DateTime> get syncedAt => {vaultId: at};

  final num total;
  final num held;
  final DateTime at;

  @override
  String? get activeId => vaultId;

  @override
  Uint8List? get identity => Uint8List(32);

  @override
  Uint8List? get material => Uint8List(32);

  @override
  rust.VaultSummary? get summary => const rust.VaultSummary(
    vaultId: vaultId,
    name: 'Grants',
    network: 'main',
    threshold: 2,
    members: members3,
  );

  @override
  String? get myKeyHex => me;

  @override
  rust.Balance? get balance => rust.Balance(
    height: heightAt(at),
    tipTimeSecs: secs(at),
    spendableZat: zat(total - held),
    heldZat: zat(held),
    totalZat: zat(total),
  );
}

const _fifth =
    '7d10aa4be2c94f61835b0c6de7f8192a3b4c5d6e7f8091a2b3c4d5e6f7081929';

class ThreeOfFiveState extends FakeVaultState {
  @override
  rust.VaultSummary get summary => const rust.VaultSummary(
    vaultId: vaultId,
    name: 'Grants',
    network: 'main',
    threshold: 3,
    members: [me, maya, ravi, nina, _fifth],
  );
}

class TwoVaultsState extends FakeVaultState {
  TwoVaultsState({this.open = vaultId, this.keys = const [1]});
  final String open;
  final List<int> keys;

  @override
  String get activeId => open;

  @override
  List<StoredVault> get vaults => [
    for (final (id, material) in [
      (vaultId, keys),
      ('other', const [2]),
    ])
      StoredVault(
        id: id,
        identity: Uint8List(32),
        invite: 'zafe-invite-v4:abc',
        material: Uint8List.fromList(material),
      ),
  ];

  @override
  Uint8List? get material => active?.material;

  @override
  String? get invite => active?.invite;
}

class SwitchingVault extends FakeVault {
  SwitchingVault() : super(TwoVaultsState());
  final switched = <String>[];

  void show(VaultState next) => state = next;

  @override
  Future<void> switchTo(String id) async {
    switched.add(id);
    state = TwoVaultsState(open: id);
  }
}

class JoiningVaultState extends FakeVaultState {
  @override
  Uint8List? get material => null;

  @override
  String? get invite => 'zafe-join-v2:abc';

  @override
  rust.VaultSummary? get summary => null;
}

class JoinedVaultState extends FakeVaultState {
  JoinedVaultState({super.total, super.held});

  @override
  String? get invite => 'zafe-join-v2:abc';
}

class FakeVault extends VaultNotifier {
  FakeVault(this.fake, {this.created});
  final VaultState fake;
  final List<rust.SpendingPolicy?>? created;

  @override
  Future<void> createVault({
    required String name,
    required int threshold,
    required int members,
    int expiryDays = 7,
    String myName = '',
    String? relayUrl,
    String? createToken,
    rust.SpendingPolicy? policy,
  }) async => created?.add(policy);

  @override
  VaultState build() => fake;

  @override
  void markDirty() {}

  @override
  Future<void> sync({bool force = true}) async {}
}

class RecordingProposals extends ProposalsNotifier {
  RecordingProposals(
    this.items,
    this.calls, {
    this.failCancel,
    this.after,
    this.error,
    this.earlier = const rust.EarlierPayments(
      isKnown: true,
      isUnread: false,
      payments: [],
    ),
    this.serverClock,
    this.contact,
    this.backups = const {},
    this.running = const {},
  });
  final Map<String, SendState> running;
  final Set<String> backups;
  final rust.EarlierPayments? earlier;
  final rust.ChainClockInfo? serverClock;
  final rust.ContactInfo? contact;
  final Object? error;
  final List<rust.ProposalInfo> items;
  final List<String> calls;
  final Object? failCancel;
  final List<rust.ProposalInfo> Function(String call)? after;

  @override
  ProposalsState build() => ProposalsState(
    items: items,
    loaded: true,
    error: error,
    refreshedAt: error == null ? now : null,
    earlier: earlier,
    payees: const payees_api.PayeeBook(known: []),
    serverClock: serverClock,
    contact: contact,
    backedUp: backups,
    sends: running,
  );

  Completer<List<rust.ProposalInfo>>? reads;

  @override
  Future<void> refresh() async {
    if (reads case final reads?) {
      state = state.copyWith(items: await reads.future);
    }
  }

  @override
  void refreshSoon() {}

  void hear(rust.ContactInfo contact) => state = ProposalsState(
    items: items,
    loaded: true,
    refreshedAt: now,
    earlier: earlier,
    serverClock: serverClock,
    contact: contact,
  );

  Object? refuseCheck;

  @override
  Future<void> checkHeightWith(String secondUrl) async {
    calls.add('check $secondUrl');
    if (refuseCheck case final refused?) throw refused;
    state = state.copyWith(forgetClock: true);
  }

  Object? refuseHistory;

  @override
  Future<void> reloadHistory() async {
    calls.add('get history again');
    if (refuseHistory case final refused?) throw refused;
    state = state.copyWith(clearError: true);
  }

  void _apply(String call) {
    calls.add(call);
    final next = after?.call(call);
    if (next != null) state = state.copyWith(items: next);
  }

  @override
  Future<rust.ApproveResult> approve(
    String id, {
    bool refresh = true,
    bool payAnyway = false,
  }) async {
    _apply(payAnyway ? 'approve $id anyway' : 'approve $id');
    return const rust.ApproveResult(completed: false);
  }

  @override
  Future<void> reject(String id) async => _apply('reject $id');

  @override
  Future<rust.CancelResult> cancelPayment(String id) async {
    calls.add('cancel $id');
    final answer = failCancel;
    if (answer != null && answer is! rust.CancelResult) throw answer;
    final next = after?.call('cancel $id');
    if (next != null) state = state.copyWith(items: next);
    if (answer is rust.CancelResult) return answer;
    return const rust.CancelResult(missingSignatures: 0);
  }

  @override
  Future<void> startSend(String id) async => _apply('send $id');

  rust.PaymentQuote? nextQuote;

  @override
  Future<rust.PaymentQuote> quote(List<rust.PaymentInput> payments) async =>
      nextQuote ?? quoteOf();

  Completer<void>? holdPropose;
  Object? refusePropose;
  String? landedBefore;
  rust.PaymentQuote? quoted;

  void show(List<rust.ProposalInfo> now) => state = state.copyWith(items: now);

  void unload() => state = const ProposalsState();

  @override
  Future<Proposed> proposePayment(
    List<rust.PaymentInput> payments, {
    required rust.PaymentQuote quote,
  }) async {
    calls.add('propose ${payments.length}');
    quoted = quote;
    await holdPropose?.future;
    if (refusePropose case final error?) throw error;
    if (landedBefore case final id?) return (id: id, isEarlier: true);
    return (id: 'new', isEarlier: false);
  }
}

rust.PaymentQuote quoteOf({
  int fee = 10000,
  int? sendsAt,
  int? approveBy,
  List<String> competesWith = const [],
  List<String> replaces = const [],
  rust.MayPayTwiceInfo? mayPayTwice,
}) => rust.PaymentQuote(
  mayPayTwice: mayPayTwice,
  feeZat: BigInt.from(fee),
  sendsAtHeight: sendsAt,
  approveByHeight: approveBy,
  countedZat: BigInt.zero,
  competesWith: competesWith,
  replaces: replaces,
);

class FakeAuthenticator implements DeviceAuthenticator {
  FakeAuthenticator(this.calls, {this.allow = true, this.hold});
  final List<String> calls;
  final bool allow;
  final Completer<void>? hold;

  @override
  Future<bool> hasScreenLock() async => true;

  @override
  Future<bool> authenticate(String reason) async {
    calls.add('unlock');
    await hold?.future;
    return allow;
  }
}

class FakePrivacy extends PrivacyModeNotifier {
  FakePrivacy([this.on = false]);
  final bool on;

  @override
  bool build() => on;
}

class FakeEndpoints extends EndpointsNotifier {
  static const usual = 'https://zec.rocks:443';
  static String zcashServer = usual;

  @override
  ZafeEndpoints build() => ZafeEndpoints(
    relayUrl: 'https://server.zafe.cash',
    lightwalletdUrl: zcashServer,
  );
}

rust.MayPayTwiceInfo mayPayTwice(String id, int until, {int others = 0}) =>
    rust.MayPayTwiceInfo(payment: id, untilHeight: until, others: others);

rust.ReviewInfo reviewOk({
  bool waits = false,
  rust.MayPayTwiceInfo? mayPayTwice,
}) => rust.ReviewInfo(
  mayPayTwice: mayPayTwice,
  verified: true,
  problem: '',
  feeZat: BigInt.from(10000),
  changeZat: zat(19.9999),
  isPublic: false,
  waits: waits,
);

rust.ReviewInfo reviewRefused(
  rust.RefusalReason reason, {
  rust.RefusalDetail? detail,
  String? rival,
}) => rust.ReviewInfo(
  verified: false,
  problem: 'core says no',
  refusal: reason,
  detail: detail,
  rival: rival,
  feeZat: BigInt.zero,
  changeZat: BigInt.zero,
  isPublic: false,
  waits: false,
);

final policy50 = rust.SpendingPolicy(
  limitZat: zat(50),
  periodDays: 7,
  delayDays: 1,
);

List<Override> vaultOverrides({
  required List<rust.ProposalInfo> items,
  required List<String> calls,
  VaultState? vault,
  FakeVault Function()? notifier,
  rust.ReviewInfo? review,
  rust.PolicyInfo? policy,
  Object? failCancel,
  bool allowUnlock = true,
  List<rust.ProposalInfo> Function(String call)? after,
  rust.PaymentQuote? quote,
  Completer<void>? holdPropose,
  Completer<void>? holdUnlock,
  DateTime? clockNow,
  Object? relayError,
  bool hideAmounts = false,
  bool changes = true,
  bool realAgain = false,
  List<rust.SpendingPolicy?>? created,
  rust.PaymentQuote? again,
  rust.ChainClockInfo? serverClock,
  rust.ContactInfo? contact,
  bool isEarlierUnread = false,
  Set<String> backups = const {},
  rust.SentBefore before = const rust.SentBefore(payments: [], unlogged: []),
  SignerNames? names,
  Map<String, SendState> sends = const {},
  DeviceAuthenticator? authenticator,
}) => [
  sentBeforeProvider.overrideWith(() => FakeSentBefore(before)),
  vaultProvider.overrideWith(
    notifier ?? () => FakeVault(vault ?? FakeVaultState(), created: created),
  ),
  proposalsProvider.overrideWith(
    () =>
        RecordingProposals(
            items,
            calls,
            failCancel: failCancel,
            after: after,
            error: relayError,
            serverClock: serverClock,
            contact: contact,
            earlier: rust.EarlierPayments(
              isKnown: !isEarlierUnread,
              isUnread: isEarlierUnread,
              payments: const [],
            ),
            backups: backups,
            running: sends,
          )
          ..nextQuote = quote
          ..holdPropose = holdPropose,
  ),
  privacyModeProvider.overrideWith(() => FakePrivacy(hideAmounts)),
  signerNamesProvider.overrideWithValue(names ?? defaultNames),
  endpointsProvider.overrideWith(FakeEndpoints.new),
  deviceAuthProvider.overrideWithValue(
    DeviceAuth(
      authenticator ??
          FakeAuthenticator(calls, allow: allowUnlock, hold: holdUnlock),
    ),
  ),
  proposalReviewProvider.overrideWith((ref, id) async => review ?? reviewOk()),
  policyProvider.overrideWith((ref) => AsyncData(policy)),
  if (!realAgain)
    proposeAgainProvider.overrideWith(
      (ref, id) async => again ?? quoteOf(replaces: [id]),
    ),
  if (changes) memberChangesProvider.overrideWith(() => FakeChanges([], [])),
  nowProvider.overrideWithValue(
    () => clockNow ?? (vault as FakeVaultState?)?.at ?? now,
  ),
];

Future<void> pumpRoute(
  WidgetTester tester, {
  required String location,
  required Map<String, Widget Function(GoRouterState state)> routes,
  required List<Override> overrides,
  Size size = const Size(390, 844),
  double textScale = 1,
  AppThemeData? theme,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    initialLocation: location,
    routes: [
      for (final MapEntry(key: path, value: build) in routes.entries)
        GoRoute(path: path, builder: (_, state) => build(state)),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp.router(
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: AppTheme(data: theme ?? AppThemeData.dark, child: child!),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Finder pairWords(String words) =>
    find.byWidgetPredicate((w) => w is WordsBlock && w.words == words);

String shownText(WidgetTester tester) => [
  for (final t in tester.widgetList<Text>(find.byType(Text)))
    t.data ?? t.textSpan?.toPlainText() ?? '',
].join('\n').replaceAll('\u00a0', ' ');

Future<void> settleTaps(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

class FakeApi implements RustLibApi {
  static final answers = <String, Object? Function(Invocation call)>{};

  @override
  MoveLinkInfo crateApiRelayMoveParseMoveLink({required String text}) {
    final parts = text.trim().split('#').last.split(',');
    if (parts.length != 2) throw const FormatException('not a move link');
    return MoveLinkInfo(
      vaultId: parts.last,
      relayUrl: 'https://${parts.first}',
      host: parts.first,
      link: 'https://zafe.cash/move-server#${parts.first},${parts.last}',
    );
  }

  @override
  String crateApiRelayMoveMoveShareText({
    required String vaultName,
    required String host,
    required String link,
  }) => '$vaultName to $host: $link';

  static final checks = <String, payees_api.PayeeCheck>{};
  static List<String>? withoutVault = const [];
  static Completer<void>? holdWithoutVault;

  @override
  Future<bool> crateApiVaultVaultMayExist({required String stateDir}) async =>
      false;

  @override
  Future<List<String>> crateApiVaultSignersWithoutVault({
    required List<int> seeds,
    required List<int> material,
  }) async {
    await holdWithoutVault?.future;
    return withoutVault ?? (throw StateError('no answer'));
  }

  @override
  List<payees_api.PayeeCheck> crateApiPayeesCheckPayees({
    required String networkName,
    required payees_api.PayeeBook book,
    required List<String> addresses,
  }) => [
    for (final address in addresses)
      checks[address] ?? const payees_api.PayeeCheck(),
  ];

  static const backupWords =
      'abandon category disorder electric february general happy '
      'industry journey kangaroo language mushroom';

  static final held = <String, rust.HeldIds>{};

  static rust.HeldIds heldBy(List<int> kept) =>
      held[kept.join()] ?? const rust.HeldIds(current: vaultId, earlier: []);

  @override
  rust.HeldIds crateApiVaultHeldVaultIds({required List<int> material}) =>
      heldBy(material);

  @override
  rust.HeldIds crateApiLinkedLinkedVaultIds({required List<int> view}) =>
      heldBy(view);

  static var draftBytesLeft = 2048;

  @override
  payments_api.DraftRequest crateApiPaymentsDraftRequest({
    required List<rust.PaymentInput> payments,
  }) {
    final fit = draftBytesLeft ~/ 180;
    return payments_api.DraftRequest(
      uri: payments.length > fit ? null : 'zcash:?${payments.length}',
      firstThatFit: payments.length > fit ? fit : payments.length,
    );
  }

  static Future<bool> Function()? seat;
  static Future<rust.PaymentQuote> Function()? quoteNow;
  static var proposed = 0;
  static String? addressLeft;

  @override
  int? crateApiVaultNu7ActivationHeight({required String network}) => null;

  @override
  BigInt? crateApiPaymentsParseZec({required String text}) {
    final value = double.tryParse(text);
    return value == null ? null : zat(value);
  }

  @override
  int crateApiPaymentsMemoLength({required String memo}) => memo.length;

  @override
  payments_api.AddressCheck crateApiPaymentsCheckAddress({
    required String networkName,
    required String address,
  }) => payments_api.AddressCheck(
    valid: address.startsWith(RegExp('u1|t1')),
    isPublic: address.startsWith('t1'),
    reason: address.startsWith(RegExp('u1|t1'))
        ? ''
        : 'This isn\'t a Zcash address',
  );

  static payments_api.ScannedRequest? scanned;

  @override
  payments_api.ScannedRequest crateApiPaymentsParsePaymentRequest({
    required String networkName,
    required String text,
  }) => scanned != null
      ? scanned!
      : text.contains('u1')
      ? payments_api.ScannedRequest(
          payments: [
            payments_api.ScannedPayment(
              address: text.split(':').last.split('?').first,
              amountZat: zat(num.parse(text.split('amount=').last)),
              memo: '',
              label: '',
              message: '',
            ),
          ],
          problem: '',
        )
      : const payments_api.ScannedRequest(
          payments: [],
          problem: 'The address isn\'t valid',
        );

  static final keptLinks = <String, String>{};

  static BigInt? relayReached;
  static BigInt? relayDownSince;
  static RelayCheck? relayAnswers;

  @override
  RelayStatusInfo crateApiVaultVaultRelayStatus({required String vaultId}) =>
      RelayStatusInfo(
        lastReached: relayReached,
        unreachableSince: relayDownSince,
      );

  @override
  Future<RelayCheck> crateApiEndpointsCheckRelay({
    required String relayUrl,
  }) async => relayAnswers ?? (throw relayDownError);

  @override
  Future<rust.SentBefore> crateApiVaultOpsSentBeforeMemberChanges({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) async => const rust.SentBefore(payments: [], unlogged: []);

  @override
  Future<String?> crateApiDesktopStoreDesktopStoreRead({
    required String key,
  }) async => keptLinks[key];

  @override
  Future<void> crateApiDesktopStoreDesktopStoreWrite({
    required String key,
    required String value,
  }) async => keptLinks[key] = value;

  @override
  Future<void> crateApiDesktopStoreDesktopStoreDelete({
    required String key,
  }) async => keptLinks.remove(key);

  @override
  bool crateApiLinkIsLinkCode({required String text}) => false;

  @override
  members_api.JoinInviteInfo crateApiMembersReadJoinInvite({
    required String invite,
  }) => members_api.JoinInviteInfo(
    vaultId: vaultId,
    name: 'Grants',
    threshold: 2,
    members: 3,
    proposer: maya,
    relayUrl: 'https://server.zafe.cash',
    network: 'main',
    policy: policy50,
  );

  @override
  Future<members_api.JoinStep> crateApiMembersJoinStep({
    required List<int> seeds,
    required String invite,
    required String stateDir,
    required String confirmedWords,
  }) async => members_api.JoinStep(
    peers: const [
      members_api.JoinPeer(
        member: me,
        isProposer: true,
        words: 'regular fancy about business orange trap',
      ),
      members_api.JoinPeer(
        member: maya,
        isProposer: false,
        words: 'ocean timber lamp verify window copper',
      ),
    ],
    wordsConfirmed: confirmedWords.isNotEmpty,
  );

  @override
  rust.VaultSizes crateApiVaultVaultSizes() =>
      const rust.VaultSizes(fewestMembers: 2, mostMembers: 10);

  @override
  bool crateApiBackupIsOldBackup({required List<int> data}) {
    const magic = 'ZAFEBAK';
    const prefix = 'zafe-backup-v1:';
    final text = String.fromCharCodes(data);
    final file =
        text.startsWith(
          '$prefix${base64.encode(magic.codeUnits.sublist(0, 6))}',
        )
        ? String.fromCharCodes(
            base64.decode(text.substring(prefix.length, prefix.length + 12)),
          )
        : text;
    return file.startsWith(magic) &&
        file.length > magic.length &&
        file.codeUnitAt(magic.length) <= 3;
  }

  @override
  rust.InviteInfo crateApiVaultParseInvite({required String invite}) {
    if (!invite.trim().startsWith('zafe-invite-v')) {
      throw const ZafeError(
        kind: ZafeErrorKind.invalidInput,
        message: 'not an invite',
        endpoint: ZafeEndpoint.relay,
      );
    }
    return rust.InviteInfo(
      vaultId: vaultId,
      name: 'Grants',
      threshold: 2,
      members: 3,
      creatorHex: maya,
      relayUrl: 'https://server.zafe.cash',
      policy: policy50,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString();
    for (final MapEntry(key: part, value: answer) in answers.entries) {
      if (name.contains(part)) return answer(invocation);
    }
    if (name.contains('SeatInEffect')) {
      if (seat case final now?) return now();
    }
    if (name.contains('AddressLeftIn')) return Future.value(addressLeft);
    if (name.contains('QuotePayment')) {
      if (quoteNow case final now?) return now();
    }
    if (name.contains('ProposePayment')) {
      proposed++;
      return Future.value('new');
    }
    if (name.contains('WatchVault')) return const Stream<Never>.empty();
    if (name.contains('StopVaultWatch')) return null;
    if (name.contains('IdentityPublicKey')) return me;
    if (name.contains('SuggestBackupPassphrase')) {
      return backupWords;
    }
    if (name.contains('ExportVaultBackup')) {
      return Future.value(
        ExportedBackup(bytes: Uint8List(8), text: 'zafe-backup'),
      );
    }
    if (name.contains('DesktopStoreReadAll')) {
      return Future.value(<DesktopStoreEntry>[]);
    }
    if (name.contains('DesktopStoreRead')) return Future<String?>.value();
    if (name.contains('DesktopStoreWrite') ||
        name.contains('DesktopStoreDelete')) {
      return Future<void>.value();
    }
    return super.noSuchMethod(invocation);
  }
}

bool _mocked = false;

void mockBridge() {
  if (_mocked) return;
  _mocked = true;
  RustLib.initMock(api: FakeApi());
}

rust.SpendingPolicy policyOf(num limit, {int period = 7, int delay = 1}) =>
    rust.SpendingPolicy(
      limitZat: zat(limit),
      periodDays: period,
      delayDays: delay,
    );

class FakeReceived extends ReceivedNotifier {
  FakeReceived([this.items = const []]);
  final List<rust.ReceivedInfo> items;

  @override
  ReceivedState build() => ReceivedState(items: items, loaded: true);
}

class FakeSentBefore extends SentBeforeNotifier {
  FakeSentBefore([
    this.before = const rust.SentBefore(payments: [], unlogged: []),
  ]);
  final rust.SentBefore before;

  @override
  SentBeforeState build() => SentBeforeState.of(before);

  @override
  Future<void> refresh() async {}
}

class FakeSpends extends UnapprovedSpendsNotifier {
  FakeSpends([this.spends = const []]);
  final List<rust.UnapprovedSpendDetail> spends;

  @override
  List<rust.UnapprovedSpendDetail> build() => spends;
}

class FakeSeen extends SeenCancels {
  @override
  Set<String> build() => const {};

  @override
  Future<void> markSeen(String proposalId) async {
    state = {...state, proposalId};
  }
}

class FakePrice extends ZecPriceNotifier {
  @override
  double? build() => null;
}

class FakeUpdate extends AppUpdateNotifier {
  @override
  AppUpdateState build() => AppUpdateState.values.first;
}

class FakeUnproven extends UnprovenSpendsNotifier {
  FakeUnproven(this.spends);
  final List<rust.UnprovenSpendInfo> spends;

  @override
  List<rust.UnprovenSpendInfo> build() => spends;
}

rust.UnprovenSpendInfo unproven(rust.UnprovenReason reason) =>
    rust.UnprovenSpendInfo(
      txId: '5e1f' * 16,
      height: tipHeight - 20,
      claimsZat: BigInt.from(200000000),
      reason: reason,
    );

List<Override> homeOverrides({
  List<rust.UnapprovedSpendDetail> unapproved = const [],
  bool isBackedUp = true,
  List<rust.ReceivedInfo> received = const [],
  List<rust.UnprovenSpendInfo> unproven = const [],
}) => [
  unprovenSpendsProvider.overrideWith(() => FakeUnproven(unproven)),
  zecPriceProvider.overrideWith(FakePrice.new),
  appUpdateProvider.overrideWith(FakeUpdate.new),
  seenCancelsProvider.overrideWith(FakeSeen.new),
  receivedProvider.overrideWith(() => FakeReceived(received)),
  unapprovedSpendsProvider.overrideWith(() => FakeSpends(unapproved)),
  backupStatusProvider.overrideWith((ref) async => isBackedUp),
  otherVaultsWaitingProvider.overrideWith((ref) async => false),
  notificationsEnabledProvider.overrideWith((ref) async => true),
  hasScreenLockProvider.overrideWith((ref) async => true),
];

const offlineError = ZafeError(
  kind: ZafeErrorKind.network,
  message: 'no route',
  endpoint: ZafeEndpoint.none,
);

const relayDownError = ZafeError(
  kind: ZafeErrorKind.network,
  message: 'connection refused',
  endpoint: ZafeEndpoint.relay,
);

const relayBusyError = ZafeError(
  kind: ZafeErrorKind.serverBusy,
  message: 'the server is busy. Try again in 5 s',
  endpoint: ZafeEndpoint.relay,
);

const nina = '0b92e4a1c3d5e7f9012a4b6c8d0e2f4a6b8c0d2e4f6a8b0c2d4e6f8a0b2c9d8c';

rust.ChangeDeclineInfo declineOf(String member) =>
    rust.ChangeDeclineInfo(member: member, at: secs(proposedAt));

members_api.MemberChangeInfo change(
  String id, {
  String proposer = me,
  members_api.MemberChangeStage stage = members_api.MemberChangeStage.open,
  members_api.MemberChangeAction action =
      members_api.MemberChangeAction.nothing,
  List<String> leaving = const [ravi],
  List<members_api.JoinerInfo> joiners = const [],
  List<String> ready = const [],
  List<String> approvals = const [],
  int? movesAt,
  num moving = 142.3748,
  num leftBehind = 0,
  bool lateCanFollow = true,
  num stuck = 0,
  bool canTakeBack = false,
  int newThreshold = 2,
  int oldThreshold = 2,
  int oldMembers = 3,
  int? newMembers,
  int? joining,
  List<members_api.MemberChangeBlocker> blockers = const [],
  int waitSecs = 0,
  bool canFollow = false,
  int? followsAt,
  int? doneAt,
  bool isPutAway = false,
  int? approveBy,
  List<members_api.LateCoinsInfo> stuckAtOld = const [],
  members_api.RoomCrowd crowd = members_api.RoomCrowd.usual,
  List<String> declined = const [],
}) => members_api.MemberChangeInfo(
  crowd: crowd,
  declined: [for (final d in declined) declineOf(d)],
  id: id,
  proposer: proposer,
  createdAt: secs(proposedAt),
  stage: stage,
  leaving: leaving,
  staying: [
    for (final m in members3)
      if (!leaving.contains(m)) m,
  ],
  joiners: joiners,
  oldThreshold: oldThreshold,
  oldMembers: oldMembers,
  newThreshold: newThreshold,
  newMembers:
      newMembers ??
      members3.length - leaving.length + (joining ?? joiners.length),
  everyoneMustApprove: newThreshold == (newMembers ?? 3) && newMembers != null,
  ready: ready,
  readyNeeded: newThreshold,
  approvals: approvals,
  movesAtHeight: movesAt,
  movingZat: zat(moving),
  leftBehindZat: zat(leftBehind),
  lateCoinsCanFollow: lateCanFollow,
  stuckIfApprovedZat: zat(stuck),
  blockers: blockers,
  joining: joining ?? joiners.length,
  waitBlocks: waitSecs ~/ 25,
  waitSecs: BigInt.from(waitSecs),
  canFollow: canFollow,
  followsAtHeight: followsAt,
  doneAtHeight: doneAt,
  isPutAway: isPutAway,
  approveByHeight: approveBy,
  stuckAtOldAddresses: stuckAtOld,
  stuckAtOldZat: _sumOf(stuckAtOld),
  canTakeBack: canTakeBack,
  action: action,
);

members_api.JoinerInfo joiner({
  String? key = nina,
  members_api.JoinerState state = members_api.JoinerState.wordsToCompare,
  String? words = 'regular fancy about business orange trap',
  bool confirmed = false,
  bool hasStarted = false,
}) => members_api.JoinerInfo(
  hasStarted: hasStarted,
  member: key,
  state: state,
  words: words,
  confirmedByMe: confirmed,
);

class FakeChanges extends MemberChangesNotifier {
  FakeChanges(this.changes, this.late, {this.next, this.isBusy = false});
  final bool isBusy;
  final List<members_api.MemberChangeInfo>? next;
  final List<members_api.MemberChangeInfo> changes;
  final List<members_api.LateCoinsInfo> late;

  @override
  MemberChangesState build() => MemberChangesState(
    changes: changes,
    late: late,
    loaded: true,
    isServerBusy: isBusy,
  );

  void unload({String? error}) => state = MemberChangesState(error: error);

  @override
  Future<void> refresh() async {
    if (next case final now?) {
      state = MemberChangesState(changes: now, late: late, loaded: true);
    }
  }

  @override
  void refreshSoon() {}
}

class RecordingChangeActions implements MemberChangeActions {
  RecordingChangeActions(
    this.calls, {
    this.failWith,
    this.failsOnce = false,
    this.followed = true,
    this.declines = true,
    this.previewOf,
    this.isBackedUp = true,
    Set<String> keptBackups = const {},
    PastChangeStore? past,
    this.ref,
  }) : past = past ?? MemoryPastChanges(),
       keptBackups = {...keptBackups};
  final Ref? ref;
  final PastChangeStore past;
  final members_api.MemberChangePreview Function(
    List<String> leaving,
    int joining,
    int threshold,
  )?
  previewOf;
  final bool isBackedUp;
  final List<String> calls;
  final Object? failWith;
  final bool failsOnce;
  var _failed = false;
  final bool followed;
  final bool declines;

  void _maybeFail() {
    if (failsOnce && _failed) return;
    _failed = true;
    if (failWith case final error?) throw error;
  }

  @override
  Future<members_api.MemberChangeProposed> propose({
    required List<String> leaving,
    required int joining,
    required int threshold,
  }) async {
    calls.add('propose leave=${leaving.length} join=$joining k=$threshold');
    _maybeFail();
    return members_api.MemberChangeProposed(
      id: 'new',
      invite: joining > 0 ? 'zafe-join-v2:abc' : null,
    );
  }

  @override
  Future<String?> invite(String changeId) async => 'zafe-join-v2:abc';

  @override
  Future<void> confirmWords(String id, String joiner, String words) async =>
      calls.add('words $words');

  @override
  Future<void> dismiss(String id, String stranger) async =>
      calls.add('dismiss');

  @override
  Future<void> saveNext(String id) async => calls.add('save next');

  @override
  Future<void> ready(String id) async => calls.add('ready');

  @override
  Future<void> approve(String id, {required BigInt stuckSeen}) async {
    calls.add(
      stuckSeen == BigInt.zero
          ? 'approve change'
          : 'approve change seeing $stuckSeen',
    );
    _maybeFail();
  }

  @override
  Future<bool> decline(String id) async {
    calls.add('decline change');
    _maybeFail();
    return declines;
  }

  @override
  Future<void> takeBack(String id) async {
    calls.add('take back');
    _maybeFail();
  }

  @override
  Future<String> callOff(String id) async {
    calls.add('call off');
    return 'cancel1';
  }

  @override
  Future<bool> follow({String summary = ''}) async {
    calls.add('follow');
    if (followed) {
      await past.write(vaultId, [
        PastChange(at: now, text: summary),
        ...await past.read(vaultId),
      ]);
    }
    return followed;
  }

  @override
  Future<void> seenSwitch() async {
    calls.add('seen switch');
    await past.write(vaultId, [
      for (final c in await past.read(vaultId))
        PastChange(at: c.at, text: c.text, seen: true),
    ]);
    ref?.invalidate(pastChangesProvider);
  }

  @override
  Future<List<String>> moveLate() async {
    calls.add('move late');
    _maybeFail();
    return const ['p9'];
  }

  @override
  Future<members_api.MemberChangePreview> preview({
    required List<String> leaving,
    required int joining,
    required int threshold,
  }) async =>
      previewOf?.call(leaving, joining, threshold) ??
      members_api.MemberChangePreview(
        stuckAtOldAddresses: const [],
        stuckAtOldZat: BigInt.zero,
        everyoneMustApprove: false,
        lateCoinsCanFollow: true,
        stuckIfApprovedZat: BigInt.zero,
        waitBlocks: 0,
        waitSecs: BigInt.zero,
        blockers: const [],
      );

  @override
  Future<void> putAway(String id) async {
    calls.add('put away');
    _maybeFail();
  }

  @override
  Future<List<String>> combine() async {
    calls.add('combine');
    _maybeFail();
    return const ['c1'];
  }

  @override
  Future<bool> backedUp(String changeId) async {
    if (isBackedUp) keptBackups.add(changeId);
    return isBackedUp;
  }

  final Set<String> keptBackups;

  @override
  Future<bool> hasNextBackup(String changeId) async =>
      keptBackups.contains(changeId);
}

List<Override> changeOverrides({
  List<members_api.MemberChangeInfo> changes = const [],
  List<members_api.LateCoinsInfo> late = const [],
  List<String>? calls,
  Object? failWith,
  bool followed = true,
  members_api.MemberChangePreview Function(List<String>, int, int)? previewOf,
  bool isBackedUp = true,
  Set<String> keptBackups = const {},
  PastChangeStore? past,
  List<members_api.MemberChangeInfo>? next,
  bool isBusy = false,
}) => [
  memberChangesProvider.overrideWith(
    () => FakeChanges(changes, late, next: next, isBusy: isBusy),
  ),
  memberChangeActionsProvider.overrideWith(
    (Ref ref) => RecordingChangeActions(
      calls ?? [],
      failWith: failWith,
      failsOnce: next != null,
      followed: followed,
      previewOf: previewOf,
      isBackedUp: isBackedUp,
      keptBackups: keptBackups,
      past: past,
      ref: ref,
    ),
  ),
  if (past != null) pastChangeStoreProvider.overrideWith((ref) => past),
];

const joinPeers = [
  members_api.JoinPeer(
    member: maya,
    isProposer: true,
    words: 'regular fancy about business orange trap',
  ),
  members_api.JoinPeer(
    member: ravi,
    isProposer: false,
    words: 'ocean timber lamp verify window copper',
  ),
];

class FakeJoinActions implements JoinActions {
  FakeJoinActions(
    this.calls, {
    this.peers = joinPeers,
    this.failWith,
    this.saidOver = const [],
    this.restored = '',
    this.crowd = members_api.RoomCrowd.usual,
  });
  final members_api.RoomCrowd crowd;
  final String restored;
  final List<String> saidOver;

  @override
  Future<List<String>> over(String id) async => saidOver;
  final List<String> calls;
  final List<members_api.JoinPeer> peers;
  final Object? failWith;
  String confirmed = '';
  final sent = <String>[];

  @override
  Future<members_api.JoinStep> step(String id, String confirmedWords) async {
    sent.add(confirmedWords);
    if (confirmedWords.isNotEmpty && confirmedWords != confirmed) {
      calls.add('confirm $confirmedWords');
      if (failWith case final error?) throw error;
      confirmed = confirmedWords;
    }
    return members_api.JoinStep(
      crowd: crowd,
      peers: peers,
      wordsConfirmed: confirmedWords.isNotEmpty,
    );
  }

  @override
  Future<String> confirmedWords(String id) async => restored;

  @override
  Future<void> forgetConfirmed(String id) async => calls.add('forget words');

  @override
  Future<void> startWatch(BuildContext context) async {}

  @override
  Future<void> ready(String id) async {
    calls.add('ready');
    if (failWith case final error?) throw error;
  }
}

List<Override> joinOverrides({
  List<String>? calls,
  List<members_api.JoinPeer> peers = joinPeers,
  Object? failWith,
  String confirmed = '',
  List<String> over = const [],
  String restored = '',
  members_api.RoomCrowd crowd = members_api.RoomCrowd.usual,
}) => [
  joinActionsProvider.overrideWith(
    (Ref ref) => FakeJoinActions(
      calls ?? [],
      peers: peers,
      failWith: failWith,
      saidOver: over,
      restored: restored,
      crowd: crowd,
    )..confirmed = confirmed,
  ),
];

members_api.MemberChangeBlocker blocker({
  members_api.MemberChangeBlockerKind kind =
      members_api.MemberChangeBlockerKind.payment,
  members_api.MemberChangeBlockerState state =
      members_api.MemberChangeBlockerState.canGoOut,
  String id = 'w',
  num amount = 80,
  int? clearAt,
}) => members_api.MemberChangeBlocker(
  kind: kind,
  id: id,
  amountZat: zat(amount),
  state: state,
  clearAtHeight: clearAt,
);

const oldAddress =
    'u1old8r3k2mxq7v5c9t4w6y8z2a4s6d8f0g2h4j6k8l0q2w4e6r8t0y2u4i6o8p0a2s4d6f8g0h2j4k';

members_api.LateCoinsInfo lateAt({
  String address = oldAddress,
  num amount = 2,
  int holders = 2,
  bool canSign = true,
  String? move,
}) => members_api.LateCoinsInfo(
  address: address,
  amountZat: zat(amount),
  holders: holders,
  required_: 2,
  isStuck: holders < 2,
  canSign: canSign,
  movePayment: move,
);

members_api.LateCoinsInfo stuckAfter({
  String address = oldAddress,
  num amount = 2,
}) => lateAt(address: address, amount: amount, holders: 1, canSign: false);

BigInt _sumOf(List<members_api.LateCoinsInfo> coins) =>
    coins.fold(BigInt.zero, (sum, c) => sum + c.amountZat);

members_api.MemberChangePreview previewWith({
  bool everyone = false,
  bool lateCanFollow = true,
  num stuck = 0,
  int waitSecs = 0,
  List<members_api.MemberChangeBlocker> blockers = const [],
  List<members_api.LateCoinsInfo> stuckAtOld = const [],
}) => members_api.MemberChangePreview(
  stuckAtOldAddresses: stuckAtOld,
  stuckAtOldZat: _sumOf(stuckAtOld),
  everyoneMustApprove: everyone,
  lateCoinsCanFollow: lateCanFollow,
  stuckIfApprovedZat: zat(stuck),
  waitBlocks: waitSecs ~/ 25,
  waitSecs: BigInt.from(waitSecs),
  blockers: blockers,
);

List<Override> seatOverrides({
  bool inEffect = true,
  List<String> over = const [],
  bool fails = false,
}) => [
  seatProvider.overrideWith(
    (ref) async =>
        fails ? throw offlineError : SeatState(inEffect: inEffect, over: over),
  ),
];

class MemoryPastChanges implements PastChangeStore {
  MemoryPastChanges([List<PastChange> initial = const []])
    : _changes = [...initial];
  List<PastChange> _changes;

  @override
  Future<List<PastChange>> read(String vaultId) async => _changes;

  @override
  Future<void> write(String vaultId, List<PastChange> changes) async =>
      _changes = changes;
}

void emptyPreferences() =>
    SharedPreferences.setMockInitialValues({kNotificationsPrimedKey: true});

void keptPreferences(Map<String, Object> values) =>
    SharedPreferences.setMockInitialValues({
      kNotificationsPrimedKey: true,
      ...values,
    });
