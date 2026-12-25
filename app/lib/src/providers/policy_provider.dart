import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api/vault.dart' show SpendingPolicy;
import '../rust/api/vault_ops.dart' as rust;
import '../services/relaunch_guard.dart';
import 'endpoints_provider.dart';
import 'last_seen_provider.dart';
import 'proposals_provider.dart';
import 'vault_provider.dart';

final policyProvider = Provider.autoDispose<AsyncValue<rust.PolicyInfo?>>(
  (ref) =>
      ref.watch(_policyOf(ref.watch(vaultProvider.select((v) => v.vaultKey)))),
);

final _policyOf = FutureProvider.autoDispose.family<rust.PolicyInfo?, String?>((
  ref,
  key,
) async {
  ref.watch(vaultProvider.select((v) => v.balance?.height));
  ref.watch(proposalsProvider.select((p) => p.refreshedAt));
  final vault = ref.read(vaultProvider);
  final source = vault.source;
  if (source == null) return null;
  final copy = ref.watch(lastSeenProvider);
  try {
    return await rust.vaultPolicy(
      source: source,
      lightwalletdUrl: ref.read(endpointsProvider).lightwalletdUrl,
    );
  } catch (_) {
    if (copy == null || copy.vaultKey != key) rethrow;
    return copy.seen.policy;
  }
});

final proposeAgainProvider = FutureProvider.autoDispose
    .family<rust.PaymentQuote?, String>((ref, id) async {
      ref.watch(proposalsProvider.select((p) => p.stages));
      ref.watch(vaultProvider.select((v) => v.balance?.height));
      final p = ref.read(proposalsProvider).byId(id);
      if (p == null || p.payments.isEmpty) return null;
      return ref.read(proposalsProvider.notifier).quote([
        for (final x in p.payments)
          rust.PaymentInput(
            address: x.address,
            amountZat: x.amountZat,
            memo: x.memo,
          ),
      ]);
    });

class PolicyActions {
  PolicyActions(this._ref);
  final Ref _ref;

  rust.VaultSource get _source => _ref.read(vaultProvider).source!;
  String get _url => _ref.read(endpointsProvider).lightwalletdUrl;

  void _changed() {
    _ref.invalidate(_policyOf);
    _ref.read(proposalsProvider.notifier).refreshSoon();
  }

  Future<rust.PolicyChangeQuote> quote(SpendingPolicy? policy) =>
      rust.quotePolicyChange(
        source: _source,
        lightwalletdUrl: _url,
        policy: policy,
      );

  Future<String> propose(SpendingPolicy? policy) async {
    final id = await _ref
        .read(relaunchGuardProvider)
        .hold(
          RelaunchWait.limit,
          () => rust.proposePolicyChange(
            source: _source,
            lightwalletdUrl: _url,
            policy: policy,
          ),
        );
    _changed();
    return id;
  }

  Future<bool> decline(String changeId) async {
    final answer = await rust.declinePolicyChange(
      source: _source,
      lightwalletdUrl: _url,
      changeId: changeId,
    );
    _changed();
    return answer == rust.ChangeDeclineResult.declined;
  }

  Future<void> approve(String changeId) async {
    await _ref
        .read(relaunchGuardProvider)
        .hold(
          RelaunchWait.limit,
          () => rust.approvePolicyChange(
            source: _source,
            lightwalletdUrl: _url,
            changeId: changeId,
          ),
        );
    _changed();
  }
}

final policyActionsProvider = Provider<PolicyActions>(PolicyActions.new);
