import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors/sync_failure.dart' show isServerBusy;
import '../core/errors/zafe_error_copy.dart';
import '../core/storage/my_name.dart';
import '../core/storage/payment_tries.dart';
import '../core/storage/vault_summaries.dart';
import '../core/formatting/chain_day.dart';
import '../features/payments/cancel_words.dart' show kMayBeOut, kSendNotThrough;
import '../notifications/actionable.dart' show actionableCount;
import '../notifications/notices.dart' show VaultFacts;
import '../notifications/seen.dart';
import 'member_changes_provider.dart';
import '../notifications/vault_watch.dart'
    show recordHistoryRead, reregisterPush;
import '../rust/api/error.dart';
import '../rust/api/linked.dart' as linked_api;
import '../rust/api/names.dart' show SignerName;
import '../rust/api/payees.dart' show PayeeBook;
import '../rust/api/relay_log.dart' as rust_relay_log;
import '../rust/api/vault_log.dart' as rust_log;
import '../rust/api/vault_ops.dart' as rust;
import '../services/relaunch_guard.dart';
import 'chain_clock_provider.dart' show nowProvider;
import 'endpoints_provider.dart';
import 'last_seen_provider.dart';
import 'relay_move_provider.dart';
import 'second_server.dart';
import 'vault_provider.dart';

class SendState {
  const SendState({this.txid, this.error, this.mayBeOut = false});

  SendState.failed(Object why)
    : txid = null,
      error = zafeErrorMessage(why),
      mayBeOut = why is ZafeError && why.kind == ZafeErrorKind.coinsMayBeSpent;

  final String? txid;

  final String? error;

  final bool mayBeOut;

  String get problem => mayBeOut ? kMayBeOut : kSendNotThrough;

  bool get running => error == null && txid == null;
}

class ProposalsState {
  const ProposalsState({
    this.items = const [],
    this.loaded = false,
    this.error,
    this.sends = const {},
    this.newerVersionEntries = 0,
    this.refreshedAt,
    this.sharedNames = const {},
    this.backedUp = const {},
    this.relayMoves = const [],
    this.serverClock,
    this.contact,
    this.earlier,
    this.payees,
  });

  final PayeeBook? payees;

  final List<rust.ProposalInfo> items;
  final bool loaded;

  final Object? error;

  final DateTime? refreshedAt;

  bool get hasReadHistory => refreshedAt != null && error == null;

  final Map<String, SendState> sends;

  final int newerVersionEntries;

  final Map<String, String> sharedNames;

  final Set<String> backedUp;

  final List<rust_log.RelayMoveRecord> relayMoves;

  final rust.ChainClockInfo? serverClock;

  final rust.ContactInfo? contact;

  final rust.EarlierPayments? earlier;

  rust.EarlierPayments? get earlierPayments =>
      earlier ??
      const rust.EarlierPayments(isKnown: false, isUnread: false, payments: []);

  String get stages =>
      [for (final p in items) '${p.id}:${p.stage.name}'].join(',');

  rust.ProposalInfo? byId(String id) {
    for (final p in items) {
      if (p.id == id) return p;
    }
    return null;
  }

  ProposalsState copyWith({
    List<rust.ProposalInfo>? items,
    bool? loaded,
    Object? error,
    bool clearError = false,
    Map<String, SendState>? sends,
    int? newerVersionEntries,
    DateTime? refreshedAt,
    Map<String, String>? sharedNames,
    Set<String>? backedUp,
    List<rust_log.RelayMoveRecord>? relayMoves,
    rust.ChainClockInfo? serverClock,
    bool forgetClock = false,
    rust.ContactInfo? contact,
    rust.EarlierPayments? earlier,
    PayeeBook? payees,
  }) => ProposalsState(
    items: items ?? this.items,
    loaded: loaded ?? this.loaded,
    error: clearError ? null : (error ?? this.error),
    sends: sends ?? this.sends,
    newerVersionEntries: newerVersionEntries ?? this.newerVersionEntries,
    refreshedAt: refreshedAt ?? this.refreshedAt,
    sharedNames: sharedNames ?? this.sharedNames,
    backedUp: backedUp ?? this.backedUp,
    relayMoves: relayMoves ?? this.relayMoves,
    serverClock: forgetClock ? null : serverClock ?? this.serverClock,
    contact: contact ?? this.contact,
    earlier: earlier ?? this.earlier,
    payees: payees ?? this.payees,
  );
}

