import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatting/chain_day.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_loading_icon.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../providers/chain_clock_provider.dart';
import '../../providers/privacy_mode_provider.dart';
import '../../providers/sent_before_provider.dart';
import '../payments/payment_widgets.dart';
import 'activity_feed.dart';
import 'past_words.dart';

class LeftScreen extends ConsumerWidget {
  const LeftScreen({super.key, required this.txid});
  final String txid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final before = ref.watch(sentBeforeProvider);
    final spend = before.byTxid(txid);
    if (spend == null) {
      return ZafeScreen(
        title: 'Sent',
        children: [
          const SizedBox(height: 120),
          Center(
            child: before.loaded
                ? Text(
                    'Payment not found',
                    style: AppTypography.bodyMedium.copyWith(
                      color: colors.text.secondary,
                    ),
                  )
                : AppLoadingIcon(size: 24, color: colors.icon.muted),
          ),
        ],
      );
    }
    final at = UnloggedActivity(
      spend,
      clock: ref.watch(chainClockProvider),
    ).time;
    final facts = [
      if (at != null)
        DetailRow(
          label: 'Sent',
          value: spend.blockTimeSecs > 0
              ? momentOf(at)
              : 'about ${momentOf(at)}',
        ),
      if (spend.minedHeight > 0) ...[
        DetailRow(label: 'Block', value: '${spend.minedHeight}'),
        DetailRow(label: 'Confirmations', value: '${spend.confirmations}'),
      ],
      TxIdRow(txid: spend.txid),
    ];
    return ZafeScreen(
      title: 'Sent',
      children: [
        PaymentCard(
          label: 'Sent, fee included',
          amountText: ZecAmount.fromZatoshi(spend.leftZat).receipt.amountText,
          hidden: ref.watch(privacyModeProvider),
        ),
        const SizedBox(height: AppSpacing.s),
        InfoStrip(
          kBeforeSignerChange,
          body: unloggedNote,
          icon: AppIcons.users,
        ),
        const SizedBox(height: AppSpacing.md),
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.md,
          ),
          child: Column(
            children: [
              ...facts.expand((row) => [const DetailDivider(), row]).skip(1),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }
}
