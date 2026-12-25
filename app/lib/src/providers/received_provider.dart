import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors/zafe_error_copy.dart';
import '../core/feedback/payment_feedback.dart';
import '../notifications/notices.dart' show VaultFacts;
import '../notifications/seen.dart';
import '../rust/api/vault_ops.dart' as rust;
import 'endpoints_provider.dart';
import 'last_seen_provider.dart';
import 'payment_sounds_provider.dart';
import 'vault_provider.dart';

class ReceivedState {
  const ReceivedState({
    this.items = const [],
    this.loaded = false,
    this.fromCopy = false,
  });

  final List<rust.ReceivedInfo> items;
  final bool loaded;
  final bool fromCopy;

  rust.ReceivedInfo? byTxid(String txid) {
    for (final r in items) {
      if (r.txid == txid) return r;
    }
    return null;
  }
}

class ReceivedNotifier extends Notifier<ReceivedState> {
  bool _loading = false;
  bool _again = false;

  @override
  ReceivedState build() {
    final key = ref.watch(vaultProvider.select((v) => v.vaultKey));
    ref.listen(lastSeenProvider, (_, last) {
      if (last?.vaultKey == key && !state.loaded) state = _copyOf(last);
    });
    ref.listen(
      vaultProvider.select((v) => v.balance),
      (_, _) => refresh(),
      fireImmediately: true,
    );
    final last = ref.read(lastSeenProvider);
    return last?.vaultKey == key ? _copyOf(last) : const ReceivedState();
  }

  static ReceivedState _copyOf(LastSeenVault? last) => last == null
      ? const ReceivedState()
      : ReceivedState(items: last.seen.received, loaded: true, fromCopy: true);

  void recordInView() {
    final id = ref.read(vaultProvider).activeId;
    if (id == null || !state.loaded || state.fromCopy) return;
    markSeen(ref, id, VaultFacts(received: state.items));
  }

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
      final items = await rust.receivedPayments(
        source: source,
        lightwalletdUrl: ref.read(endpointsProvider).lightwalletdUrl,
      );
      if (!isOver()) {
        final previous = state.loaded && !state.fromCopy
            ? state.items.map((r) => r.txid)
            : null;
        state = ReceivedState(items: items, loaded: true);
        if (WidgetsBinding.instance.lifecycleState ==
            AppLifecycleState.resumed) {
          final fresh = items
              .where((r) => r.minedHeight == 0 || r.confirmations <= 2)
              .map((r) => r.txid);
          if (newArrivals(previous, fresh).isNotEmpty) {
            unawaited(
              PaymentFeedback.play(
                PaymentMoment.received,
                sound: ref.read(paymentSoundsProvider),
              ),
            );
          }
        }
        recordInView();
      }
    } catch (e) {
      debugPrint('received payments failed: ${describeError(e)}');
    } finally {
      _loading = false;
    }
    if (_again || isOver()) {
      _again = false;
      await refresh();
    }
  }
}

final receivedProvider = NotifierProvider<ReceivedNotifier, ReceivedState>(
  ReceivedNotifier.new,
);