const kFirstTryUnknown =
    'Zafe couldn\'t check if your first try went through, so nothing was '
    'proposed again. Try again.';

typedef Proposed = ({String id, bool isEarlier});

bool mayStillPay(rust.ProposalInfo p) => switch (p.stage) {
  rust.ProposalStage.cancelled ||
  rust.ProposalStage.lost ||
  rust.ProposalStage.expired =>
    p.mayGoOutUntilHeight != null || p.serverDoubt != null,
  rust.ProposalStage.open ||
  rust.ProposalStage.waiting ||
  rust.ProposalStage.approved ||
  rust.ProposalStage.rejected ||
  rust.ProposalStage.notApproved ||
  rust.ProposalStage.stopped ||
  rust.ProposalStage.cancelling ||
  rust.ProposalStage.cantTellYet ||
  rust.ProposalStage.sending ||
  rust.ProposalStage.sent => true,
};

bool _isUnderWayOrPaid(rust.ProposalInfo p) => switch (p.stage) {
  rust.ProposalStage.open ||
  rust.ProposalStage.waiting ||
  rust.ProposalStage.approved ||
  rust.ProposalStage.cantTellYet ||
  rust.ProposalStage.sending ||
  rust.ProposalStage.sent => true,
  _ => false,
};

const _twinFor = Duration(days: 3);

List<PaidTo> _paidIn(rust.ProposalInfo p) => [
  for (final to in p.payments) (to.address, to.amountZat, to.memo),
];

rust.ProposalInfo? recentTwin(
  List<rust.ProposalInfo> proposals,
  List<rust.PaymentInput> payments, {
  required DateTime now,
}) {
  final asked = PaymentTry(
    since: now.subtract(_twinFor).millisecondsSinceEpoch ~/ 1000,
    payments: [for (final to in payments) (to.address, to.amountZat, to.memo)],
  );
  for (final p in proposals) {
    if (_isUnderWayOrPaid(p) && _isTheOne(asked, p)) return p;
  }
  return null;
}

bool _isTheOne(PaymentTry started, rust.ProposalInfo p) =>
    p.isMine &&
    p.createdAt.toInt() >= started.since &&
    started.pays(_paidIn(p));

class ProposalsNotifier extends Notifier<ProposalsState> {
  bool _refreshing = false;

  bool _again = false;

  String? _sendsOf;

  @override
  ProposalsState build() {
    final key = ref.watch(vaultProvider.select((v) => v.vaultKey));
    final id = ref.read(vaultProvider).activeId;
    final sends = id == _sendsOf ? stateOrNull?.sends : null;
    _sendsOf = id;
    _policy = null;
    _spentRecorded = null;
    ref.listen(lastSeenProvider, (_, last) {
      if (last?.vaultKey == key && !state.loaded) {
        state = _copyOf(last, state.sends);
      }
    });
    ref.listen(endpointsProvider.select((e) => e.lightwalletdUrl), (_, _) {
      state = state.copyWith(forgetClock: true);
      refreshSoon();
    });
    final last = ref.read(lastSeenProvider);
    return _copyOf(last?.vaultKey == key ? last : null, sends ?? const {});
  }

  static ProposalsState _copyOf(
    LastSeenVault? last,
    Map<String, SendState> sends,
  ) => ProposalsState(
    items: last?.seen.proposals ?? const [],
    payees: last?.seen.payees,
    loaded: last != null,
    sends: sends,
  );

  bool _isOver(VaultState asked) => _vault.vaultKey != asked.vaultKey;

  VaultState get _vault => ref.read(vaultProvider);

  String get _lightwalletdUrl => ref.read(endpointsProvider).lightwalletdUrl;

