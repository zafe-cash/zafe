import '../../core/config/network_config.dart';
import '../../core/formatting/chain_day.dart';
import '../../core/formatting/member_label.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/storage/member_names.dart';
import '../../core/widgets/app_icon.dart';
import '../../rust/api/vault_ops.dart' as rust;
import '../payments/payment_page_model.dart';
import '../policy/policy_words.dart';

class ProgressItem {
  const ProgressItem({
    required this.key,
    required this.title,
    required this.detail,
    this.ring,
    this.icon = AppIcons.time,
    this.amountZat,
    this.proposalId,
    this.route,
  });
  final String? route;

  final String key;
  final String title;
  final String detail;
  final double? ring;
  final String icon;
  final BigInt? amountZat;
  final String? proposalId;

  bool get isPolicy => proposalId == null;
}

class PolicyAsk {
  const PolicyAsk({
    required this.change,
    required this.who,
    required this.detail,
  });
  final rust.PolicyChangeInfo change;
  final String who;
  final String detail;
}

class HomeNotice {
  const HomeNotice({
    required this.title,
    required this.body,
    required this.proposalId,
  });
  final String title;
  final String body;
  final String proposalId;
}

bool _holds(rust.ProposalInfo p) =>
    p.holdsZat > BigInt.zero &&
    (p.stage == rust.ProposalStage.open ||
        p.stage == rust.ProposalStage.waiting ||
        p.stage == rust.ProposalStage.approved ||
        p.stage == rust.ProposalStage.cancelling);

String? heldLine(
  rust.Balance? balance,
  List<rust.ProposalInfo> proposals, {
  required ChainClock? clock,
  required String? me,
}) {
  if (balance == null || balance.heldZat <= BigInt.zero) return null;
  String zec(BigInt zat) => ZecAmount.fromZatoshi(zat).activity.amountText;
  final lead = 'Only ${zec(balance.spendableZat)} free';
  final holders = [
    for (final p in proposals)
      if (_holds(p) && !p.isAtTheOldAddress) p,
  ];
  if (clock == null) return lead;
  if (holders.isEmpty) return '$lead${_freeing(proposals, clock)}';
  final mineOnly = holders.every(
    (p) =>
        p.stage == rust.ProposalStage.open &&
        p.isMine &&
        p.approvals.length == 1 &&
        p.approvals.single == me,
  );
  if (mineOnly) return '$lead while your payment waits';
  var until = 0;
  for (final p in holders) {
    final at = p.sendsAtHeight;
    final end = at != null && !clock.reached(at) ? at : p.expiryHeight;
    if (end > until) until = end;
  }
  return until == 0 ? lead : '$lead until ${clock.day(until)}';
}

const _settledDepth = 30;

String _freeing(List<rust.ProposalInfo> proposals, ChainClock clock) {
  var left = 0;
  for (final p in proposals) {
    final settled = p.settledHeight;
    if (settled == null || p.stage == rust.ProposalStage.sent) continue;
    final blocks = settled + _settledDepth - clock.height;
    if (blocks > left) left = blocks;
  }
  if (left == 0) return '';
  final minutes = (left * kBlockSeconds / 60).ceil();
  return ' for about $minutes min';
}

String payeeLine(rust.ProposalInfo p) {
  if (p.payments.isEmpty) return 'Back to the vault';
  if (p.payments.length > 1) return 'To ${p.payments.length} recipients';
  final payment = p.payments.first;
  final to = 'To ${rowAddress(payment.address)}';
  return payment.memo.isEmpty ? to : '$to · "${payment.memo}"';
}

String rowLabel(rust.ProposalInfo p) {
  if (p.payments.isEmpty) return 'Back to the vault';
  if (p.payments.length > 1) return '${p.payments.length} recipients';
  final payment = p.payments.first;
  return payment.memo.isNotEmpty
      ? payment.memo
      : 'To ${rowAddress(payment.address)}';
}

bool needsMe(rust.ProposalInfo p, ChainClock? clock) =>
    !pastExpiry(p, clock) &&
    ((p.stage == rust.ProposalStage.open && p.myVote == rust.MyVote.none) ||
        p.stage == rust.ProposalStage.approved);

