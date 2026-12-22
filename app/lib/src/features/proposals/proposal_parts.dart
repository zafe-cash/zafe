import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/network_config.dart';
import '../../core/errors/zafe_error_copy.dart';
import '../../core/formatting/member_label.dart';
import '../../core/storage/member_names.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/privacy/amount_display.dart';
import '../../core/privacy/privacy_mask.dart';
import '../../core/layout/mobile/app_mobile_sheet.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_loading_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../../core/widgets/mobile/mobile_address_verify_sheet.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../providers/privacy_mode_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/tx_chain_facts_provider.dart';
import '../../rust/api/vault_ops.dart' as rust;
import 'proposal_status.dart';
import 'proposal_timeline.dart';
import '../../core/widgets/line_icon.dart';
import '../../core/security/desktop_secrets.dart';

class ProposalBody extends ConsumerWidget {
  const ProposalBody({
    super.key,
    required this.proposal,
    required this.members,
    required this.me,
    this.send,
    this.height,
    this.names,
  });
  final rust.ProposalInfo proposal;
  final List<String> members;
  final String? me;
  final SendState? send;

  final SignerNames? names;

  final int? height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = proposal;
    final sending = send?.running ?? false;
    final expired = proposalExpired(p, height);
    final showReview =
        !expired &&
        (p.stage == rust.ProposalStage.open ||
            p.stage == rust.ProposalStage.waiting ||
            p.stage == rust.ProposalStage.approved);
    final txid = p.txid ?? send?.txid;
    final paidPublicly = !showReview
        ? null
        : switch (ref.watch(proposalReviewProvider(p.id)).value) {
            final r? when r.verified => r.isPublic,
            _ => null,
          };

