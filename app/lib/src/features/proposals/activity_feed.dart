import 'package:flutter/widgets.dart';

import '../../core/layout/detail_pane.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/mobile/mobile_list_row.dart';
import '../../providers/member_changes_provider.dart' show PastChange;
import '../../rust/api/members.dart' as rust_members;
import '../../rust/api/vault_log.dart' as rust;
import '../signers/change_model.dart' show changeEnded, endedTitle;
import '../../rust/api/vault_ops.dart' as rust;
import '../received/received_row.dart';
import 'package:go_router/go_router.dart';

import '../../core/formatting/chain_day.dart';
import '../../core/storage/member_names.dart';
import '../../providers/sent_before_provider.dart';
import '../home/home_model.dart' show recentTime, recentTitle;
import '../home/home_parts.dart';
import 'past_words.dart';

sealed class ActivityItem {
  const ActivityItem();

  DateTime? get time;
}

class ProposalActivity extends ActivityItem {
  const ProposalActivity(this.proposal);
  final rust.ProposalInfo proposal;

  @override
  DateTime? get time => _momentOf(recentTime(proposal));
}

class PastPaymentActivity extends ActivityItem {
  const PastPaymentActivity(this.past);
  final rust.PastPayment past;

  @override
  DateTime? get time => _momentOf(recentTime(past.proposal));
}

class UnloggedActivity extends ActivityItem {
  const UnloggedActivity(this.spend, {this.clock});
  final rust.UnloggedSpend spend;
  final ChainClock? clock;

  @override
  DateTime? get time => spend.blockTimeSecs > 0
      ? _momentOf(BigInt.from(spend.blockTimeSecs))
      : clock?.at(spend.minedHeight);
}

DateTime? _momentOf(BigInt? seconds) => seconds == null
    ? null
    : DateTime.fromMillisecondsSinceEpoch(seconds.toInt() * 1000);

class ReceivedActivity extends ActivityItem {
  const ReceivedActivity(this.received);
  final rust.ReceivedInfo received;

  bool get pending => received.minedHeight == 0;

  @override
  DateTime? get time => received.blockTimeSecs == 0
      ? null
      : DateTime.fromMillisecondsSinceEpoch(received.blockTimeSecs * 1000);
}

class RelayMovedActivity extends ActivityItem {
  const RelayMovedActivity({required this.vaultName, required this.record});
  final String vaultName;
  final rust.RelayMoveRecord record;

  String get label => '$vaultName moved to ${record.host}';

  @override
  DateTime? get time => record.at == BigInt.zero
      ? null
      : DateTime.fromMillisecondsSinceEpoch(record.at.toInt() * 1000);
}

class PolicyLapsedActivity extends ActivityItem {
  const PolicyLapsedActivity(this.change);
  final rust.PolicyChangeInfo change;

  @override
  DateTime? get time => change.createdAt == BigInt.zero
      ? null
      : DateTime.fromMillisecondsSinceEpoch(change.createdAt.toInt() * 1000);
}

class SignerChangeActivity extends ActivityItem {
  const SignerChangeActivity(this.change, {this.clock});
  final rust_members.MemberChangeInfo change;
  final ChainClock? clock;

  @override
  DateTime? get time => switch ((clock, change.doneAtHeight)) {
    (final clock?, final at?) => clock.at(at),
    _ when change.createdAt == BigInt.zero => null,
    _ => DateTime.fromMillisecondsSinceEpoch(change.createdAt.toInt() * 1000),
  };
}

class PastChangeActivity extends ActivityItem {
  const PastChangeActivity(this.change);
  final PastChange change;

