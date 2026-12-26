import '../../core/formatting/payee_key.dart';
import '../../core/formatting/quoted_message.dart';
import '../../notifications/actionable.dart' show isDeclinedBy;
import '../../core/config/network_config.dart';
import '../../core/errors/sync_failure.dart'
    show backUpNeedsHistory, isHistoryDamaged;
import '../../core/formatting/chain_day.dart';
import '../../core/formatting/member_label.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/privacy/amount_display.dart';
import '../../core/security/desktop_secrets.dart' show thisDevice;
import '../../core/storage/member_names.dart';
import '../../core/widgets/app_icon.dart';
import '../../rust/api/members.dart'
    show LateCoinsInfo, MemberChangeInfo, MemberChangeStage;
import '../../rust/api/vault_ops.dart' as rust;
import '../payments/payment_page_model.dart';
import '../policy/policy_words.dart';
import '../proposals/proposal_status.dart' show blocksIn;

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

String? heldLine(
  rust.Balance? balance,
  List<rust.ProposalInfo> payments, {
  bool isMoving = false,
}) {
  if (balance == null || balance.heldZat <= BigInt.zero) return null;
  String amount(BigInt zat) => ZecAmount.fromZatoshi(zat).activity.amountText;
  if (isMoving) return '${amount(balance.heldZat)} moves to the new address.';
  final holding = [
    for (final p in payments)
      if (_canHold(p.stage) && p.holdsZat > BigInt.zero) p,
  ];
  final only = holding.length == 1 && holding.single.holdsZat == balance.heldZat
      ? holding.single
      : null;
  final by = only == null || only.payments.isEmpty
      ? 'Payments tie up'
      : 'The ${zecText(only.totalZat)} payment ties up';
  return '${amount(balance.spendableZat)} to spend now. $by ${amount(balance.heldZat)}. What\'s left over comes back.';
}

bool _canHold(rust.ProposalStage stage) => switch (stage) {
  rust.ProposalStage.open ||
  rust.ProposalStage.waiting ||
  rust.ProposalStage.approved ||
  rust.ProposalStage.cancelling => true,
  _ => false,
};

String payeeLine(rust.ProposalInfo p) {
  if (p.payments.isEmpty) return 'Back to the vault';
  if (p.payments.length > 1) return 'To ${p.payments.length} recipients';
  final payment = p.payments.first;
  return withMessage('To ${compactAddress(payment.address)}', payment.memo);
}

String? memoBefore(rust.ProposalInfo p, List<rust.ProposalInfo> items) {
  final at = recentTime(p);
  if (at == null ||
      p.payments.length != 1 ||
      quotedMessage(p.payments.first.memo) != null) {
    return null;
  }
  final address = p.payments.first.address;
  final earlier = [
    for (final x in items)
      if (x.stage == rust.ProposalStage.sent &&
          x.payments.length == 1 &&
          isSamePayee(x.payments.first.address, address) &&
          quotedMessage(x.payments.first.memo) != null)
        if (recentTime(x) case final sent? when sent < at)
          (sent, x.payments.first.memo),
  ]..sort((a, b) => b.$1.compareTo(a.$1));
  return earlier.firstOrNull?.$2;
}

String rowLabel(rust.ProposalInfo p, {String? before}) {
  if (p.payments.isEmpty) return 'Back to the vault';
  if (p.payments.length > 1) return '${p.payments.length} recipients';
  return [
    payeeLine(p),
    if (quotedMessage(before) case final said?) '$said before',
  ].join(' · ');
}

bool needsMe(rust.ProposalInfo p, ChainClock? clock, {bool isMoving = false}) =>
    !pastExpiry(p, clock) &&
    ((p.stage == rust.ProposalStage.open &&
            p.myVote == rust.MyVote.none &&
            !(p.proposedAgain?.iApproved ?? false) &&
            !isMoving) ||
        p.stage == rust.ProposalStage.approved);

