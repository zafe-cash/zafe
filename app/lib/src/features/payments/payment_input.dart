import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/lightwalletd_presets.dart';
import '../../core/errors/sync_failure.dart';
import '../../providers/chain_clock_provider.dart';
import '../../providers/endpoints_provider.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/privacy_mode_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/unapproved_spends_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/vault_ops.dart' as rust;
import 'payment_page.dart' show policyNowProvider;
import '../proposals/proposal_status.dart' show proposalClosed;
import 'payee_words.dart';
import 'cancel_words.dart';
import 'payment_page_model.dart';

PaymentPageInput paymentInputOf(
  WidgetRef ref,
  rust.ProposalInfo p, {
  rust.PaymentQuote? quote,
  CancelFailure? cancelFailed,
  bool checksPayees = false,
}) {
  final vault = ref.watch(vaultProvider);
  final proposals = ref.watch(proposalsProvider);
  return PaymentPageInput(
    proposal: p,
    me: vault.myKeyHex,
    members: vault.summary!.members,
    names: ref.watch(signerNamesProvider),
    clock: ref.watch(chainClockProvider),
    all: proposals.items,
    hideAmounts: ref.watch(privacyModeProvider),
    cancelFailed: cancelFailed,
    replacesOld: quote?.replaces.contains(p.id),
    cancelFirst: quote?.cancelFirst,
    maySendTwiceUntil: quote?.maySendTwiceUntil,
    asksASecond:
        secondServerFor(
          ref.watch(endpointsProvider.select((e) => e.lightwalletdUrl)),
        ) !=
        null,
    earlier: proposals.earlierPayments,
    payees: checksPayees && !proposalClosed(p)
        ? payeeChecks(proposals.payees, [for (final x in p.payments) x.address])
        : const [],
    hasLimit:
        p.mayGoOutUntilHeight != null && ref.watch(policyNowProvider) != null,
    hasReadHistory: proposals.hasReadHistory,
    unapproved: ref
        .watch(unapprovedSpendsProvider)
        .where((s) => s.txid == p.spender?.id)
        .firstOrNull,
    isServerDown:
        proposals.error != null &&
        classifySyncFailure(
              proposals.error!,
              fallback: SyncEndpoint.relay,
            ).kind ==
            SyncFailureKind.relayUnreachable,
  );
}
