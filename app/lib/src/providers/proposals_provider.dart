import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors/zafe_error_copy.dart';
import '../core/storage/my_name.dart';
import '../core/storage/vault_summaries.dart';
import '../core/formatting/chain_day.dart';
import '../notifications/actionable.dart' show actionableCount;
import '../notifications/notices.dart' show VaultFacts;
import '../notifications/seen.dart';
import 'member_changes_provider.dart';
import '../notifications/vault_watch.dart' show reregisterPush;
import '../rust/api/error.dart';
import '../rust/api/linked.dart' as linked_api;
import '../rust/api/names.dart' show SignerName;
import '../rust/api/relay_log.dart' as rust_relay_log;
import '../rust/api/vault_log.dart' as rust_log;
import '../rust/api/vault_ops.dart' as rust;
import 'endpoints_provider.dart';
import 'last_seen_provider.dart';
import 'relay_move_provider.dart';
import 'vault_provider.dart';
import 'vault_reads.dart';

class SendState {
  const SendState({this.txid, this.error});

  final String? txid;

  final String? error;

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
    this.atOldAddress = const {},
  });

  final List<rust.ProposalInfo> items;
  final bool loaded;

  final Object? error;

  final DateTime? refreshedAt;

  final Map<String, SendState> sends;

  final int newerVersionEntries;

  final Map<String, String> sharedNames;

  final Set<String> backedUp;

  final List<rust_log.RelayMoveRecord> relayMoves;

  final Set<String> atOldAddress;

  bool isOld(String id) => atOldAddress.contains(id);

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
    Set<String>? atOldAddress,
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
    atOldAddress: atOldAddress ?? this.atOldAddress,
  );
}

String? oldCancelTo(
  List<rust.PaymentInput> payments,
  ProposalsState proposals,
) {
  final payees = {for (final p in payments) p.address};
  for (final p in proposals.items) {
    if (proposals.isOld(p.id) &&
        p.stage == rust.ProposalStage.cancelling &&
        p.payments.any((x) => payees.contains(x.address))) {
      return p.id;
    }
  }
  return null;
}

