import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatting/chain_day.dart';
import '../../core/formatting/member_label.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/layout/detail_pane.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/privacy/amount_display.dart';
import '../../core/security/desktop_secrets.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../providers/chain_clock_provider.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/privacy_mode_provider.dart';
import '../../providers/proposals_provider.dart';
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
  rust.UnapprovedSpendDetail spend, {
  required ChainClock? clock,
}) {
  if (spend.blockTimeSecs > 0) {
    return momentOfSeconds(BigInt.from(spend.blockTimeSecs));
  }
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

String unapprovedSummary({required String amount, required String when}) =>
    amount.isEmpty
    ? when.isEmpty
          ? ''
          : 'It left $when.'
    : when.isEmpty
    ? '$amount left.'
    : '$amount left $when.';

String _when(WidgetRef ref, rust.UnapprovedSpendDetail spend) =>
    unapprovedWhen(spend, clock: ref.watch(chainClockProvider));

String _zec(BigInt zat, {required bool hide}) =>
    amountWithTicker(ZecAmount.fromZatoshi(zat).receipt.amountText, hide: hide);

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
    final hide = ref.watch(privacyModeProvider);
    final summary = unapprovedSummary(
      amount: hide || latest.leftZat == BigInt.zero
          ? ''
          : _zec(latest.leftZat, hide: hide),
      when: _when(ref, latest),
    );
    final lost = spends.length > 1
        ? null
        : paymentLostTo(latest.txid, ref.watch(proposalsProvider).items);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: AlertCard(
        kUnapprovedTitle,
        urgent: true,
        body: [if (summary.isNotEmpty) summary, _askOthers(ref)].join(' '),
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
    final hide = ref.watch(privacyModeProvider);
    return ZafeScreen(
      title: 'Money left',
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
                if (spend.leftZat > BigInt.zero) ...[
                  DetailRow(
                    label: 'Amount',
                    value: '${_zec(spend.leftZat, hide: hide)}, fee included',
                  ),
                  const DetailDivider(),
                ],
                for (final payee in spend.payees) ...[
                  SpendPayeeRow(payee: payee, hide: hide),
                  const DetailDivider(),
                ],
                if (spend.hasHiddenPayees) ...[
                  DetailRow(
                    label: spend.payees.isEmpty ? 'Went to' : 'Also went to',
                    value: 'A private address',
                  ),
                  const DetailDivider(),
                ],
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

class SpendPayeeRow extends StatelessWidget {
  const SpendPayeeRow({super.key, required this.payee, required this.hide});
  final rust.SpendPayee payee;
  final bool hide;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final address = payee.address;
    final label = AppTypography.labelLarge.copyWith(
      color: colors.text.secondary,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Went to', style: label),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            address == null
                ? 'An address $thisDevice can\'t read'
                : groupedAddress(address),
            style: address == null
                ? label.copyWith(color: colors.text.accent)
                : AppTypography.codeSmall.copyWith(color: colors.text.accent),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            _zec(payee.amountZat, hide: hide),
            style: label.copyWith(color: colors.text.accent),
          ),
        ],
      ),
    );
  }
}
