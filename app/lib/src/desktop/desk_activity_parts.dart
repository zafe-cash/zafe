import 'package:material_ui/material_ui.dart';

import '../core/formatting/zec_amount.dart';
import '../core/layout/detail_pane.dart';
import '../core/privacy/privacy_mask.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/mobile/zafe_detail.dart' show SignerTile;
import '../features/proposals/activity_feed.dart';
import '../features/proposals/past_words.dart';
import '../features/proposals/proposal_status.dart';
import '../rust/api/vault_ops.dart' as rust;
import 'desktop_kit.dart';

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

const _monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String deskWhen(DateTime? t, {DateTime? now}) {
  if (t == null) return '';
  final local = t.toLocal();
  final today = now ?? DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final clock = '${two(local.hour)}:${two(local.minute)}';
  final sameDay =
      local.year == today.year &&
      local.month == today.month &&
      local.day == today.day;
  if (sameDay) return 'Today, $clock';
  return '${_months[local.month - 1]} ${local.day}, $clock';
}

String deskDay(DateTime? t, {DateTime? now}) {
  if (t == null) return 'Earlier';
  final local = t.toLocal();
  final today = now ?? DateTime.now();
  final start = DateTime(today.year, today.month, today.day);
  if (!local.isBefore(start)) return 'Today';
  if (!local.isBefore(start.subtract(const Duration(days: 1)))) {
    return 'Yesterday';
  }
  if (local.year == today.year && local.month == today.month) {
    return 'Earlier in ${_monthNames[local.month - 1]}';
  }
  return '${_monthNames[local.month - 1]} ${local.year}';
}

List<(String, List<ActivityItem>)> deskDays(List<ActivityItem> items) {
  final out = <(String, List<ActivityItem>)>[];
  for (final item in items) {
    final pending = item is ReceivedActivity && item.pending;
    final title = deskDay(pending ? DateTime.now() : item.time);
    if (out.isEmpty || out.last.$1 != title) out.add((title, []));
    out.last.$2.add(item);
  }
  return out;
}

String proposalLine(rust.ProposalInfo p) {
  if (p.payments.isEmpty) return 'Back to the vault';
  if (p.payments.length > 1) return 'To ${p.payments.length} recipients';
  final first = p.payments.first;
  return first.memo.isNotEmpty
      ? first.memo
      : 'To ${shortAddress(first.address)}';
}

class DeskFeed extends StatelessWidget {
  const DeskFeed({
    super.key,
    required this.items,
    required this.hide,
    this.height,
  });

  final List<ActivityItem> items;
  final bool hide;
  final int? height;

  @override
  Widget build(BuildContext context) => DeskCard(
    child: Column(
      children: [
        for (final item in items)
          DeskActivityRow(item: item, hide: hide, height: height),
      ],
    ),
  );
}

class DeskActivityRow extends StatelessWidget {
  const DeskActivityRow({
    super.key,
    required this.item,
    required this.hide,
    this.height,
  });

