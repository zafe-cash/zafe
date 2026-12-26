import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors/zafe_error_copy.dart';
import '../rust/api/vault_ops.dart' as rust;
import 'endpoints_provider.dart';
import 'proposals_provider.dart';
import 'vault_provider.dart';

class UnprovenSpendsNotifier extends Notifier<List<rust.UnprovenSpendInfo>> {
  bool _loading = false;
  bool _again = false;

  @override
  List<rust.UnprovenSpendInfo> build() {
    ref.watch(vaultProvider.select((v) => v.vaultKey));
    ref.watch(endpointsProvider.select((e) => e.lightwalletdUrl));
    ref.listen(
      proposalsProvider.select((p) => p.refreshedAt),
      (_, _) => refresh(),
    );
    ref.listen(
      vaultProvider.select((v) => v.balance),
      (_, _) => refresh(),
      fireImmediately: true,
    );
    return const [];
  }

  Future<void> refresh() async {
    final vault = ref.read(vaultProvider);
    final source = vault.source;
    if (source == null) return;
    final url = ref.read(endpointsProvider).lightwalletdUrl;
    bool isOver() =>
        ref.read(vaultProvider).vaultKey != vault.vaultKey ||
        ref.read(endpointsProvider).lightwalletdUrl != url;
    if (_loading) {
      _again = true;
      return;
    }
    _loading = true;
    try {
      final spends = await rust.unprovenSpends(
        source: source,
        lightwalletdUrl: url,
      );
      if (!isOver()) state = spends;
    } catch (e) {
      debugPrint('unproven spends check failed: ${describeError(e)}');
    } finally {
      _loading = false;
    }
    if (_again || isOver()) {
      _again = false;
      await refresh();
    }
  }
}

final unprovenSpendsProvider =
    NotifierProvider<UnprovenSpendsNotifier, List<rust.UnprovenSpendInfo>>(
      UnprovenSpendsNotifier.new,
    );