    final payment = p.payments.isEmpty ? null : p.payments.first;
    final facts = txid != null && p.stage == rust.ProposalStage.sent
        ? ref.watch(txChainFactsProvider(txid)).value
        : null;
    final mined = facts != null && facts.minedHeight > 0;
    final details = <Widget>[
      if (payment != null && p.payments.length == 1 && payment.memo.isNotEmpty)
        DetailRow(label: 'Message', value: payment.memo),
      if (showReview) _ReviewRows(id: p.id),
      if (mined && facts.blockTimeSecs > 0)
        DetailRow(
          label: 'Sent',
          value: formatTimestamp(BigInt.from(facts.blockTimeSecs)),
        ),
      if (mined) ...[
        DetailRow(label: 'Block', value: '${facts.minedHeight}'),
        DetailRow(label: 'Confirmations', value: '${facts.confirmations}'),
      ],
      if (txid != null) TxIdRow(txid: txid),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (payment == null)
          const SweepCard()
        else
          PaymentCard(
            amountText: ZecAmount.fromZatoshi(p.totalZat).receipt.amountText,
            hidden: ref.watch(privacyModeProvider),
            address: payment.address,
            recipients: p.payments.length,
            isPublic: paidPublicly,
            strikethrough: expired || proposalClosed(p),
            onFullAddress: () => showMobileAddressVerifySheet(
              context,
              title: 'Full address',
              address: payment.address,
            ),
          ),
        if (p.payments.length > 1) ...[
          const SizedBox(height: AppSpacing.md),
          RecipientsCard.fromProposal(p.payments),
        ],
        const SizedBox(height: AppSpacing.md),
        ProposalTimeline(
          steps: timelineSteps(
            p,
            members: members,
            me: me,
            names: names ?? SignerNames.none,
            height: height,
            sending: sending,
          ),
        ),
        if (details.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          MobileSurfaceCard(
            cornerRadius: AppRadii.large,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.md,
            ),
            child: Column(
              children: [
                ...details.expand((w) => [const DetailDivider(), w]).skip(1),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class PaymentRequestView extends ConsumerStatefulWidget {
  const PaymentRequestView({
    super.key,
    required this.proposal,
    required this.members,
    required this.me,
    required this.names,
    this.height,
    this.note,
  });
  final rust.ProposalInfo proposal;
  final List<String> members;
  final String? me;
  final SignerNames names;
  final int? height;

  final Widget? note;

  @override
  ConsumerState<PaymentRequestView> createState() => _PaymentRequestViewState();
}

class _PaymentRequestViewState extends ConsumerState<PaymentRequestView> {
  bool _details = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final p = widget.proposal;
    final hide = ref.watch(privacyModeProvider);
    final payment = p.payments.isEmpty ? null : p.payments.first;
    final review = ref.watch(proposalReviewProvider(p.id)).value;
    final paidPublicly = review?.verified == true ? review!.isPublic : null;
    final amountZat = payment != null
        ? p.totalZat
        : review?.verified == true
        ? review!.changeZat
        : null;
    final who = memberLabel(p.author, me: widget.me, names: widget.names);
    final soon = widget.height == null || p.expiryHeight <= 0
        ? null
        : blocksToSeconds(widget.height!, p.expiryHeight) < 86400
        ? expiresIn(p, widget.height!)
        : null;
    final display = AppTypography.hero.copyWith(color: colors.text.accent);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: AppSpacing.md),
        Center(child: SignerTile(keyHex: p.author, size: 56)),
        const SizedBox(height: AppSpacing.s),
        Text(
          p.author == widget.me
              ? (payment == null
                    ? 'You proposed moving funds'
                    : 'You proposed sending')
              : (payment == null
                    ? '$who asks to move funds'
                    : '$who asks to send'),
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        if (amountZat != null)
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: hide
                        ? fixedPrivacyMask()
                        : ZecAmount.fromZatoshi(amountZat).receipt.amountText,
                    style: AppTypography.hero.copyWith(color: display.color),
                  ),
                  TextSpan(
                    text: ' $kZcashDefaultCurrencyTicker',
                    style: AppTypography.heroTicker.copyWith(
                      color: colors.text.value,
                    ),
                  ),
                ],
              ),
              maxLines: 1,
            ),
          ),
        if (widget.note case final note?) ...[
          const SizedBox(height: AppSpacing.xs),
          note,
        ],
        const SizedBox(height: AppSpacing.s),
        if (payment == null)
          Text(
            'Back to the vault',
            textAlign: TextAlign.center,
            style: AppTypography.labelLarge.copyWith(
              color: colors.text.secondary,
            ),
          )
        else
          Center(
            child: AppTappable(
              semanticsLabel: 'Show the full address',
              onTap: () => showMobileAddressVerifySheet(
                context,
                title: 'Full address',
                address: payment.address,
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.s,
                  vertical: AppSpacing.xs,
                ),
                decoration: BoxDecoration(
                  color: colors.background.neutralSubtleOpacity,
                  borderRadius: BorderRadius.circular(AppRadii.full),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (paidPublicly != null) ...[
                      AppIcon(
                        paidPublicly ? AppIcons.eye : AppIcons.shieldKeyhole,
                        size: 14,
                        color: colors.icon.brand,
                      ),
                      const SizedBox(width: AppSpacing.xxs),
                    ],
                    Flexible(
                      child: Text(
                        p.payments.length > 1
                            ? 'To ${p.payments.length} recipients'
                            : 'To ${compactAddress(payment.address)}',
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.codeSmall.copyWith(
                          color: colors.text.accent,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xxs),
                    AppIcon(
                      AppIcons.chevronForward,
                      size: 14,
                      color: colors.icon.muted,
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (paidPublicly == true) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            p.payments.length > 1
                ? 'Includes a public address. Anyone can see that payment.'
                : 'Public address. Anyone can see this payment.',
            textAlign: TextAlign.center,
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ],
        if (payment != null &&
            p.payments.length == 1 &&
            payment.memo.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            '"${payment.memo}"',
            textAlign: TextAlign.center,
            style: AppTypography.bodyMedium.copyWith(color: colors.text.accent),
          ),
        ],
        if (p.payments.length > 1) ...[
          const SizedBox(height: AppSpacing.md),
          RecipientsCard.fromProposal(p.payments),
        ],
        const SizedBox(height: AppSpacing.lg),
        _DeviceCheck(id: p.id),
        if (soon != null) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Expires in $soon',
            textAlign: TextAlign.center,
            style: AppTypography.bodySmall.copyWith(color: colors.text.warning),
          ),
        ],
        const SizedBox(height: AppSpacing.lg),
        AppTappable(
          semanticsLabel: _details ? 'Hide details' : 'Show details',
          onTap: () => setState(() => _details = !_details),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'Details',
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.secondary,
                  ),
                ),
                const SizedBox(width: AppSpacing.xxs),
                AnimatedRotation(
                  turns: _details ? 0.75 : 0.25,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  child: AppIcon(
                    AppIcons.chevronForward,
                    size: 16,
                    color: colors.icon.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: !_details
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.s),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ProposalTimeline(
                        steps: timelineSteps(
                          p,
                          members: widget.members,
                          me: widget.me,
                          names: widget.names,
                          height: widget.height,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      MobileSurfaceCard(
                        cornerRadius: AppRadii.large,
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm,
                          vertical: AppSpacing.md,
                        ),
                        child: Column(
                          children: [_ReviewRows(id: p.id, withCheck: false)],
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class _DeviceCheck extends ConsumerWidget {
  const _DeviceCheck({required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final review = ref.watch(proposalReviewProvider(id));
    Widget line(Widget icon, String text, Color color) => Center(
      child: AppTappable(
        semanticsLabel: text,
        onTap: () => showDeviceCheckSheet(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              icon,
              const SizedBox(width: AppSpacing.xs),
              Flexible(
                child: Text(
                  text,
                  style: AppTypography.labelLarge.copyWith(color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return review.when(
      loading: () => line(
        AppLoadingIcon(size: 16, color: colors.icon.muted),
        'Checking on $thisDevice...',
        colors.text.secondary,
      ),
      error: (e, _) => AppTappable(
        onTap: () => ref.invalidate(proposalReviewProvider(id)),
        child: Text(
          zafeErrorMessage(e, fallback: 'Couldn\'t check. Tap to retry.'),
          textAlign: TextAlign.center,
          style: AppTypography.bodySmall.copyWith(color: colors.text.warning),
        ),
      ),
      data: (r) => r.verified
          ? line(
              AppIcon(
                AppIcons.checkCircle,
                size: 18,
                color: colors.icon.value,
                patina: colors.icon.value,
              ),
              (isDesktopPlatform
                  ? 'Checked on this computer'
                  : 'Checked on this phone'),
              colors.text.accent,
            )
          : MobileSurfaceCard(
              cornerRadius: AppRadii.large,
              child: Text(
                'This transaction does not do what the request says. Don\'t approve it. (${r.problem})',
                style: AppTypography.bodySmall.copyWith(
                  color: colors.text.destructive,
                ),
              ),
            ),
    );
  }
}

class _ReviewRows extends ConsumerWidget {
  const _ReviewRows({required this.id, this.withCheck = true});
  final String id;

  final bool withCheck;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final review = ref.watch(proposalReviewProvider(id));
    final hide = ref.watch(privacyModeProvider);
    return review.when(
      loading: () => DetailRow(
        label: 'Checking on $thisDevice...',
        value: '',
        trailing: AppLoadingIcon(size: 16, color: colors.icon.muted),
      ),
      error: (e, _) => AppTappable(
        onTap: () => ref.invalidate(proposalReviewProvider(id)),
        child: DetailRow(
          label: 'Check',
          value: zafeErrorMessage(
            e,
            fallback: 'Couldn\'t check. Tap to retry.',
          ),
          trailing: AppIcon(AppIcons.renew, size: 16, color: colors.icon.muted),
        ),
      ),
      data: (r) => r.verified
          ? Column(
              children: [
                DetailRow(
                  label: 'Network fee',
                  value: amountWithTicker(
                    ZecAmount.fromZatoshi(r.feeZat).fee.amountText,
                    hide: hide,
                  ),
                ),
                if (r.isPublic) ...[
                  const DetailDivider(),
                  const DetailRow(
                    label: 'Public address',
                    value: 'Anyone can see this payment',
                  ),
                ],
                const DetailDivider(),
                DetailRow(
                  label: 'Change to vault',
                  value: amountWithTicker(
                    ZecAmount.fromZatoshi(r.changeZat).receipt.amountText,
                    hide: hide,
                  ),
                ),
                if (withCheck) ...[
                  const DetailDivider(),
                  DetailRow(
                    label: (isDesktopPlatform
                        ? 'Checked on this computer'
                        : 'Checked on this phone'),
                    onHelp: () => showDeviceCheckSheet(context),
                    value: 'Matches',
                    trailing: AppIcon(
                      AppIcons.checkCircle,
                      size: 16,
                      color: colors.icon.value,
                      patina: colors.icon.value,
                    ),
                  ),
                ],
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DetailRow(
                  label: (isDesktopPlatform
                      ? 'Checked on this computer'
                      : 'Checked on this phone'),
                  onHelp: () => showDeviceCheckSheet(context),
                  value: 'Does not match',
                  trailing: AppIcon(
                    AppIcons.warning,
                    size: 16,
                    color: colors.icon.destructive,
                    patina: colors.icon.destructive,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'The transaction does not do exactly what the proposal says. Don\'t approve it. (${r.problem})',
                  style: AppTypography.bodySmall.copyWith(
                    color: colors.text.destructive,
                  ),
                ),
              ],
            ),
    );
  }
}

typedef RecipientLine = ({String address, BigInt amountZat, String memo});

class RecipientsCard extends ConsumerWidget {
  const RecipientsCard({super.key, required this.lines, this.onRemove});

  RecipientsCard.fromInputs(
    List<rust.PaymentInput> payments, {
    Key? key,
    void Function(int)? onRemove,
  }) : this(
         key: key,
         lines: [
           for (final p in payments)
             (address: p.address, amountZat: p.amountZat, memo: p.memo),
         ],
         onRemove: onRemove,
       );

  RecipientsCard.fromProposal(List<rust.PaymentInfo> payments, {Key? key})
    : this(
        key: key,
        lines: [
          for (final p in payments)
            (address: p.address, amountZat: p.amountZat, memo: p.memo),
        ],
      );

  final List<RecipientLine> lines;
  final void Function(int index)? onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final hide = ref.watch(privacyModeProvider);
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.s,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${lines.length} recipients',
            style: AppTypography.labelLarge.copyWith(
              color: colors.text.accent,
              fontWeight: FontWeight.w600,
            ),
          ),
          for (var i = 0; i < lines.length; i++) ...[
            if (i > 0) const DetailDivider(),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppTappable(
                          onTap: () => showMobileAddressVerifySheet(
                            context,
                            title: 'Recipient ${i + 1}',
                            address: lines[i].address,
                          ),
                          semanticsLabel: 'Recipient ${i + 1} full address',
                          child: Text(
                            compactAddress(lines[i].address),
                            style: AppTypography.mono.copyWith(
                              color: colors.text.primary,
                            ),
                          ),
                        ),
                        if (lines[i].memo.isNotEmpty)
                          Text(
                            lines[i].memo,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.bodySmall.copyWith(
                              color: colors.text.secondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Text(
                    amountWithTicker(
                      ZecAmount.fromZatoshi(
                        lines[i].amountZat,
                      ).activity.amountText,
                      hide: hide,
                      maskLength: 3,
                    ),
                    style: AppTypography.labelLarge.copyWith(
                      color: colors.text.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (onRemove != null && lines.length > 1) ...[
                    const SizedBox(width: AppSpacing.xs),
                    AppTappable(
                      onTap: () => onRemove!(i),
                      semanticsLabel: 'Remove recipient ${i + 1}',
                      child: AppIcon(
                        AppIcons.cross,
                        size: 18,
                        color: colors.icon.muted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class SweepCard extends StatelessWidget {
  const SweepCard({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AppIcon(
                AppIcons.shieldKeyhole,
                size: 20,
                color: colors.icon.accent,
              ),
              const SizedBox(width: AppSpacing.xs),
              Text(
                'Move funds back to the vault',
                style: AppTypography.labelLarge.copyWith(
                  color: colors.text.accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Moves a cancelled payment\'s funds back to this vault so it can never be sent. Only the network fee leaves.',
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> showDeviceCheckSheet(
  BuildContext context,
) => showAppMobileSheet<void>(
  context: context,
  builder: (sheet) {
    final colors = sheet.colors;
    Widget point(String title, String body) => Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.s),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LineIcon(
            size: 16,
            line: AppTypography.bodyMedium,
            icon: AppIcon(
              AppIcons.checkCircle,
              size: 16,
              color: colors.icon.value,
              patina: colors.icon.value,
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$title ',
                    style: TextStyle(color: colors.text.accent),
                  ),
                  TextSpan(text: body),
                ],
              ),
              style: AppTypography.bodyMedium.copyWith(
                color: colors.text.secondary,
              ),
            ),
          ),
        ],
      ),
    );
    return MobileModalScaffold(
      title: (isDesktopPlatform
          ? 'Checked on this computer'
          : 'Checked on this phone'),
      onClose: () => Navigator.of(sheet).pop(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '$thisDeviceTitle checked the transaction itself, not just this summary:',
            style: AppTypography.bodyMedium.copyWith(color: colors.text.accent),
          ),
          const SizedBox(height: AppSpacing.sm),
          point('Payments.', 'Recipients, amounts and memos are as shown.'),
          point('Funds.', 'Only the vault\'s money is spent.'),
          point('Change.', 'Everything left over returns to the vault.'),
          point('Fee.', 'The standard network fee.'),
          point('Network.', 'Valid here, with the expected expiry.'),
        ],
      ),
    );
  },
);
