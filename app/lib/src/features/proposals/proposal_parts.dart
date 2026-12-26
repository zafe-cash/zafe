import '../../core/formatting/quoted_message.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/layout/mobile/seen_gate.dart';
import '../../core/formatting/member_label.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/privacy/amount_display.dart';
import '../../core/layout/mobile/app_mobile_sheet.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../../core/widgets/mobile/mobile_address_verify_sheet.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../providers/privacy_mode_provider.dart';
import '../../rust/api/vault_ops.dart' as rust;
import '../../core/widgets/line_icon.dart';
import '../payments/payee_words.dart' show kLooksLikeAnother;
import '../../core/security/desktop_secrets.dart';

typedef RecipientLine = ({String address, BigInt amountZat, String memo});

class RecipientsCard extends ConsumerWidget {
  const RecipientsCard({
    super.key,
    required this.lines,
    this.onRemove,
    this.inFull = false,
    this.newPayees = const {},
    this.lookalikes = const {},
  });

  RecipientsCard.fromInputs(
    List<rust.PaymentInput> payments, {
    Key? key,
    void Function(int)? onRemove,
    bool inFull = false,
    Set<String> newPayees = const {},
    Set<int> lookalikes = const {},
  }) : this(
         key: key,
         inFull: inFull,
         newPayees: newPayees,
         lookalikes: lookalikes,
         lines: [
           for (final p in payments)
             (address: p.address, amountZat: p.amountZat, memo: p.memo),
         ],
         onRemove: onRemove,
       );

  RecipientsCard.fromProposal(
    List<rust.PaymentInfo> payments, {
    Key? key,
    bool inFull = false,
    Set<String> newPayees = const {},
    Set<int> lookalikes = const {},
  }) : this(
         key: key,
         inFull: inFull,
         lookalikes: lookalikes,
         newPayees: newPayees,
         lines: [
           for (final p in payments)
             (address: p.address, amountZat: p.amountZat, memo: p.memo),
         ],
       );

  final List<RecipientLine> lines;
  final void Function(int index)? onRemove;
  final bool inFull;
  final Set<String> newPayees;
  final Set<int> lookalikes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final hide = ref.watch(privacyModeProvider) && !inFull;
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
            MustSee(
              what: lines[i],
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (lookalikes.contains(i) ||
                              newPayees.contains(lines[i].address))
                            Text(
                              lookalikes.contains(i)
                                  ? kLooksLikeAnother
                                  : kFirstPayment,
                              style: AppTypography.labelLarge.copyWith(
                                color: colors.text.warning,
                              ),
                            ),
                          AppTappable(
                            onTap: () => showMobileAddressVerifySheet(
                              context,
                              title: 'Recipient ${i + 1}',
                              address: lines[i].address,
                            ),
                            semanticsLabel: 'Recipient ${i + 1} full address',
                            child: Text(
                              inFull
                                  ? groupedAddress(lines[i].address)
                                  : compactAddress(lines[i].address),
                              style: AppTypography.mono.copyWith(
                                color: colors.text.primary,
                              ),
                            ),
                          ),
                          if (quotedMessage(lines[i].memo) case final said?)
                            Text(
                              said,
                              maxLines: inFull ? null : 2,
                              overflow: inFull ? null : TextOverflow.ellipsis,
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
                        ).listed.amountText,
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

const kFirstPayment = 'First payment';

const kChecks = [
  ('Payments.', 'Recipients, amounts and memos are as shown.'),
  ('Funds.', 'Only the vault\'s money is spent.'),
  ('Change.', 'Everything left over returns to the vault.'),
  ('Fee.', 'The standard network fee.'),
  ('Network.', 'Valid here, with the expected expiry.'),
];

String get checkedItself =>
    '$thisDeviceTitle checked the transaction itself, not just this summary:';

Future<void> showDeviceCheckSheet(BuildContext context) =>
    showAppMobileSheet<void>(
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
          title: 'Checked on $thisDevice',
          onClose: () => Navigator.of(sheet).pop(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                checkedItself,
                style: AppTypography.bodyMedium.copyWith(
                  color: colors.text.accent,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              for (final (title, body) in kChecks) point(title, body),
            ],
          ),
        );
      },
    );
