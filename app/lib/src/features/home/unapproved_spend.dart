import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatting/chain_day.dart';
import '../../core/formatting/member_label.dart';
import '../../core/layout/detail_pane.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../providers/chain_clock_provider.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/tx_chain_facts_provider.dart';
import '../../providers/unapproved_spends_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/vault_ops.dart' as rust;
import '../payments/payment_page_model.dart' show joinAnd;
import '../payments/payment_widgets.dart';

const kUnapprovedTitle = 'Money left without approval';

String askOthersNow(List<String> others) => others.isEmpty
    ? 'No signer approved this in Zafe.'
    : others.length > 3
    ? 'Ask the other signers now.'
    : 'Ask ${joinAnd(others)} now.';

String unapprovedWhen(
  rust.UnapprovedSpendInfo spend, {
  required int blockTimeSecs,
  required ChainClock? clock,
}) {
  if (blockTimeSecs > 0) return momentOfSeconds(BigInt.from(blockTimeSecs));
  if (clock == null || spend.minedHeight <= 0) return '';
  return 'about ${momentOf(clock.at(spend.minedHeight))}';
}

rust.ProposalInfo? paymentLostTo(
  String txid,
  List<rust.ProposalInfo> proposals,
) {
  for (final p in proposals) {
    if (p.txid == txid || p.spender?.id == txid) return p;
  }
  return null;
}

String _when(WidgetRef ref, rust.UnapprovedSpendInfo spend) => unapprovedWhen(
  spend,
  blockTimeSecs:
      ref.watch(txChainFactsProvider(spend.txid)).value?.blockTimeSecs ?? 0,
  clock: ref.watch(chainClockProvider),
);

String _askOthers(WidgetRef ref) {
  final vault = ref.watch(vaultProvider);
  final names = ref.watch(signerNamesProvider);
  final me = vault.myKeyHex;
  return askOthersNow([
    for (final m in vault.summary?.members ?? const <String>[])
      if (m != me) memberLabel(m, me: me, names: names),
  ]);
}

class UnapprovedAlert extends ConsumerWidget {
  const UnapprovedAlert({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spends = ref.watch(unapprovedSpendsProvider);
    if (spends.isEmpty) return const SizedBox.shrink();
    final latest = spends.reduce(
      (a, b) => b.minedHeight > a.minedHeight ? b : a,
    );
    final when = _when(ref, latest);
    final lost = spends.length > 1
        ? null
        : paymentLostTo(latest.txid, ref.watch(proposalsProvider).items);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: AlertCard(
        kUnapprovedTitle,
        urgent: true,
        body: [
          if (when.isNotEmpty) '${when[0].toUpperCase()}${when.substring(1)}.',
          _askOthers(ref),
        ].join(' '),
        onTap: () => lost == null
            ? context.push('/unapproved')
            : openProposal(context, lost.id),
      ),
    );
  }
}

class UnapprovedScreen extends ConsumerWidget {
  const UnapprovedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spends = [...ref.watch(unapprovedSpendsProvider)]
      ..sort((a, b) => b.minedHeight.compareTo(a.minedHeight));
    return ZafeScreen(
      title: 'Left without approval',
      children: [
        AlertCard(
          kUnapprovedTitle,
          urgent: true,
          body: 'It didn\'t go through a payment in Zafe. ${_askOthers(ref)}',
        ),
        for (final spend in spends) ...[
          const SizedBox(height: AppSpacing.md),
          MobileSurfaceCard(
            cornerRadius: AppRadii.large,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.md,
            ),
            child: Column(
              children: [
                if (_when(ref, spend) case final left when left.isNotEmpty) ...[
                  DetailRow(label: 'Left', value: left),
                  const DetailDivider(),
                ],
                if (spend.minedHeight > 0) ...[
                  DetailRow(label: 'Block', value: '${spend.minedHeight}'),
                  const DetailDivider(),
                ],
                TxIdRow(txid: spend.txid),
              ],
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }
}
