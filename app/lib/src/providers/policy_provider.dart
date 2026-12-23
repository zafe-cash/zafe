import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api/vault_ops.dart' as rust;
import 'endpoints_provider.dart';
import 'proposals_provider.dart';
import 'vault_provider.dart';

final policyProvider = FutureProvider.autoDispose<rust.PolicyInfo?>((
  ref,
) async {
  ref.watch(vaultProvider.select((v) => (v.activeId, v.balance?.height)));
  ref.watch(proposalsProvider.select((p) => p.refreshedAt));
  final vault = ref.read(vaultProvider);
  final source = vault.source;
  if (source == null || vault.isLinked) return null;
  return rust.vaultPolicy(
    source: source,
    lightwalletdUrl: ref.read(endpointsProvider).lightwalletdUrl,
  );
});

final proposalReplacesProvider = FutureProvider.autoDispose
    .family<bool?, String>((ref, id) async {
      final p = ref.read(proposalsProvider).byId(id);
      if (p == null || p.payments.isEmpty) return null;
      final quote = await ref.read(proposalsProvider.notifier).quote([
        for (final x in p.payments)
          rust.PaymentInput(
            address: x.address,
            amountZat: x.amountZat,
            memo: x.memo,
          ),
      ]);
      return quote.replaces.contains(id);
    });
