import 'package:flutter/widgets.dart';

import '../../core/widgets/row_amount.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/privacy/amount_display.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../proposals/proposal_status.dart' show formatTimestamp;
import '../../rust/api/vault_ops.dart' as rust;

const kCoinbaseMaturity = 100;

String receivedStatus(rust.ReceivedInfo r) {
  if (r.minedHeight == 0) return 'Pending';
  if (r.isCoinbase && r.confirmations < kCoinbaseMaturity) {
    return 'Maturing (${r.confirmations} of $kCoinbaseMaturity)';
  }
  return 'Confirmed';
}

String receivedAmountText(
  rust.ReceivedInfo r, {
  required bool hide,
  bool detail = false,
}) {
  final amount = ZecAmount.fromZatoshi(r.amountZat);
  return amountWithTicker(
    '+${(detail ? amount.receipt : amount.activity).amountText}',
    hide: hide,
    maskLength: detail ? 6 : 3,
  );
}

class ReceivedRow extends StatelessWidget {
  const ReceivedRow({
    super.key,
    required this.received,
    required this.onTap,
    this.hideAmount = false,
  });
  final rust.ReceivedInfo received;
  final bool hideAmount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final r = received;
    final subtitle = r.minedHeight == 0
        ? 'Pending'
        : r.blockTimeSecs > 0
        ? formatTimestamp(BigInt.from(r.blockTimeSecs))
        : 'Confirmed';
    final large = MediaQuery.textScalerOf(context).scale(10) > 14;
    final amount = RowAmount(
      receivedAmountText(r, hide: hideAmount),
      color: r.minedHeight == 0 ? colors.text.secondary : colors.text.value,
    );
    return AppTappable(
      onTap: onTap,
      semanticsLabel: 'Received payment',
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
                  color: colors.background.valueAlpha,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: AppIcon(
                  AppIcons.arrowDown,
                  size: 18,
                  color: colors.text.value,
                  patina: colors.text.value,
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Received',
                      style: AppTypography.labelLarge.copyWith(
                        color: colors.text.accent,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xxs),
                    Text(
                      subtitle,
                      style: AppTypography.labelLarge.copyWith(
                        color: colors.text.secondary,
                      ),
                    ),
                    if (large)
                      Align(alignment: Alignment.centerLeft, child: amount),
                  ],
                ),
              ),
              if (!large)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 128),
                  child: amount,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
