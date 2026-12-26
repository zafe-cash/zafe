import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/network_config.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/layout/detail_pane.dart';
import '../../core/privacy/amount_display.dart';
import '../../core/privacy/privacy_mask.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/row_amount.dart';
import '../../providers/chain_clock_provider.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/member_changes_provider.dart' show pastChangesProvider;
import '../../providers/received_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/vault_ops.dart' as rust;
import '../payments/payment_page_model.dart' show cantTellYet;
import '../payments/payment_widgets.dart';
import '../proposals/past_words.dart';
import 'home_model.dart';

bool _isNewVault(WidgetRef ref) {
  final vault = ref.watch(vaultProvider);
  return vault.balance?.totalZat == BigInt.zero &&
      !vault.isJoiningChange &&
      ref.watch(receivedProvider).items.isEmpty &&
      (ref.watch(pastChangesProvider).value ?? const []).isEmpty &&
      !ref
          .watch(proposalsProvider)
          .items
          .any((p) => p.stage == rust.ProposalStage.sent);
}

String receiveLabel(WidgetRef ref) =>
    _isNewVault(ref) ? kReceiveFirst : 'Receive';

String? noActivityLine(WidgetRef ref, {required bool funded}) => funded
    ? 'How about proposing your first payment?'
    : _isNewVault(ref)
    ? 'Receive funds first: share the vault address with the payer.'
    : null;

class HomeBalanceCard extends StatelessWidget {
  const HomeBalanceCard({
    super.key,
    required this.totalZat,
    required this.fiatText,
    this.heldText,
    required this.hidden,
    required this.onToggle,
    required this.threshold,
    required this.members,
    this.label = 'Vault balance',
  });

  final String label;

  final BigInt? totalZat;
  final String? fiatText;
  final String? heldText;
  final bool hidden;
  final VoidCallback onToggle;
  final int threshold;
  final int members;

  @override
  Widget build(BuildContext context) {
    final card = context.colors.vaultCard;
    final total = totalZat;
    final amount = total == null
        ? '—'
        : ZecAmount.fromZatoshi(total).balance.amountText;
    final held = hidden ? null : heldText;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 16, 18),
      decoration: BoxDecoration(
        color: card.background,
        borderRadius: BorderRadius.circular(AppRadii.large),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AppIcon(
                AppIcons.zcashCurrency,
                size: 18,
                color: card.textSecondary,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  label,
                  style: AppTypography.labelMedium.copyWith(
                    color: card.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              AppTappable(
                onTap: onToggle,
                semanticsLabel: hidden ? 'Show balance' : 'Hide balance',
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: card.chip,
                    borderRadius: BorderRadius.circular(AppRadii.xSmall),
                  ),
                  alignment: Alignment.center,
                  child: AppIcon(
                    hidden ? AppIcons.eyeClosed : AppIcons.eye,
                    size: 16,
                    color: card.text,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(
            height: MediaQuery.textScalerOf(context).scale(10) > 13
                ? AppSpacing.xs
                : 56,
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: hidden ? fixedPrivacyMask() : amount,
                    style: AppTypography.hero.copyWith(color: card.text),
                  ),
                  TextSpan(
                    text: ' $kZcashDefaultCurrencyTicker',
                    style: AppTypography.heroTicker.copyWith(
                      color: card.ticker,
                    ),
                  ),
                ],
              ),
              maxLines: 1,
            ),
          ),
          if (fiatText case final fiat?)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                hidden ? '\$${fixedPrivacyMask()}' : fiat,
                style: AppTypography.bodyMedium.copyWith(
                  color: card.textSecondary,
                ),
              ),
            ),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topLeft,
            child: held == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: Text(
                      held,
                      style: AppTypography.bodySmall.copyWith(
                        color: card.textSecondary,
                      ),
                    ),
                  ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              for (var i = 0; i < members; i++)
                Container(
                  width: 10,
                  height: 10,
                  margin: const EdgeInsets.only(right: 6),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < threshold ? card.accent : null,
                    border: Border.all(
                      color: i < threshold ? card.accent : card.emptyDot,
                      width: 1.5,
                    ),
                  ),
                ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  '$threshold of $members signers to send',
                  style: AppTypography.labelSmall.copyWith(
                    color: card.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class StatusRow extends StatelessWidget {
  const StatusRow({
    super.key,
    required this.title,
    required this.detail,
    required this.onTap,
    this.icon = AppIcons.time,
    this.ring,
    this.amount,
    this.faded = false,
    this.amountOnDetail = false,
  });
  final bool amountOnDetail;

  final String title;
  final String detail;
  final VoidCallback onTap;
  final String icon;
  final double? ring;
  final String? amount;
  final bool faded;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final large = MediaQuery.textScalerOf(context).scale(10) > 14;
    final amountText = amount == null
        ? null
        : RowAmount(
            amount!,
            color: faded ? colors.text.muted : colors.text.accent,
            tickerColor: faded ? colors.text.muted : colors.text.value,
          );
    return AppTappable(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colors.background.neutralSubtleOpacity,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: ring != null
                    ? WaitRing(ring!)
                    : AppIcon(icon, size: 18, color: colors.icon.regular),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppTypography.labelLarge.copyWith(
                        color: colors.text.accent,
                      ),
                    ),
                    if (detail.isNotEmpty || (amountOnDetail && !large)) ...[
                      const SizedBox(height: AppSpacing.xxs),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              large ? detail.replaceAll('\u00a0', ' ') : detail,
                              style: AppTypography.labelLarge.copyWith(
                                color: colors.text.secondary,
                              ),
                            ),
                          ),
                          if (amountText != null &&
                              amountOnDetail &&
                              !large) ...[
                            const SizedBox(width: AppSpacing.xs),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 176),
                              child: amountText,
                            ),
                          ],
                        ],
                      ),
                    ],
                    if (amountText != null && large)
                      Align(alignment: Alignment.centerLeft, child: amountText),
                  ],
                ),
              ),
              if (amountText != null && !large && !amountOnDetail) ...[
                const SizedBox(width: AppSpacing.xs),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 176),
                  child: amountText,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String rowAmount(BigInt zat, {required bool hide}) => amountWithTicker(
  ZecAmount.fromZatoshi(zat).listed.amountText,
  hide: hide,
  maskLength: 3,
);

