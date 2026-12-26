import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/formatting/zec_amount.dart';
import '../core/layout/detail_pane.dart';
import '../core/privacy/privacy_mask.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/mobile/zafe_detail.dart' show SignerTile;
import '../features/proposals/activity_feed.dart';
import '../features/proposals/past_words.dart';
import '../features/proposals/proposal_status.dart';
import '../core/config/network_config.dart';
import '../features/home/home_model.dart' show ProgressItem;
import '../features/payments/payment_page_model.dart' show cantTellYet;
import '../providers/chain_clock_provider.dart';
import '../providers/member_names_provider.dart';
import '../providers/vault_provider.dart';
import '../rust/api/members.dart' show MemberChangeStage;
import '../rust/api/vault_ops.dart' as rust;
import 'desk_dial.dart' show DeskDial, deskIconFor;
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

List<(String, List<ActivityItem>)> deskDays(
  List<ActivityItem> items, {
  DateTime? now,
}) {
  final out = <(String, List<ActivityItem>)>[];
  for (final item in items) {
    final pending = item is ReceivedActivity && item.pending;
    final title = deskDay(
      pending ? now ?? DateTime.now() : item.time,
      now: now,
    );
    if (out.isEmpty || out.last.$1 != title) out.add((title, []));
    out.last.$2.add(item);
  }
  return out;
}

bool isSince(ActivityItem item, DateTime last) {
  if (item is ReceivedActivity && item.pending) return true;
  return item.time?.isAfter(last) ?? false;
}

String proposalLine(rust.ProposalInfo p) {
  if (p.payments.isEmpty) return 'Back to the vault';
  if (p.payments.length > 1) return 'To ${p.payments.length} recipients';
  final first = p.payments.first;
  return first.memo.isNotEmpty
      ? first.memo
      : 'To ${shortAddress(first.address)}';
}

class DeskDay extends StatelessWidget {
  const DeskDay(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 26, 6, 10),
    child: Semantics(
      header: true,
      child: Text(
        title,
        style: DesktopType.day.copyWith(color: context.desk.muted),
      ),
    ),
  );
}

class DeskFeed extends StatelessWidget {
  const DeskFeed({super.key, required this.items, required this.hide});

  final List<ActivityItem> items;
  final bool hide;

  @override
  Widget build(BuildContext context) => DeskCard(
    child: Column(
      children: [
        for (final item in items) DeskActivityRow(item: item, hide: hide),
      ],
    ),
  );
}

class DeskWaitingRow extends StatelessWidget {
  const DeskWaitingRow({
    super.key,
    required this.item,
    required this.asks,
    required this.hide,
  });

  final ProgressItem item;
  final bool asks;
  final bool hide;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final amount = item.amountZat;
    return _Row(
      lead: item.ring == null
          ? _Seat(icon: deskIconFor(item.icon), color: d.inkSecondary)
          : DeskDial(size: 38, share: item.ring!),
      title: item.title,
      line: item.detail,
      amount: amount == null
          ? null
          : ZecAmount.fromZatoshi(amount).balance.amountText,
      hide: hide,
      asks: asks,
      onTap: () => switch (item) {
        ProgressItem(:final route?) => context.push(route),
        ProgressItem(:final proposalId?) => openProposal(context, proposalId),
        _ => context.push('/spending-policy'),
      },
    );
  }
}

class DeskActivityRow extends ConsumerWidget {
  const DeskActivityRow({super.key, required this.item, required this.hide});