  final ActivityItem item;
  final bool hide;
  final int? height;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final String icon;
    final String title;
    final String line;
    String? amount;
    var incoming = false;
    var faded = false;
    var tiles = const <String>[];
    VoidCallback? open;
    switch (item) {
      case ProposalActivity(:final proposal):
        final p = proposal;
        final expired = proposalExpired(p, height);
        faded = expired || proposalClosed(p);
        icon = expired
            ? DeskIcons.clock
            : switch (p.stage) {
                rust.ProposalStage.sending ||
                rust.ProposalStage.sent => DeskIcons.sent,
                rust.ProposalStage.rejected ||
                rust.ProposalStage.cancelling ||
                rust.ProposalStage.stopped ||
                rust.ProposalStage.lost ||
                rust.ProposalStage.cancelled => DeskIcons.cross,
                rust.ProposalStage.approved => DeskIcons.check,
                rust.ProposalStage.open ||
                rust.ProposalStage.waiting ||
                rust.ProposalStage.notApproved ||
                rust.ProposalStage.expired ||
                rust.ProposalStage.cantTellYet => DeskIcons.clock,
              };
        title = proposalTitle(p, height: height);
        line = proposalLine(p);
        amount = p.payments.isEmpty
            ? null
            : ZecAmount.fromZatoshi(p.totalZat).balance.amountText;
        tiles = p.approvals;
        open = () => openProposal(context, p.id);
      case PastPaymentActivity(:final past):
        final p = past.proposal;
        faded = past.kind == rust.PastKind.cancelled;
        icon = faded ? DeskIcons.cross : DeskIcons.sent;
        title = stayedTitle(past.kind) ?? proposalTitle(p);
        line = p.payments.isEmpty ? '' : proposalLine(p);
        amount = p.payments.isEmpty
            ? null
            : ZecAmount.fromZatoshi(p.totalZat).balance.amountText;
        tiles = p.approvals;
        open = () => openProposal(context, p.id);
      case UnloggedActivity(:final spend):
        icon = spend.isUnapproved ? DeskIcons.warn : DeskIcons.sent;
        title = spend.isUnapproved ? kLeftWithoutApproval : 'Sent';
        line = spend.isUnapproved ? '' : kBeforeSignerChange;
        amount = ZecAmount.fromZatoshi(spend.leftZat).balance.amountText;
        open = () => openLeft(context, spend);
      case ReceivedActivity(:final received):
        icon = DeskIcons.received;
        title = 'Received';
        line = received.memo.isNotEmpty
            ? received.memo
            : (item as ReceivedActivity).pending
            ? 'Confirming'
            : 'Confirmed';
        amount =
            '+${ZecAmount.fromZatoshi(received.amountZat).balance.amountText}';
        incoming = true;
        open = () => openReceived(context, received.txid);
      case final RelayMovedActivity moved:
        icon = DeskIcons.server;
        title = moved.label;
        line = 'Your funds didn\'t move';
      case PolicyLapsedActivity():
        icon = DeskIcons.clock;
        title = 'Limit change not approved';
        line = 'Nothing changed';
        faded = true;
      case SignerChangeActivity() || PastChangeActivity():
        icon = DeskIcons.clock;
        title = 'Signer change';
        line = '';
        faded = true;
    }
    final when = deskWhen(
      item is ReceivedActivity && (item as ReceivedActivity).pending
          ? null
          : item.time,
    );
    final amountColor = faded
        ? d.muted
        : incoming
        ? d.goldText
        : d.ink;
    return DeskHover(
      semanticsLabel: [title, line, ?amount, when].join(', '),
      onTap: open,
      builder: (context, hover) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: hover ? d.window : null,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: incoming
                    ? Color.lerp(d.surface, d.goldGlow, 0.18)
                    : d.surfaceSunk,
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: DeskIcon(
                icon,
                color: incoming ? d.goldText : d.inkSecondary,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: DesktopType.bodyMedium.copyWith(
                      color: faded ? d.muted : d.ink,
                    ),
                  ),
                  if (line.isNotEmpty)
                    Text(
                      line,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DesktopType.body.copyWith(color: d.muted),
                    ),
                ],
              ),
            ),
            if (tiles.isNotEmpty) ...[
              const SizedBox(width: 12),
              SignerStack(keys: tiles),
              const SizedBox(width: 18),
            ],
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (amount != null)
                  Zec(
                    amount: hide ? fixedPrivacyMask(length: 3) : amount,
                    style: DesktopType.rowAmount,
                    tickerStyle: DesktopType.rowTicker,
                    color: amountColor,
                    tickerColor: faded ? d.muted : d.goldText,
                    strike: faded && amount.isNotEmpty,
                  ),
                if (when.isNotEmpty)
                  Text(
                    when,
                    style: DesktopType.body.copyWith(
                      color: d.muted,
                      decoration: faded ? TextDecoration.lineThrough : null,
                      decorationColor: d.muted,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class SignerStack extends StatelessWidget {
  const SignerStack({super.key, required this.keys, this.size = 20});

  final List<String> keys;
  final double size;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final shown = keys.take(5).toList();
    return SizedBox(
      width: size + (shown.length - 1) * (size - 5) + 4,
      height: size + 4,
      child: Stack(
        children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(
              left: i * (size - 5),
              top: 0,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: d.surface,
                  borderRadius: BorderRadius.circular(size * 0.3 + 2),
                ),
                child: SignerTile(keyHex: shown[i], size: size),
              ),
            ),
        ],
      ),
    );
  }
}

class ProgressDots extends StatelessWidget {
  const ProgressDots({
    super.key,
    required this.done,
    required this.of,
    this.label,
  });

  final int done;
  final int of;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < of; i++) ...[
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: i < done ? d.brandText : null,
              border: i < done ? null : Border.all(color: d.muted, width: 1.5),
            ),
          ),
          const SizedBox(width: 6),
        ],
        Text(
          label ?? '$done of $of approved',
          style: DesktopType.body.copyWith(color: d.muted),
        ),
      ],
    );
  }
}

class DeskSection extends StatelessWidget {
  const DeskSection({
    super.key,
    required this.title,
    this.action,
    this.onAction,
  });

  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 34, 4, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: DesktopType.section.copyWith(color: d.ink),
              ),
            ),
          ),
          if (action != null)
            DeskHover(
              semanticsLabel: action,
              onTap: onAction,
              builder: (context, hover) => Text(
                action!,
                style: DesktopType.bodyMedium.copyWith(
                  color: d.brandText,
                  decoration: hover ? TextDecoration.underline : null,
                  decorationColor: d.brandText,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