String askWho(
  rust.ProposalInfo p, {
  required String? me,
  required SignerNames names,
}) {
  if (p.stage == rust.ProposalStage.approved) return 'Ready to send';
  if (p.author == me) {
    return p.payments.isEmpty
        ? 'You proposed moving funds'
        : 'You proposed sending';
  }
  final who = memberLabel(p.author, me: me, names: names);
  return p.payments.isEmpty ? '$who asks to move funds' : '$who asks to send';
}

String askDetail(rust.ProposalInfo p, ChainClock? clock) {
  final lines = <String>[];
  if (p.stage == rust.ProposalStage.approved) {
    if (clock != null && p.expiryHeight > 0) {
      lines.insert(
        0,
        'Any signer can send it before ${clock.day(p.expiryHeight)}',
      );
    }
  } else if (paymentWaits(p)) {
    final at = p.sendsAtHeight;
    lines.insert(
      0,
      clock == null || at == null
          ? 'Waits before it goes out'
          : 'Waits until ${clock.day(at)}',
    );
  }
  lines.add(payeeLine(p));
  return lines.join('\n');
}

ProgressItem? _oldProgress(rust.ProposalInfo p) {
  final (title, icon) = switch (p.stage) {
    rust.ProposalStage.open => ('Can\'t be approved any more', AppIcons.time),
    rust.ProposalStage.approved => ('Not sent yet', AppIcons.plane),
    _ => (null, ''),
  };
  return title == null
      ? null
      : ProgressItem(
          key: 'p:${p.id}',
          title: title,
          detail: '${rowLabel(p)} · $kFromOldAddress',
          icon: icon,
          amountZat: p.payments.isEmpty ? null : p.totalZat,
          proposalId: p.id,
        );
}

const kFromOldAddress = 'from the old address';

List<ProgressItem> inProgress(
  List<rust.ProposalInfo> proposals, {
  required ChainClock? clock,
  rust.PolicyInfo? policy,
}) {
  final items = <ProgressItem>[];
  for (final p in proposals) {
    if (pastExpiry(p, clock)) continue;
    final isOld = p.isAtTheOldAddress;
    if (isOld) {
      if (_oldProgress(p) case final item?) {
        items.add(item);
        continue;
      }
    }
    final label = isOld ? '${rowLabel(p)} · $kFromOldAddress' : rowLabel(p);
    final out = clock == null || p.sendsAtHeight == null
        ? ''
        : clock.day(p.sendsAtHeight!);
    switch (p.stage) {
      case rust.ProposalStage.open when p.myVote != rust.MyVote.none:
        final missing = p.threshold - p.approvals.length;
        final by = clock == null || p.approveByHeight == null
            ? ''
            : clock.day(p.approveByHeight!);
        items.add(
          ProgressItem(
            key: 'p:${p.id}',
            title: 'Needs $missing more approval${missing == 1 ? '' : 's'}',
            detail: [
              label,
              if (by.isNotEmpty && out.isNotEmpty) 'by $by, would go out $out',
            ].join(' · '),
            ring: clock == null || p.approveByHeight == null
                ? null
                : clock.share(clock.heightAt(p.createdAt), p.approveByHeight!),
            icon: AppIcons.users,
            amountZat: p.payments.isEmpty ? null : p.totalZat,
            proposalId: p.id,
          ),
        );
      case rust.ProposalStage.waiting:
        items.add(
          ProgressItem(
            key: 'p:${p.id}',
            title: out.isEmpty ? 'Waiting to go out' : 'Goes out $out',
            detail: label,
            ring: clock == null || p.sendsAtHeight == null
                ? 0
                : clock.share(clock.heightAt(p.createdAt), p.sendsAtHeight!),
            amountZat: p.payments.isEmpty ? null : p.totalZat,
            proposalId: p.id,
          ),
        );
      case rust.ProposalStage.cancelling:
        items.add(
          ProgressItem(
            key: 'p:${p.id}',
            title: 'Cancelling',
            detail: p.approvals.length < p.threshold
                ? label
                : out.isEmpty
                ? '$label · can still go out'
                : '$label · can still go out $out',
            icon: AppIcons.renew,
            amountZat: p.payments.isEmpty ? null : p.totalZat,
            proposalId: p.id,
          ),
        );
      case rust.ProposalStage.sending:
        items.add(
          ProgressItem(
            key: 'p:${p.id}',
            title: 'Sending',
            detail: label,
            icon: AppIcons.plane,
            amountZat: p.payments.isEmpty ? null : p.totalZat,
            proposalId: p.id,
          ),
        );
      default:
        break;
    }
  }
  if (policy != null) {
    final nextHeight = policy.nextHeight;
    if (nextHeight != null) {
      items.add(
        ProgressItem(
          key: 'policy:next',
          title: clock == null
              ? 'Limit changes soon'
              : 'Limit changes ${clock.day(nextHeight)}',
          detail: changeSummary(policy.now, policy.next),
          ring: 0,
        ),
      );
    }
    for (final change in policy.changes) {
      if (!changeOpen(change) || !change.approvedByMe) continue;
      items.add(
        ProgressItem(
          key: 'policy:${change.id}',
          title: 'Limit change needs approval',
          detail: changeSummary(policy.now, change.policy),
          icon: AppIcons.users,
        ),
      );
    }
  }
  return items;
}

