import '../../core/formatting/quoted_message.dart';
import 'package:flutter/widgets.dart';

import '../../core/formatting/member_label.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../payments/payment_page_model.dart';

const _shown = 3;
const kRestLocked = 'The rest isn\'t ready to spend yet.';

class PaidBeforeList extends StatelessWidget {
  const PaidBeforeList({super.key, required this.known, required this.onPick});
  final List<PaidBefore> known;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    if (known.isEmpty) return const SizedBox.shrink();
    final colors = context.colors;
    final quiet = AppTypography.bodySmall.copyWith(
      color: colors.text.secondary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: AppSpacing.md),
        Text(
          'Paid before',
          style: AppTypography.labelLarge.copyWith(
            color: colors.text.secondary,
          ),
        ),
        for (final k in known.take(_shown))
          AppTappable(
            onTap: () => onPick(k.address),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'To ${compactAddress(k.address)}',
                            style: AppTypography.codeSmall.copyWith(
                              color: colors.text.accent,
                            ),
                          ),
                          if (quotedMessage(k.memo) case final said?)
                            Text(
                              said,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.labelLarge.copyWith(
                                color: colors.text.accent,
                              ),
                            ),
                          Text(k.line, style: quiet),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    AppIcon(
                      AppIcons.chevronForward,
                      size: 16,
                      color: colors.icon.muted,
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
