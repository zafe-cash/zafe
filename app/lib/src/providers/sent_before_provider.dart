import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors/zafe_error_copy.dart';
import '../rust/api/vault_ops.dart' as rust;
import 'endpoints_provider.dart';
import 'last_seen_provider.dart';
import 'proposals_provider.dart';
import 'vault_provider.dart';

class SentBeforeState {
  const SentBeforeState({
    this.payments = const [],
    this.unlogged = const [],
    this.loaded = false,
  });

  final List<rust.PastPayment> payments;
  final List<rust.UnloggedSpend> unlogged;
  final bool loaded;

  rust.PastPayment? byId(String id) {
    for (final p in payments) {
      if (p.proposal.id == id) return p;
    }
    return null;
  }

  rust.UnloggedSpend? byTxid(String txid) {
    for (final s in unlogged) {
      if (s.txid == txid) return s;
    }
    return null;
  }

  static SentBeforeState of(rust.SentBefore sent, {bool loaded = true}) =>
      SentBeforeState(
        payments: sent.payments,
        unlogged: sent.unlogged,
        loaded: loaded,
      );
}

class SentBeforeNotifier extends Notifier<SentBeforeState> {
  bool _loading = false;
  bool _again = false;

  @override
  SentBeforeState build() {
    final key = ref.watch(vaultProvider.select((v) => v.vaultKey));
    ref.listen(lastSeenProvider, (_, last) {
      if (last?.vaultKey == key && !state.loaded) state = _copyOf(last);
    });
    ref.listen(proposalsProvider.select((p) => p.stages), (_, _) => refresh());
    ref.listen(
      vaultProvider.select((v) => v.balance),
      (_, _) => refresh(),
      fireImmediately: true,
    );
    final last = ref.read(lastSeenProvider);
    return last?.vaultKey == key ? _copyOf(last) : const SentBeforeState();
  }

  static SentBeforeState _copyOf(LastSeenVault? last) => last == null
      ? const SentBeforeState()
      : SentBeforeState.of(last.seen.sentBefore, loaded: false);

  Future<void> refresh() async {
    final vault = ref.read(vaultProvider);
    final source = vault.source;
    if (source == null) return;
    bool isOver() => ref.read(vaultProvider).vaultKey != vault.vaultKey;
    if (_loading) {
      _again = true;
      return;
    }
    _loading = true;
    try {
      final sent = await rust.sentBeforeMemberChanges(
        source: source,
        lightwalletdUrl: ref.read(endpointsProvider).lightwalletdUrl,
      );
      if (!isOver()) state = SentBeforeState.of(sent);
    } catch (e) {
      debugPrint('sent before failed: ${describeError(e)}');
    } finally {
      _loading = false;
    }
    if (_again || isOver()) {
      _again = false;
      await refresh();
    }
  }
}

final sentBeforeProvider =
    NotifierProvider<SentBeforeNotifier, SentBeforeState>(
      SentBeforeNotifier.new,
    );
