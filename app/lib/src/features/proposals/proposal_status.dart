import 'package:flutter/widgets.dart';

import '../../core/widgets/row_amount.dart';
import '../../core/formatting/chain_day.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/privacy/amount_display.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../../rust/api/vault_ops.dart' as rust;

int blocksToSeconds(int from, int to) =>
    to <= from ? 0 : (to - from) * kBlockSeconds;

bool proposalSent(rust.ProposalInfo? p) =>
    p?.stage == rust.ProposalStage.sending ||
    p?.stage == rust.ProposalStage.sent;

bool proposalClosed(rust.ProposalInfo p) => switch (p.stage) {
  rust.ProposalStage.rejected ||
  rust.ProposalStage.notApproved ||
  rust.ProposalStage.stopped ||
  rust.ProposalStage.cancelled ||
  rust.ProposalStage.lost ||
  rust.ProposalStage.expired => true,
  _ => false,
};

bool proposalExpired(rust.ProposalInfo p, int? height) =>
    p.stage == rust.ProposalStage.notApproved ||
    p.stage == rust.ProposalStage.expired ||
    (p.stage == rust.ProposalStage.open ||
            p.stage == rust.ProposalStage.approved) &&
        p.expiryHeight > 0 &&
        height != null &&
        height >= p.expiryHeight;

String expiresIn(rust.ProposalInfo p, int height) =>
    blocksIn(height, p.expiryHeight);

String blocksIn(int from, int to) {
  final seconds = blocksToSeconds(from, to);
  final minutes = (seconds / 60).round();
  final hours = (seconds / 3600).round();
  final days = (seconds / 86400).round();
  String n(int v, String unit) => '$v $unit${v == 1 ? '' : 's'}';
  if (minutes < 60) return 'about ${n(minutes < 1 ? 1 : minutes, 'minute')}';
  if (hours < 36) return 'about ${n(hours, 'hour')}';
  return 'about ${n(days, 'day')}';
}

bool needsMyAction(rust.ProposalInfo p, {int? height}) =>
    !proposalExpired(p, height) &&
    ((p.stage == rust.ProposalStage.open && p.myVote == rust.MyVote.none) ||
        p.stage == rust.ProposalStage.approved);

String _soon(rust.ProposalInfo p, int? height) {
  if (height == null || p.expiryHeight <= 0) return '';
  final secs = blocksToSeconds(height, p.expiryHeight);
  return secs > 0 && secs < 86400
      ? ' · expires in ${expiresIn(p, height)}'
      : '';
}

String sendsIn(rust.ProposalInfo p, int? height) {
  final at = p.sendsAtHeight;
  return height == null || at == null || at <= height
      ? 'Sends soon'
      : 'Sends in ${blocksIn(height, at)}';
}

String proposalTitle(rust.ProposalInfo p, {int? height}) =>
    proposalExpired(p, height) ? 'Expired' : _title(p);

String _title(rust.ProposalInfo p) => switch (p.stage) {
  rust.ProposalStage.open =>
    p.myVote == rust.MyVote.none
        ? 'Needs your approval'
        : 'Waiting for approvals',
  rust.ProposalStage.waiting => 'Waiting',
  rust.ProposalStage.approved => 'Ready to send',
  rust.ProposalStage.rejected => 'Rejected',
  rust.ProposalStage.cancelling => 'Cancelling',
  rust.ProposalStage.stopped ||
  rust.ProposalStage.lost ||
  rust.ProposalStage.cancelled => 'Cancelled',
  rust.ProposalStage.notApproved || rust.ProposalStage.expired => 'Expired',
  rust.ProposalStage.sending ||
  rust.ProposalStage.sent => p.sentAnyway ? 'Sent anyway' : 'Sent',
};

String _icon(rust.ProposalInfo p, int? height) =>
    proposalExpired(p, height) ? AppIcons.time : _stageIcon(p);

String _stageIcon(rust.ProposalInfo p) => switch (p.stage) {
  rust.ProposalStage.open =>
    p.myVote == rust.MyVote.none ? AppIcons.editFilled : AppIcons.time,
  rust.ProposalStage.waiting ||
  rust.ProposalStage.notApproved ||
  rust.ProposalStage.expired => AppIcons.time,
  rust.ProposalStage.approved => AppIcons.plane,
  rust.ProposalStage.rejected ||
  rust.ProposalStage.cancelling ||
  rust.ProposalStage.stopped ||
  rust.ProposalStage.lost ||
  rust.ProposalStage.cancelled => AppIcons.cross,
  rust.ProposalStage.sending || rust.ProposalStage.sent => AppIcons.checkCircle,
};

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String formatTimestamp(BigInt unixSeconds) {
  final t = DateTime.fromMillisecondsSinceEpoch(unixSeconds.toInt() * 1000);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${_months[t.month - 1]} ${t.day}, ${two(t.hour)}:${two(t.minute)}';
}

class ProposalRow extends StatelessWidget {
  const ProposalRow({
    super.key,
    required this.proposal,
    required this.onTap,
    this.hideAmount = false,
    this.height,
  });
  final rust.ProposalInfo proposal;
  final bool hideAmount;
  final VoidCallback onTap;

  final int? height;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final p = proposal;
    final expired = proposalExpired(p, height);
    final faded = expired || proposalClosed(p);
    final needsMe = needsMyAction(p, height: height);
    final subtitle = expired
        ? (p.createdAt > BigInt.zero ? formatTimestamp(p.createdAt) : '')
        : switch (p.stage) {
            rust.ProposalStage.open =>
              '${p.approvals.length} of ${p.threshold} approved'
                  '${_soon(p, height)}',
            rust.ProposalStage.waiting => sendsIn(p, height),
            rust.ProposalStage.approved => 'Approved${_soon(p, height)}',
            _ => p.createdAt > BigInt.zero ? formatTimestamp(p.createdAt) : '',
          };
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
                  color: needsMe
                      ? colors.background.brandAlpha
                      : colors.background.neutralSubtleOpacity,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: AppIcon(
                  _icon(p, height),
                  size: 18,
                  color: needsMe ? colors.icon.brand : colors.icon.regular,
                  active: needsMe,
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      proposalTitle(p, height: height),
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
                  ],
                ),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 128),
                child: p.payments.isEmpty
                    ? Text(
                        'To vault',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.labelLarge.copyWith(
                          color: colors.text.secondary,
                        ),
                      )
                    : RowAmount(
                        amountWithTicker(
                          ZecAmount.fromZatoshi(p.totalZat).activity.amountText,
                          hide: hideAmount,
                          maskLength: 3,
                        ),
                        color: faded ? colors.text.muted : colors.text.accent,
                        tickerColor: faded
                            ? colors.text.muted
                            : colors.text.value,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