List<PolicyAsk> policyAsks(
  rust.PolicyInfo? policy, {
  required String? me,
  required SignerNames names,
}) => [
  if (policy != null)
    for (final change in policy.changes)
      if (changeOpen(change) && !change.approvedByMe)
        PolicyAsk(
          change: change,
          who:
              '${memberLabel(change.author, me: me, names: names)} asks to ${change.policy == null ? 'turn off' : 'change'} the limit',
          detail: policy.nextHeight != null && change.policy == policy.now
              ? 'Keep ${policyShort(policy.now)}, stopping the change'
              : changeSummary(policy.now, change.policy),
        ),
];

List<HomeNotice> cancelNotices(
  List<rust.ProposalInfo> proposals, {
  required String? me,
  required SignerNames names,
  required Set<String> seen,
}) => [
  for (final p in proposals)
    if (p.stage == rust.ProposalStage.cancelled &&
        p.isMine &&
        p.canceller != null &&
        p.canceller != me &&
        !seen.contains(p.id))
      HomeNotice(
        title:
            '${memberLabel(p.canceller!, me: me, names: names)} cancelled your payment',
        body: p.payments.isEmpty
            ? 'Back to the vault'
            : '${zecText(p.totalZat)} ${payeeLine(p).split(' · ').first.replaceFirst('To', 'to')}',
        proposalId: p.id,
      ),
];

String recentTitle(
  rust.ProposalInfo p, {
  required String? me,
  required SignerNames names,
  ChainClock? clock,
}) {
  if (pastExpiry(p, clock)) return 'Expired';
  return switch (p.stage) {
    rust.ProposalStage.sent => p.sentAnyway ? 'Sent anyway' : 'Sent',
    rust.ProposalStage.sending => 'Sending',
    rust.ProposalStage.cancelled =>
      p.canceller == null
          ? 'Cancelled'
          : p.canceller == me
          ? 'You cancelled'
          : 'Cancelled by ${memberLabel(p.canceller!, me: me, names: names)}',
    rust.ProposalStage.rejected => 'Declined',
    rust.ProposalStage.notApproved => 'Not approved',
    rust.ProposalStage.stopped => 'Taken back',
    rust.ProposalStage.lost => 'Not sent',
    rust.ProposalStage.expired => 'Expired',
    rust.ProposalStage.open => 'Proposed',
    rust.ProposalStage.waiting => 'Waiting',
    rust.ProposalStage.approved => 'Ready to send',
    rust.ProposalStage.cancelling => 'Cancelling',
  };
}

BigInt? recentTime(rust.ProposalInfo p) {
  final settled = p.settledTimeSecs;
  if (settled != null && settled > BigInt.zero) return settled;
  if (p.steps.isNotEmpty) return p.steps.last.at;
  return p.createdAt > BigInt.zero ? p.createdAt : null;
}

String recentDetail(rust.ProposalInfo p) {
  final at = recentTime(p);
  final hasMessage = p.payments.length == 1 && p.payments.first.memo.isNotEmpty;
  return [
    rowLabel(p),
    if (at != null) momentOfSeconds(at),
  ].join(hasMessage ? ' · ' : '\n');
}

bool inRecent(rust.ProposalInfo p, ChainClock? clock) {
  if (needsMe(p, clock)) return false;
  if (pastExpiry(p, clock)) return true;
  return switch (p.stage) {
    rust.ProposalStage.open ||
    rust.ProposalStage.waiting ||
    rust.ProposalStage.cancelling ||
    rust.ProposalStage.sending => false,
    _ => true,
  };
}

const kTicker = kZcashDefaultCurrencyTicker;