  static String _fingerprint(List<rust.ProposalInfo> items) => [
    for (final p in items)
      '${p.id}:${p.stage.name}:${p.approvals.length}:${p.rejections.length}',
  ].join(',');

  int? get _height => _vault.balance?.height;

  void refreshSoon() {
    if (_refreshing) {
      _again = true;
      return;
    }
    unawaited(refresh());
  }

  Future<void> refreshFresh() async {
    while (_refreshing) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await refresh();
  }

  Future<void> refresh() async {
    if (!_vault.hasVault || _refreshing) return;
    _refreshing = true;
    final asked = _vault;
    try {
      await _loadLog(asked);
      if (!_isOver(asked)) await _loadProposals(_vault);
    } catch (e) {
      debugPrint('refresh failed: ${describeError(e)}');
      final copy = isServerBusy(e) && state.loaded
          ? null
          : await _copyWithout(asked, e);
      if (!_isOver(asked)) {
        state = state.copyWith(error: e, items: copy, forgetClock: true);
      }
    } finally {
      _refreshing = false;
      if (_isOver(asked)) _again = true;
      if (_again) {
        _again = false;
        unawaited(refresh());
      }
    }
  }

  static Future<List<rust.ProposalInfo>?> _copyWithout(
    VaultState vault,
    Object error,
  ) async {
    final isRelay = error is ZafeError && error.endpoint == ZafeEndpoint.relay;
    final source = vault.source;
    if (!isRelay || source == null || vault.isLinked) return null;
    try {
      return (await rust.lastSeen(source: source))?.proposals;
    } catch (e) {
      debugPrint('reading the copy failed: ${describeError(e)}');
      return null;
    }
  }

  Future<void> _loadLog(VaultState vault) async {
    final view = vault.view;
    try {
      final log = view != null
          ? await linked_api.loadLinkedVaultLog(
              seeds: vault.identity!,
              view: view,
            )
          : await rust_log.loadVaultLog(
              seeds: vault.identity!,
              material: vault.material!,
            );
      if (_isOver(vault)) return;
      state = state.copyWith(
        clearError: true,
        newerVersionEntries: log.newerVersionEntries,
        refreshedAt: DateTime.now(),
        sharedNames: {for (final n in log.sharedNames) n.keyHex: n.name},
        backedUp: log.backedUp.toSet(),
        relayMoves: log.moves,
      );
      if (view != null) return;
      final id = vault.activeId!;
      if (log.updatedMaterial case final updated?) {
        final isReplaced = await ref
            .read(vaultProvider.notifier)
            .replaceMaterial(id, updated, madeFrom: vault.material);
        if (isReplaced) unawaited(reregisterPush());
      }
      if (!log.backedUp.contains(vault.myKeyHex)) {
        unawaited(_attestIfBackedUp(id));
      }
      unawaited(_publishPendingName(id, log.sharedNames));
    } finally {
      if (view == null) {
        unawaited(ref.read(relayMoveProvider.notifier).refresh());
      }
      ref.read(memberChangesProvider.notifier).refreshSoon();
    }
  }

  Future<PayeeBook?> _readPayees(VaultState vault) async {
    try {
      return await rust.payeeBook(
        source: vault.source!,
        lightwalletdUrl: _lightwalletdUrl,
      );
    } catch (e) {
      debugPrint('payee read failed: ${describeError(e)}');
      return null;
    }
  }