  final ActivityItem item;
  final bool hide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final item = this.item;
    final clock = ref.watch(chainClockProvider);
    final title = activityTitle(
      item,
      me: ref.watch(vaultProvider.select((v) => v.myKeyHex)),
      names: ref.watch(signerNamesProvider),
      clock: clock,
    );
    final pending = item is ReceivedActivity && item.pending;
    final (String icon, String line, BigInt? zat, bool faded) = switch (item) {
      ProposalActivity(:final proposal) => (
        proposalSent(proposal)
            ? DeskIcons.sent
            : cantTellYet(proposal, clock)
            ? DeskIcons.clock
            : DeskIcons.cross,
        proposalLine(proposal),
        proposal.payments.isEmpty ? null : proposal.totalZat,
        !proposalSent(proposal) && !cantTellYet(proposal, clock),
      ),
      PastPaymentActivity(:final past) => (
        past.kind == rust.PastKind.cancelled
            ? DeskIcons.cross
            : past.kind == rust.PastKind.paid
            ? DeskIcons.sent
            : DeskIcons.shieldCheck,
        past.proposal.payments.isEmpty ? '' : proposalLine(past.proposal),
        past.proposal.payments.isEmpty ? null : past.proposal.totalZat,
        past.kind == rust.PastKind.cancelled,
      ),
      UnloggedActivity(:final spend) => (
        spend.isUnapproved ? DeskIcons.warn : DeskIcons.sent,
        spend.isUnapproved ? '' : kBeforeSignerChange,
        spend.leftZat,
        false,
      ),
      ReceivedActivity(:final received) => (
        DeskIcons.received,
        received.memo.isNotEmpty
            ? received.memo
            : pending
            ? 'Confirming'
            : 'Confirmed',
        received.amountZat,
        false,
      ),
      RelayMovedActivity() => (
        DeskIcons.server,
        'Your funds didn\'t move',
        null,
        false,
      ),
      PolicyLapsedActivity() => (
        DeskIcons.cross,
        'Nothing changed',
        null,
        true,
      ),
      SignerChangeActivity(:final change) => (
        change.stage == MemberChangeStage.done
            ? DeskIcons.signers
            : DeskIcons.cross,
        '',
        null,
        change.stage != MemberChangeStage.done,
      ),
      PastChangeActivity(:final change) => (
        DeskIcons.signers,
        change.text,
        null,
        false,
      ),
    };
    final incoming = item is ReceivedActivity;
    final alarm = item is UnloggedActivity && item.spend.isUnapproved;
    return _Row(
      lead: _Seat(
        icon: icon,
        color: alarm
            ? d.destructiveText
            : incoming
            ? d.goldText
            : d.inkSecondary,
        fill: alarm
            ? Color.lerp(d.surface, d.destructiveText, 0.12)
            : incoming
            ? Color.lerp(d.surface, d.goldGlow, 0.18)
            : null,
      ),
      title: title,
      line: line,
      signers: switch (item) {
        ProposalActivity(:final proposal) => proposal.approvals,
        PastPaymentActivity(:final past) => past.proposal.approvals,
        _ => const [],
      },
      amount: zat == null
          ? null
          : '${incoming ? '+' : ''}${ZecAmount.fromZatoshi(zat).balance.amountText}',
      when: pending ? '' : deskWhen(item.time, now: ref.watch(nowProvider)()),
      color: alarm
          ? d.destructiveText
          : incoming
          ? d.goldText
          : null,
      faded: faded,
      hide: hide,
      onTap: () => openActivity(context, item),
    );
  }
}

class _Seat extends StatelessWidget {
  const _Seat({required this.icon, required this.color, this.fill});

  final String icon;
  final Color color;
  final Color? fill;

  @override
  Widget build(BuildContext context) => Container(
    width: 38,
    height: 38,
    decoration: BoxDecoration(
      color: fill ?? context.desk.surfaceSunk,
      borderRadius: BorderRadius.circular(12),
    ),
    alignment: Alignment.center,
    child: DeskIcon(icon, color: color),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.lead,
    required this.title,
    required this.line,
    required this.hide,
    required this.onTap,
    this.signers = const [],
    this.amount,
    this.when = '',
    this.color,
    this.faded = false,
    this.asks = false,
  });

  final Widget lead;
  final String title;
  final String line;
  final List<String> signers;
  final String? amount;
  final String when;
  final Color? color;
  final bool faded;
  final bool asks;
  final bool hide;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final large = MediaQuery.textScalerOf(context).scale(10) > 13;
    final amount = this.amount;
    final figures = Column(
      crossAxisAlignment: large
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.end,
      children: [
        if (amount != null)
          Zec(
            amount: hide ? fixedPrivacyMask(length: 3) : amount,
            style: DesktopType.rowAmount,
            tickerStyle: DesktopType.rowTicker,
            color: faded ? d.muted : color ?? d.ink,
            tickerColor: faded ? d.muted : d.goldText,
            strike: faded,
          ),
        if (when.isNotEmpty)
          Text(when, style: DesktopType.body.copyWith(color: d.muted)),
      ],
    );
    return DeskHover(
      semanticsLabel: [
        title,
        if (line.isNotEmpty) line,
        if (amount != null)
          hide ? 'amount hidden' : '$amount $kZcashDefaultCurrencyTicker',
        if (when.isNotEmpty) when,
      ].join(', '),
      onTap: onTap,
      builder: (context, hover) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: hover ? d.window : null,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            lead,
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: DesktopType.bodyMedium.copyWith(
                      color: faded ? d.muted : color ?? d.ink,
                    ),
                  ),
                  if (line.isNotEmpty)
                    Text(
                      line,
                      maxLines: large ? 3 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: DesktopType.body.copyWith(color: d.muted),
                    ),
                  if (large) figures,
                ],
              ),
            ),
            if (signers.isNotEmpty && !large) ...[
              const SizedBox(width: 12),
              SignerStack(keys: signers),
            ],
            if (!large) ...[const SizedBox(width: 18), figures],
            if (asks) ...[
              const SizedBox(width: 14),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: d.goldGlow,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

List<ActivityItem> oneRowPerMove(List<ActivityItem> items) {
  final seen = <(rust.PastKind, BigInt?)>{};
  BigInt? when(rust.ProposalInfo p) =>
      p.createdAt == BigInt.zero ? p.settledTimeSecs : p.createdAt;
  return [
    for (final item in items)
      if (item is! PastPaymentActivity ||
          stayedTitle(item.past.kind) == null ||
          seen.add((item.past.kind, when(item.past.proposal))))
        item,
  ];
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