  @override
  DateTime? get time => change.at;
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

List<ActivityItem> withChanges(
  List<ActivityItem> items,
  List<rust_members.MemberChangeInfo> changes, {
  List<PastChange> past = const [],
  ChainClock? clock,
}) {
  final out = [...items];
  for (final change in past) {
    final row = PastChangeActivity(change);
    final at = out.indexWhere((x) => _key(x) < _key(row));
    at < 0 ? out.add(row) : out.insert(at, row);
  }
  for (final change in changes) {
    final ended =
        changeEnded(change) ||
        change.stage == rust_members.MemberChangeStage.done;
    if (!ended) continue;
    final row = SignerChangeActivity(change, clock: clock);
    final at = out.indexWhere((x) => _key(x) < _key(row));
    at < 0 ? out.add(row) : out.insert(at, row);
  }
  return out;
}

List<ActivityItem> withLapsed(
  List<ActivityItem> items,
  rust.PolicyInfo? policy,
) {
  if (policy == null) return items;
  final out = [...items];
  for (final change in policy.changes) {
    if (!change.lapsed) continue;
    final row = PolicyLapsedActivity(change);
    final at = out.indexWhere((x) => _key(x) < _key(row));
    at < 0 ? out.add(row) : out.insert(at, row);
  }
  return out;
}

int _key(ActivityItem item) {
  if (item is ReceivedActivity && item.pending) return 1 << 62;
  return item.time?.millisecondsSinceEpoch ?? -1;
}

List<ActivityItem> mergeActivity(
  List<rust.ProposalInfo> proposals,
  List<rust.ReceivedInfo> received, {
  List<RelayMovedActivity> moves = const [],
  List<ActivityItem> before = const [],
}) {
  final all = <ActivityItem>[
    for (final p in proposals) ProposalActivity(p),
    ...before,
    for (final r in received) ReceivedActivity(r),
    ...moves,
  ];
  final order = [for (var i = 0; i < all.length; i++) i]
    ..sort((a, b) {
      final newest = _key(all[b]).compareTo(_key(all[a]));
      return newest == 0 ? a.compareTo(b) : newest;
    });
  return [for (final i in order) all[i]];
}

List<ActivityItem> activityBefore(
  SentBeforeState before,
  List<rust.ProposalInfo> proposals, {
  ChainClock? clock,
}) {
  final shown = {for (final p in proposals) p.id};
  return [
    for (final past in before.payments)
      if (!shown.contains(past.proposal.id)) PastPaymentActivity(past),
    for (final spend in before.unlogged)
      if (!shown.contains(spend.txid)) UnloggedActivity(spend, clock: clock),
  ];
}

const kLimitNotApproved = 'Limit change not approved';

String activityTitle(
  ActivityItem item, {
  required String? me,
  required SignerNames names,
  ChainClock? clock,
}) => switch (item) {
  ProposalActivity(:final proposal) => recentTitle(
    proposal,
    me: me,
    names: names,
    clock: clock,
  ),
  PastPaymentActivity(:final past) => pastTitle(past, me: me, names: names),
  UnloggedActivity(:final spend) =>
    spend.isUnapproved ? kLeftWithoutApproval : 'Sent',
  ReceivedActivity() => 'Received',
  PolicyLapsedActivity() => kLimitNotApproved,
  SignerChangeActivity(:final change) => endedTitle(change),
  PastChangeActivity() => 'Signers changed',
  RelayMovedActivity(:final label) => label,
};

void openActivity(BuildContext context, ActivityItem item) => switch (item) {
  ProposalActivity(:final proposal) => openProposal(context, proposal.id),
  PastPaymentActivity(:final past) => openProposal(context, past.proposal.id),
  UnloggedActivity(:final spend) => openLeft(context, spend),
  ReceivedActivity(:final received) => openReceived(context, received.txid),
  PolicyLapsedActivity(:final change) => context.push(
    '/spending-policy/change/${change.id}',
  ),
  SignerChangeActivity(:final change) => context.push(
    '/signers/change/${change.id}',
  ),
  PastChangeActivity() => context.push('/signers'),
  RelayMovedActivity() => context.go('/activity'),
};

class ActivityRow extends StatelessWidget {
  const ActivityRow({super.key, required this.item, this.hideAmount = false});
  final ActivityItem item;
  final bool hideAmount;

  @override
  Widget build(BuildContext context) => switch (item) {
    ProposalActivity(:final proposal) => PaymentRow(
      proposal: proposal,
      hideAmount: hideAmount,
    ),
    PastPaymentActivity(:final past) => PastPaymentRow(
      past: past,
      hideAmount: hideAmount,
    ),
    final UnloggedActivity left => StatusRow(
      title: left.spend.isUnapproved ? kLeftWithoutApproval : 'Sent',
      detail: [
        if (!left.spend.isUnapproved) kBeforeSignerChange,
        if (left.time case final at?) momentOf(at),
      ].join('\n'),
      icon: left.spend.isUnapproved ? AppIcons.warning : AppIcons.checkCircle,
      amount: rowAmount(left.spend.leftZat, hide: hideAmount),
      onTap: () => openLeft(context, left.spend),
    ),
    ReceivedActivity(:final received) => ReceivedRow(
      received: received,
      hideAmount: hideAmount,
      onTap: () => openReceived(context, received.txid),
    ),
    PolicyLapsedActivity(:final change) => StatusRow(
      title: kLimitNotApproved,
      detail: change.createdAt == BigInt.zero
          ? ''
          : momentOfSeconds(change.createdAt),
      icon: AppIcons.cross,
      onTap: () => context.push('/spending-policy/change/${change.id}'),
    ),
    SignerChangeActivity(:final change, :final time) => StatusRow(
      title: endedTitle(change),
      detail: time == null ? '' : momentOf(time),
      icon: change.stage == rust_members.MemberChangeStage.done
          ? AppIcons.users
          : AppIcons.cross,
      onTap: () => context.push('/signers/change/${change.id}'),
    ),
    PastChangeActivity(:final change) => StatusRow(
      title: 'Signers changed',
      detail: change.text.isEmpty
          ? momentOf(change.at)
          : '${change.text} · ${momentOf(change.at)}',
      icon: AppIcons.users,
      onTap: () => context.push('/signers'),
    ),
    final RelayMovedActivity moved => MobileListRow(
      leading: const AppIcon(AppIcons.endpoint, size: 20),
      label: moved.label,
      minRowHeight: 56,
    ),
  };
}