  Future<void> _loadProposals(VaultState vault) async {
    final items = await rust.listProposals(
      source: vault.source!,
      lightwalletdUrl: _lightwalletdUrl,
    );
    final payees = await _readPayees(vault);
    if (_isOver(vault)) return;
    if (_fingerprint(items) != _fingerprint(state.items)) {
      ref.read(vaultProvider.notifier).markDirty();
      unawaited(ref.read(vaultProvider.notifier).sync(force: false));
    }
    state = state.copyWith(items: items, loaded: true, payees: payees);
    unawaited(_askASecondServer(vault));
    final id = vault.activeId!;
    recordInView();
    if (vault.canSign) unawaited(_recordHistoryRead(vault));
    await _loadFacts(vault);
    if (_isOver(vault)) return;
    rust.PolicyInfo? policy;
    try {
      policy = await rust.vaultPolicy(
        source: vault.source!,
        lightwalletdUrl: _lightwalletdUrl,
      );
    } catch (e) {
      debugPrint('policy read failed: ${describeError(e)}');
    }
    if (_isOver(vault)) return;
    _policy = policy;
    recordInView();
    unawaited(
      VaultSummaries.write(
        id,
        actionable: actionableCount(
          items,
          height: _height,
          me: vault.myKeyHex,
          policy: policy,
          changes: ref.read(memberChangesProvider).changes,
          phoneOf: vault.isLinked ? vault.myKeyHex : null,
        ),
      ),
    );
  }

  bool _askingASecond = false;

  Future<void> _askASecondServer(VaultState vault) async {
    if (_askingASecond) return;
    _askingASecond = true;
    try {
      final isNews = await askASecondServer(
        vault.source!,
        lightwalletdUrl: _lightwalletdUrl,
      );
      if (isNews && !_isOver(vault)) refreshSoon();
    } finally {
      _askingASecond = false;
    }
  }

  Future<void> _loadFacts(VaultState vault) async {
    final source = vault.source!;
    final url = _lightwalletdUrl;
    Future<T?> read<T>(String what, Future<T?> Function() ask) async {
      try {
        return await ask();
      } catch (e) {
        debugPrint('$what read failed: ${describeError(e)}');
        return null;
      }
    }

    final clock = await read(
      'clock',
      () => rust.chainClock(source: source, lightwalletdUrl: url),
    );
    final contact = await read(
      'contact',
      () => rust.vaultContact(
        source: source,
        nowSecs: BigInt.from(
          ref.read(nowProvider)().millisecondsSinceEpoch ~/ 1000,
        ),
      ),
    );
    final earlier = await read(
      'earlier payments',
      () => rust.paymentsBeforeMemberChanges(
        source: source,
        lightwalletdUrl: url,
      ),
    );
    if (_isOver(vault)) return;
    state = state.copyWith(
      serverClock: clock,
      forgetClock: clock == null || url != _lightwalletdUrl,
      contact: contact,
      earlier: earlier,
    );
  }

  List<String>? _spentRecorded;

  Future<void> _recordHistoryRead(VaultState vault) async {
    try {
      final spent = await rust.spentTxids(
        source: vault.source!,
        lightwalletdUrl: _lightwalletdUrl,
      );
      if (_isOver(vault) || !appInView(ref)) return;
      final isNews = !listEquals(spent, _spentRecorded);
      _spentRecorded = spent;
      await recordHistoryRead(vault.activeId!, spent: spent, isNews: isNews);
    } catch (e) {
      debugPrint('spent money not recorded: ${describeError(e)}');
    }
  }

  rust.PolicyInfo? _policy;

  void recordInView() {
    final vault = _vault;
    final id = vault.activeId;
    if (id == null || !state.loaded) return;
    markSeen(
      ref,
      id,
      VaultFacts(
        proposals: state.items,
        policy: _policy,
        clock: ChainClock.of(vault.balance),
        me: vault.myKeyHex,
        isLinked: vault.isLinked,
      ),
    );
  }

  Future<({String? id, bool isKnown})> _landed(
    PaymentTry started, {
    required String? vaultKey,
  }) async {
    const unknown = (id: null, isKnown: false);
    try {
      await refreshFresh().timeout(_readAgain);
    } on TimeoutException {
      return unknown;
    }
    if (state.error != null || _vault.vaultKey != vaultKey) return unknown;
    String? found(List<rust.ProposalInfo> log) {
      for (final p in log) {
        if (mayStillPay(p) && _isTheOne(started, p)) return p.id;
      }
      return null;
    }

    if (found(state.items) case final id?) return (id: id, isKnown: true);
    final before = await _beforeMemberChanges();
    if (before == null || _vault.vaultKey != vaultKey) return unknown;
    return (id: found(before), isKnown: true);
  }

