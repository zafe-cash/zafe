import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../desktop/desk_onboarding.dart';
import '../../desktop/desk_dial.dart';
import '../../desktop/desk_document.dart';
import '../../desktop/desk_group.dart';
import '../../desktop/desk_payment.dart';
import '../../desktop/desktop_kit.dart';
import '../../core/formatting/chain_day.dart';
import '../../core/formatting/member_label.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/layout/detail_pane.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/privacy/amount_display.dart';
import '../../core/security/desktop_secrets.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../core/widgets/point_row.dart';
import '../../providers/chain_clock_provider.dart';
import '../../providers/member_changes_provider.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/policy_provider.dart';
import '../../providers/privacy_mode_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/unapproved_spends_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/vault_ops.dart' as rust;
import '../payments/payment_page_model.dart' show daysText;
import '../payments/payment_widgets.dart';
import '../payments/unapproved_words.dart';
import '../policy/policy_words.dart' show shownDelayDays;

part '../../desktop/desk_unapproved.dart';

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

String _when(WidgetRef ref, rust.UnapprovedSpendDetail spend) =>
    unapprovedWhen(spend, clock: ref.watch(chainClockProvider));

String _zec(BigInt zat, {required bool hide}) =>
    amountWithTicker(ZecAmount.fromZatoshi(zat).receipt.amountText, hide: hide);

List<String> _others(WidgetRef ref) {
  final vault = ref.watch(vaultProvider);
  final names = ref.watch(signerNamesProvider);
  final me = vault.myKeyHex;
  return [
    for (final m in vault.summary?.members ?? const <String>[])
      if (m != me) memberLabel(m, me: me, names: names),
  ];
}

bool sameKeysStill(
  List<rust.UnapprovedSpendDetail> spends,
  List<PastChange> past,
) {
  if (past.isEmpty) return spends.isNotEmpty;
  final last = past.map((c) => c.at).reduce((a, b) => b.isAfter(a) ? b : a);
  return spends.any(
    (s) =>
        s.blockTimeSecs == 0 ||
        DateTime.fromMillisecondsSinceEpoch(
          s.blockTimeSecs * 1000,
        ).isAfter(last),
  );
}

bool moneyAtRisk(WidgetRef ref) => sameKeysStill(
  ref.watch(unapprovedSpendsProvider),
  ref.watch(pastChangesProvider).value ?? const [],
);

bool isHistoryRead(WidgetRef ref) =>
    ref.watch(proposalsProvider.select((p) => p.hasReadHistory));

String receiveRisk(WidgetRef ref) =>
    isHistoryRead(ref) ? kUnapprovedReceiveBody : kMoneyLeftReceiveBody;

({String title, String body, void Function(BuildContext context) open})?
unapprovedNews(WidgetRef ref) {
  final spends = ref.watch(unapprovedSpendsProvider);
  if (spends.isEmpty) return null;
  final latest = spends.reduce((a, b) => b.minedHeight > a.minedHeight ? b : a);
  final hide = ref.watch(privacyModeProvider);
  final when = sentAround(_when(ref, latest));
  return (
    title: isHistoryRead(ref)
        ? unapprovedTitle(_amountOf(latest, hide: hide))
        : moneyLeftTitle(_amountOf(latest, hide: hide)),
    body: [
      if (when.isNotEmpty) when,
      isHistoryRead(ref)
          ? askOthersNow(_others(ref))
          : 'Zafe can\'t tell yet if it was approved.',
    ].join(' '),
    open: (context) => context.push('/unapproved'),
  );
}

String _amountOf(rust.UnapprovedSpendDetail spend, {required bool hide}) =>
    hide || spend.leftZat == BigInt.zero ? '' : _zec(spend.leftZat, hide: hide);

class UnapprovedAlert extends ConsumerWidget {
  const UnapprovedAlert({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final news = unapprovedNews(ref);
    if (news == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: AlertCard(
        news.title,
        urgent: true,
        body: news.body,
        onTap: () => news.open(context),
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
    final summary = ref.watch(vaultProvider).summary;
    final policy = ref.watch(policyProvider).value?.now;
    final proposals = ref.watch(proposalsProvider).items;
    final atRisk = moneyAtRisk(ref);
    final isJudged = isHistoryRead(ref);
    final steps = summary == null
        ? const <UnapprovedStep>[]
        : !isJudged
        ? [askWhetherApproved(_others(ref))]
        : !atRisk
        ? [checkWhenItLeft(_others(ref))]
        : unapprovedSteps(
            others: _others(ref),
            threshold: summary.threshold,
            members: summary.members.length,
            limitWait: policy == null ? null : daysText(shownDelayDays(policy)),
          );
    final title = spends.length == 1
        ? (isJudged ? unapprovedTitle : moneyLeftTitle)(
            _amountOf(spends.single, hide: hide),
          )
        : isJudged
        ? '${spends.length} payments were sent without approval in Zafe'
        : kMoneyLeft;
    final meaning = summary == null
        ? null
        : !isJudged
        ? kMoneyLeftUnjudged
        : !atRisk
        ? kUnapprovedOldKeys
        : unapprovedMeaning(
            threshold: summary.threshold,
            members: summary.members.length,
          );
    if (isDesktopPlatform) {
      return DeskUnapproved(
        title: title,
        meaning: meaning,
        steps: steps,
        isJudged: isJudged,
        spends: [
          for (final spend in spends)
            (
              spend: spend,
              when: _when(ref, spend),
              lost: paymentLostTo(spend.txid, proposals)?.id,
            ),
        ],
        hide: hide,
      );
    }
    return ZafeScreen(
      title: isJudged ? kUnapprovedPage : kMoneyLeftPage,
      bottom: isJudged
          ? null
          : AppButton(
              expand: true,
              onPressed: () => context.push('/status'),
              child: const Text('Open Status'),
            ),
      children: [
        AlertCard(title, urgent: true, body: meaning),
        if (steps.isNotEmpty) const SizedBox(height: AppSpacing.md),
        for (final (i, step) in steps.indexed)
          PointRow(
            icon: step.icon,
            title: step.title,
            body: step.body,
            last: i == steps.length - 1,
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
                  DetailRow(label: 'Sent', value: left),
                  const DetailDivider(),
                ],
                if (spend.minedHeight > 0) ...[
                  DetailRow(label: 'Block', value: '${spend.minedHeight}'),
                  const DetailDivider(),
                ],
                TxIdRow(txid: spend.txid),
                if (paymentLostTo(spend.txid, proposals) case final lost?) ...[
                  const DetailDivider(),
                  AppButton(
                    expand: true,
                    variant: AppButtonVariant.ghost,
                    onPressed: () => openProposal(context, lost.id),
                    child: const Text('Open the payment it replaced'),
                  ),
                ],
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
