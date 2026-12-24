import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors/zafe_error_copy.dart';
import '../notifications/notices.dart' show VaultFacts;
import '../notifications/seen.dart';
import '../rust/api/vault_ops.dart' as rust;
import 'endpoints_provider.dart';
import 'vault_provider.dart';

class UnapprovedSpendsNotifier
    extends Notifier<List<rust.UnapprovedSpendInfo>> {
  bool _loading = false;
  bool _again = false;
  bool _loaded = false;

  @override
  List<rust.UnapprovedSpendInfo> build() {
    ref.watch(vaultProvider.select((v) => v.activeId));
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

  Future<void> refresh() async {
    final vault = ref.read(vaultProvider);
    final source = vault.canSign ? vault.source : null;
    final vaultId = vault.activeId;
    if (source == null || vaultId == null) return;
    if (_loading) {
      _again = true;
      return;
    }
    _loading = true;
    try {
      final items = await rust.unapprovedSpends(
        source: source,
        lightwalletdUrl: ref.read(endpointsProvider).lightwalletdUrl,
      );
      if (ref.read(vaultProvider).activeId == vaultId) {
        state = items;
        _loaded = true;
        recordInView();
      }
    } catch (e) {
      debugPrint('unapproved spends check failed: ${describeError(e)}');
    } finally {
      _loading = false;
    }
    if (_again) {
      _again = false;
      await refresh();
    }
  }
}

final unapprovedSpendsProvider =
    NotifierProvider<UnapprovedSpendsNotifier, List<rust.UnapprovedSpendInfo>>(
      UnapprovedSpendsNotifier.new,
    );