  Future<List<rust.ProposalInfo>?> _beforeMemberChanges() async {
    try {
      final sent = await rust.sentBeforeMemberChanges(
        source: _vault.source!,
        lightwalletdUrl: _lightwalletdUrl,
      );
      return [for (final past in sent.payments) past.proposal];
    } catch (e) {
      debugPrint('payments before a change not read: ${describeError(e)}');
      return null;
    }
  }

  static const _readAgain = Duration(seconds: 30);

  static Future<void> _noted(Future<void> Function() write) async {
    try {
      await write();
    } catch (e) {
      debugPrint('payment try not noted: ${describeError(e)}');
    }
  }

  Future<Proposed> proposePayment(
    List<rust.PaymentInput> payments, {
    required rust.PaymentQuote quote,
  }) async {
    final (vaultId, vaultKey) = (_vault.activeId!, _vault.vaultKey);
    final asked = PaymentTry(
      since: ref.read(nowProvider)().millisecondsSinceEpoch ~/ 1000,
      payments: [
        for (final to in payments) (to.address, to.amountZat, to.memo),
      ],
    );
    Future<void> settle() =>
        _noted(() => PaymentTries.settle(vaultId, asked.payments));
    final before = await PaymentTries.unsettled(vaultId, asked.payments);
    if (before != null) {
      final landed = await _landed(before, vaultKey: vaultKey);
      if (!landed.isKnown) {
        throw state.error ?? const UserFacingError(kFirstTryUnknown);
      }
      if (landed.id case final id?) {
        await settle();
        return (id: id, isEarlier: true);
      }
    } else {
      await _noted(() => PaymentTries.keep(vaultId, asked));
    }
    if (_vault.vaultKey != vaultKey) {
      if (before == null) await settle();
      throw const UserFacingError(kVaultJustChanged);
    }
    try {
      final id = await _propose(payments, quote);
      await settle();
      return (id: id, isEarlier: false);
    } on ZafeError catch (e) {
      if (e.kind == ZafeErrorKind.quoteChanged || e.blockingPayment != null) {
        if (before == null) await settle();
        rethrow;
      }
      final landed = await _landed(before ?? asked, vaultKey: vaultKey);
      if (landed.id == null) rethrow;
      await settle();
      return (id: landed.id!, isEarlier: false);
    }
  }

  Future<String> _propose(
    List<rust.PaymentInput> payments,
    rust.PaymentQuote quote,
  ) async {
    final id = await ref
        .read(relaunchGuardProvider)
        .hold(
          RelaunchWait.proposing,
          () => rust.proposePaymentAsQuoted(
            source: _vault.source!,
            lightwalletdUrl: _lightwalletdUrl,
            payments: payments,
            quote: quote,
          ),
        );
    ref.read(vaultProvider.notifier).markDirty();
    refreshSoon();
    return id;
  }

  Future<rust.PaymentQuote> quote(List<rust.PaymentInput> payments) =>
      rust.quotePayment(
        source: _vault.source!,
        lightwalletdUrl: _lightwalletdUrl,
        payments: payments,
      );

  Future<rust.ReviewInfo> review(String id) => rust.reviewProposal(
    source: _vault.source!,
    lightwalletdUrl: _lightwalletdUrl,
    proposalId: id,
  );

  Future<rust.ApproveResult> approve(
    String id, {
    bool refresh = true,
    bool payAnyway = false,
  }) async {
    final vault = _vault;
    final result = await ref
        .read(relaunchGuardProvider)
        .hold(
          RelaunchWait.approving,
          () => rust.approveProposal(
            source: vault.source!,
            lightwalletdUrl: _lightwalletdUrl,
            proposalId: id,
            payAnyway: payAnyway,
          ),
        );
    if (state.sends[id] case final send? when !send.running) {
      state = state.copyWith(sends: {...state.sends}..remove(id));
    }
    if (refresh) refreshSoon();
    return result;
  }

  Future<void> reject(String id) async {
    final vault = _vault;
    await ref
        .read(relaunchGuardProvider)
        .hold(
          RelaunchWait.approving,
          () => rust.rejectProposal(
            source: vault.source!,
            lightwalletdUrl: _lightwalletdUrl,
            proposalId: id,
          ),
        );
    await refreshFresh();
  }

