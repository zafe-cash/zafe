import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors/zafe_error_copy.dart';
import '../notifications/vault_watch.dart' show recordSeen;
import '../rust/api/vault_ops.dart' as rust;
import 'vault_provider.dart';

class UnapprovedSpendsNotifier
    extends Notifier<List<rust.UnapprovedSpendInfo>> {
  bool _loading = false;
  bool _again = false;

  @override
  List<rust.UnapprovedSpendInfo> build() {
    ref.watch(vaultProvider.select((v) => v.activeId));
    ref.listen(
      vaultProvider.select((v) => v.balance),
      (_, _) => refresh(),
      fireImmediately: true,
    );
    return const [];
  }

  Future<void> refresh() async {
    final vault = ref.read(vaultProvider);
    final material = vault.material;
    final vaultId = vault.activeId;
    if (material == null || vaultId == null) return;
    if (_loading) {
      _again = true;
      return;
    }
    _loading = true;
    try {
      final items = await rust.unapprovedSpends(
        source: rust.VaultSource(
          kind: rust.VaultSourceKind.member,
          bytes: material,
        ),
      );
      if (ref.read(vaultProvider).activeId == vaultId) {
        state = items;
        if (WidgetsBinding.instance.lifecycleState ==
            AppLifecycleState.resumed) {
          await recordSeen(vaultId, null, unapprovedSpends: items);
        }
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