rust.PaymentQuote waitingForOldCancel(
  rust.PaymentQuote quote,
  List<rust.PaymentInput> payments,
  ProposalsState proposals,
) {
  if (quote.cancelFirst != null) return quote;
  final first = oldCancelTo(payments, proposals);
  if (first == null) return quote;
  return rust.PaymentQuote(
    feeZat: quote.feeZat,
    sendsAtHeight: quote.sendsAtHeight,
    approveByHeight: quote.approveByHeight,
    countedZat: quote.countedZat,
    competesWith: quote.competesWith,
    replaces: quote.replaces,
    cancelFirst: first,
  );
}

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
    ref.listen(lastSeenProvider, (_, last) {
      if (last?.vaultKey == key && !state.loaded) {
        state = _copyOf(last, state.sends);
      }
    });
    final last = ref.read(lastSeenProvider);
    return _copyOf(last?.vaultKey == key ? last : null, sends ?? const {});
  }

  static ProposalsState _copyOf(
    LastSeenVault? last,
    Map<String, SendState> sends,
  ) => ProposalsState(
    items: last?.seen.proposals ?? const [],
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
      if (!_isOver(asked)) state = state.copyWith(error: e);
    } finally {
      _refreshing = false;
      if (_isOver(asked)) _again = true;
      if (_again) {
        _again = false;
        unawaited(refresh());
      }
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
      if (log.updatedMaterial case final updated?
          when listEquals(_vault.material, vault.material)) {
        await ref.read(vaultProvider.notifier).replaceMaterial(id, updated);
        unawaited(reregisterPush());
      }
      if (!log.backedUp.contains(vault.myKeyHex)) {
        unawaited(_attestIfBackedUp(id));
      }
      unawaited(_publishPendingName(id, log.sharedNames));
    } finally {
      if (view == null) {
        unawaited(ref.read(relayMoveProvider.notifier).refresh());
        ref.read(memberChangesProvider.notifier).refreshSoon();
      }
    }
  }

  Future<void> _loadProposals(VaultState vault) async {
    final items = await rust.listProposals(
      source: vault.source!,
      lightwalletdUrl: _lightwalletdUrl,
    );
    var old = state.atOldAddress;
    try {
      if (!vault.isLinked) {
        old = await readOldAddressPayments(
          vault.source!,
          _lightwalletdUrl,
          items,
        );
      }
    } catch (e) {
      debugPrint('old address payments failed: ${describeError(e)}');
    }
    if (_isOver(vault)) return;
    if (_fingerprint(items) != _fingerprint(state.items)) {
      ref.read(vaultProvider.notifier).markDirty();
      unawaited(ref.read(vaultProvider.notifier).sync(force: false));
    }
    state = state.copyWith(items: items, loaded: true, atOldAddress: old);
    if (vault.isLinked) return;
    final id = vault.activeId!;
    recordInView();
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
          atOldAddress: state.atOldAddress,
          height: _height,
          policy: policy,
          changes: ref.read(memberChangesProvider).changes,
        ),
      ),
    );
  }

  rust.PolicyInfo? _policy;

  void recordInView() {
    final vault = _vault;
    final id = vault.activeId;
    if (id == null || vault.isLinked || !state.loaded) return;
    markSeen(
      ref,
      id,
      VaultFacts(
        proposals: state.items,
        atOldAddress: state.atOldAddress,
        policy: _policy,
        clock: ChainClock.of(vault.balance),
        me: vault.myKeyHex,
      ),
    );
  }

  Future<String> proposePayment(List<rust.PaymentInput> payments) async {
    final vault = _vault;
    if (oldCancelTo(payments, state) case final first?) {
      throw ZafeError(
        kind: ZafeErrorKind.paymentRefused,
        message: 'payment $first is being cancelled',
        endpoint: ZafeEndpoint.none,
      );
    }
    final id = await rust.proposePayment(
      source: vault.source!,
      lightwalletdUrl: _lightwalletdUrl,
      payments: payments,
    );
    ref.read(vaultProvider.notifier).markDirty();
    refreshSoon();
    return id;
  }

  Future<rust.PaymentQuote> quote(List<rust.PaymentInput> payments) async =>
      waitingForOldCancel(
        await rust.quotePayment(
          source: _vault.source!,
          lightwalletdUrl: _lightwalletdUrl,
          payments: payments,
        ),
        payments,
        state,
      );

  Future<rust.ReviewInfo> review(String id) => rust.reviewProposal(
    source: _vault.source!,
    lightwalletdUrl: _lightwalletdUrl,
    proposalId: id,
  );

  Future<rust.ApproveResult> approve(String id, {bool refresh = true}) async {
    final vault = _vault;
    final result = await rust.approveProposal(
      source: vault.source!,
      lightwalletdUrl: _lightwalletdUrl,
      proposalId: id,
    );
    if (state.sends[id] case final send? when !send.running) {
      state = state.copyWith(sends: {...state.sends}..remove(id));
    }
    if (refresh) refreshSoon();
    return result;
  }

  Future<void> reject(String id) async {
    final vault = _vault;
    await rust.rejectProposal(
      source: vault.source!,
      lightwalletdUrl: _lightwalletdUrl,
      proposalId: id,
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
    if (vault.activeId != id || !_attested.add(vault.vaultKey ?? id)) return;
    try {
      await rust_log.attestBackup(
        seeds: vault.identity!,
        material: vault.material!,
      );
      refreshSoon();
    } catch (e) {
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

  Future<String?> cancel(String id) async =>
      (await cancelPayment(id)).replacedBy;

  Future<rust.CancelResult> cancelPayment(String id) async {
    final result = await rust.cancelProposal(
      source: _vault.source!,
      lightwalletdUrl: _lightwalletdUrl,
      proposalId: id,
    );
    ref.read(vaultProvider.notifier).markDirty();
    await refreshFresh();
    return result;
  }

  Future<void> startSend(String id) async {
    if (state.sends[id]?.running ?? false) return;
    _setSend(id, const SendState());
    try {
      final txid = await rust.sendProposal(
        source: _vault.source!,
        lightwalletdUrl: _lightwalletdUrl,
        proposalId: id,
      );
      _setSend(id, SendState(txid: txid));
    } catch (e) {
      debugPrint('send failed: ${describeError(e)}');
      _setSend(
        id,
        SendState(
          error: zafeErrorMessage(e, fallback: 'Send failed. Try again.'),
        ),
      );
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