  Future<void> _publishPendingName(String id, List<SignerName> shared) async {
    final name = await MyName.pending(id);
    if (name == null || !_namePublishing.add(id)) return;
    try {
      final vault = _vault;
      if (vault.activeId != id) return;
      final mine = shared.where((n) => n.keyHex == vault.myKeyHex);
      if (mine.isEmpty) await setMyName(name);
      await MyName.clearPending(id);
    } catch (e) {
      debugPrint('publishing the setup name failed: ${describeError(e)}');
    } finally {
      _namePublishing.remove(id);
    }
  }

  static final _namePublishing = <String>{};

  static final _attested = <String>{};

  Future<void> _attestIfBackedUp(String id) async {
    if (!(await VaultSummaries.read(id)).backedUp) return;
    final vault = _vault;
    final key = vault.vaultKey ?? id;
    if (vault.activeId != id || !_attested.add(key)) return;
    try {
      await rust_log.attestBackup(
        seeds: vault.identity!,
        material: vault.material!,
      );
      refreshSoon();
    } catch (e) {
      _attested.remove(key);
      debugPrint('backup attestation failed: ${describeError(e)}');
    }
  }

  Future<int> restoreRelay() async {
    final vault = _vault;
    final restored = await rust_relay_log.restoreRelay(
      seeds: vault.identity!,
      material: vault.material!,
    );
    unawaited(reregisterPush());
    await refreshFresh();
    return restored;
  }

  Future<void> reloadHistory() async {
    await rust_relay_log.reloadHistory(source: _vault.source!);
    await refreshFresh();
  }

  Future<int> followRelay() async {
    final vault = _vault;
    final dropped = await rust_relay_log.followRelay(
      seeds: vault.identity!,
      material: vault.material!,
    );
    await refreshFresh();
    return dropped;
  }

  Future<void> setMyName(String name) async {
    final vault = _vault;
    await rust_log.setMyName(
      seeds: vault.identity!,
      material: vault.material!,
      name: name,
    );
    await refreshFresh();
  }

  Future<rust.CancelResult> cancelPayment(String id) async {
    final result = await ref
        .read(relaunchGuardProvider)
        .hold(
          RelaunchWait.cancelling,
          () => rust.cancelProposal(
            source: _vault.source!,
            lightwalletdUrl: _lightwalletdUrl,
            proposalId: id,
          ),
        );
    ref.read(vaultProvider.notifier).markDirty();
    await refreshFresh();
    return result;
  }

  Future<void> checkHeightWith(String secondUrl) async {
    await rust.confirmHeight(
      source: _vault.source!,
      lightwalletdUrl: _lightwalletdUrl,
      secondUrl: secondUrl,
    );
    await refreshFresh();
  }

  Future<void> startSend(String id) async {
    if (state.sends[id]?.running ?? false) return;
    _setSend(id, const SendState());
    try {
      final txid = await ref
          .read(relaunchGuardProvider)
          .hold(
            RelaunchWait.sending,
            () => rust.sendProposal(
              source: _vault.source!,
              lightwalletdUrl: _lightwalletdUrl,
              proposalId: id,
            ),
          );
      _setSend(id, SendState(txid: txid));
    } catch (e) {
      debugPrint('send failed: ${describeError(e)}');
      _setSend(id, SendState.failed(e));
    }
    refreshSoon();
    unawaited(ref.read(vaultProvider.notifier).sync());
  }

  void _setSend(String id, SendState send) {
    state = state.copyWith(sends: {...state.sends, id: send});
  }
}

final proposalsProvider = NotifierProvider<ProposalsNotifier, ProposalsState>(
  ProposalsNotifier.new,
);

final proposalReviewProvider = FutureProvider.autoDispose
    .family<rust.ReviewInfo, String>((ref, id) {
      ref.watch(vaultProvider.select((v) => v.vaultKey));
      return ref.read(proposalsProvider.notifier).review(id);
    });
