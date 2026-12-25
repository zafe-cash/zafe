import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors/zafe_error_copy.dart';
import '../notifications/notices.dart' show VaultFacts;
import '../notifications/seen.dart';
import '../notifications/vault_watch.dart' show recordHistoryRead;
import '../rust/api/vault_ops.dart' as rust;
import 'endpoints_provider.dart';
import 'vault_provider.dart';

class UnapprovedSpendsNotifier
    extends Notifier<List<rust.UnapprovedSpendDetail>> {
  bool _loading = false;
  bool _again = false;
  bool _loaded = false;

  @override
  List<rust.UnapprovedSpendDetail> build() {
    ref.watch(vaultProvider.select((v) => v.vaultKey));
    _loaded = false;
    ref.listen(
      vaultProvider.select((v) => v.balance),
      (_, _) => refresh(),
      fireImmediately: true,
    );
    return const [];
  }

  void recordInView() {
    final id = ref.read(vaultProvider).activeId;
    if (id == null || !_loaded) return;
    markSeen(ref, id, VaultFacts(unapproved: state));
  }

  Future<void> _recordRead(String vaultId, rust.VaultSource source) async {
    try {
      final spent = await rust.spentTxids(
        source: source,
        lightwalletdUrl: ref.read(endpointsProvider).lightwalletdUrl,
      );
      await recordHistoryRead(vaultId, spent: spent);
    } catch (e) {
      debugPrint('spent money not recorded: ${describeError(e)}');
    }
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
      final items = await rust.unapprovedSpendDetails(
        source: source,
        lightwalletdUrl: ref.read(endpointsProvider).lightwalletdUrl,
      );
      if (!isOver()) {
        state = items;
        _loaded = true;
        recordInView();
        if (vault.activeId case final id? when vault.canSign) {
          unawaited(_recordRead(id, source));
        }
      }
    } catch (e) {
      debugPrint('unapproved spends check failed: ${describeError(e)}');
    } finally {
      _loading = false;
    }
    if (_again || isOver()) {
      _again = false;
      await refresh();
    }
  }
}

final unapprovedSpendsProvider =
    NotifierProvider<
      UnapprovedSpendsNotifier,
      List<rust.UnapprovedSpendDetail>
    >(UnapprovedSpendsNotifier.new);