String askWho(
  rust.ProposalInfo p, {
  required String? me,
  required SignerNames names,
}) {
  if (p.stage == rust.ProposalStage.approved) return 'Approved, not sent yet';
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
        'Any signer can send it now. After ${clock.day(p.expiryHeight)} it can\'t go out.',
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
  String? me,
  bool isMoving = false,
}) {
  final items = <ProgressItem>[];
  for (final p in proposals) {
    if (pastExpiry(p, clock)) continue;
    final isOld = p.isAtTheOldAddress;
    if (isOld && p.stage == rust.ProposalStage.open) continue;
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
      case rust.ProposalStage.open when isMoving:
        items.add(
          ProgressItem(
            key: 'p:${p.id}',
            title: kNotWhileMoving,
            detail: label,
            amountZat: p.payments.isEmpty ? null : p.totalZat,
            proposalId: p.id,
          ),
        );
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
              if (by.isNotEmpty && out.isNotEmpty) 'By $by, would go out $out',
            ].join('\n'),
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
                ? '$label\nCan still go out'
                : '$label\nCan still go out $out',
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
      if (!changeOpen(change) ||
          !change.approvedByMe && !isDeclinedBy(me, change.declined)) {
        continue;
      }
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
      if (changeOpen(change) &&
          !change.approvedByMe &&
          !isDeclinedBy(me, change.declined))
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
  if (p.isAtTheOldAddress && p.stage == rust.ProposalStage.open) {
    return 'Not approved';
  }
  if (pastExpiry(p, clock)) return kCantTellTitle;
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
    rust.ProposalStage.cantTellYet => kCantTellTitle,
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

String recentDetail(rust.ProposalInfo p, {String? before}) {
  final at = recentTime(p);
  return [
    rowLabel(p, before: before),
    if (at != null) momentOfSeconds(at),
  ].join('\n');
}

String heldUntil(rust.StillHeld held, ChainClock clock, {required bool hide}) =>
    '${amountWithTicker(ZecAmount.fromZatoshi(held.amountZat).receipt.amountText, hide: hide)}, '
    'back in ${blocksIn(clock.height, held.untilHeight)}';

bool _bringsHome(rust.ProposalInfo p, LateCoinsInfo late) =>
    p.id == late.movePayment ||
    late.movePayment == null &&
        p.payments.isEmpty &&
        !p.isAtTheOldAddress &&
        p.holdsZat == late.amountZat &&
        switch (p.stage) {
          rust.ProposalStage.open ||
          rust.ProposalStage.waiting ||
          rust.ProposalStage.approved ||
          rust.ProposalStage.sending => true,
          _ => false,
        };

List<LateCoinsInfo> lateWithoutMove(
  List<LateCoinsInfo> late,
  List<rust.ProposalInfo> proposals,
) => [
  for (final l in late)
    if (!proposals.any((p) => _bringsHome(p, l))) l,
];

bool inRecent(rust.ProposalInfo p, ChainClock? clock) {
  if (p.isAtTheOldAddress && p.stage == rust.ProposalStage.open) return true;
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

const kNoConnection = 'No connection';
const kNoNewPayments = 'No new payments until the vault has moved';
const kBackUpTitle = 'Back up this vault';
const kAtNewAddress = 'At the new address';
const kMovingAddress = 'Moving to the new address';
const kNotWhileMoving = 'Can\'t be approved now';

typedef MovedMoney = ({BigInt zat, String label, int threshold, int members});

MovedMoney? movedMoney(MemberChangeInfo? change, rust.Balance? balance) {
  if (change == null || change.movingZat <= BigInt.zero) return null;
  final isDone = change.stage == MemberChangeStage.done;
  if (!isDone && balance?.totalZat != BigInt.zero) return null;
  return (
    zat: change.movingZat,
    label: isDone ? kAtNewAddress : kMovingAddress,
    threshold: change.newThreshold,
    members: change.newMembers,
  );
}

const kVaultBalance = 'Vault balance';
const kReceiveFirst = 'Receive your first $kZcashDefaultCurrencyTicker';
const kUpdateZafe = 'Update Zafe';
const kUpdateZafeBody =
    'Other signers use a newer version. Some vault activity '
    'only shows after you update.';

String backUpBody(Object? historyError) => isHistoryDamaged(historyError)
    ? backUpNeedsHistory
    : 'It holds money, and your key lives only on $thisDevice';

String offlineBody(
  DateTime? syncedAt, {
  required bool canCancel,
  bool waitsForZcashServer = false,
  String? stillGoesOut,
}) => [
  if (syncedAt != null)
    'Shown as of ${momentOf(syncedAt)}.'
  else if (waitsForZcashServer)
    'The balance shows once it answers.',
  canCancel
      ? 'Nothing can be approved.'
      : 'Nothing can be approved or cancelled.',
  ?stillGoesOut,
].join(' ');

String? stillGoesOut(
  List<rust.ProposalInfo> payments, {
  required ChainClock? clock,
  required List<String> others,
  required bool hide,
}) {
  if (clock == null) return null;
  final waiting = [
    for (final p in payments)
      if (p.stage == rust.ProposalStage.waiting && !p.isAtTheOldAddress)
        if (p.sendsAtHeight case final at? when clock.at(at).isAfter(clock.now))
          (p, at),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  if (waiting.isEmpty) return null;
  final (first, at) = waiting.first;
  final day = clock.day(at);
  final what = switch ((waiting.length, hide)) {
    (1, true) => 'A payment still goes out $day.',
    (1, false) => '${zecText(first.totalZat)} still goes out $day.',
    (final many, _) => '$many payments still go out, the first $day.',
  };
  final canStop =
      others.isNotEmpty && waiting.every((w) => w.$1.oneMemberCancels);
  return canStop
      ? '$what To stop ${waiting.length == 1 ? 'it' : 'them'}, ask ${nameSome(others)}.'
      : what;
}