class InProgressCard extends StatelessWidget {
  const InProgressCard({super.key, required this.items, required this.hide});
  final List<ProgressItem> items;
  final bool hide;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'In progress',
            style: AppTypography.labelLarge.copyWith(
              color: colors.text.accent,
              fontWeight: FontWeight.w600,
            ),
          ),
          for (final item in items) ...[
            const SizedBox(height: AppSpacing.s),
            StatusRow(
              key: ValueKey(item.key),
              title: item.title,
              detail: item.detail,
              icon: item.icon,
              ring: item.ring,
              amountOnDetail: true,
              amount: item.amountZat == null
                  ? null
                  : rowAmount(item.amountZat!, hide: hide),
              onTap: () => item.route != null
                  ? context.push(item.route!)
                  : item.proposalId == null
                  ? context.push('/spending-policy')
                  : openProposal(context, item.proposalId!),
            ),
          ],
        ],
      ),
    );
  }
}

class PastPaymentRow extends ConsumerWidget {
  const PastPaymentRow({
    super.key,
    required this.past,
    required this.hideAmount,
  });
  final rust.PastPayment past;
  final bool hideAmount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = past.proposal;
    final isCancelled = past.kind == rust.PastKind.cancelled;
    return StatusRow(
      title: pastTitle(
        past,
        me: ref.watch(vaultProvider.select((v) => v.myKeyHex)),
        names: ref.watch(signerNamesProvider),
      ),
      detail: pastDetail(past),
      icon: isCancelled ? AppIcons.cross : AppIcons.checkCircle,
      faded: isCancelled,
      amount: p.payments.isEmpty
          ? null
          : rowAmount(p.totalZat, hide: hideAmount),
      onTap: () => openProposal(context, p.id),
    );
  }
}

class PaymentRow extends ConsumerWidget {
  const PaymentRow({
    super.key,
    required this.proposal,
    required this.hideAmount,
  });
  final rust.ProposalInfo proposal;
  final bool hideAmount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = proposal;
    final clock = ref.watch(chainClockProvider);
    final title = recentTitle(
      p,
      me: ref.watch(vaultProvider.select((v) => v.myKeyHex)),
      names: ref.watch(signerNamesProvider),
      clock: clock,
    );
    final sent =
        p.stage == rust.ProposalStage.sent ||
        p.stage == rust.ProposalStage.sending;
    final unsure = cantTellYet(p, clock);
    return StatusRow(
      title: title,
      detail: recentDetail(
        p,
        before: memoBefore(p, ref.watch(proposalsProvider).items),
      ),
      icon: sent
          ? AppIcons.checkCircle
          : unsure
          ? AppIcons.time
          : AppIcons.cross,
      faded: !sent && !unsure,
      amount: p.payments.isEmpty
          ? null
          : rowAmount(p.totalZat, hide: hideAmount),
      onTap: () => openProposal(context, p.id),
    );
  }
}
