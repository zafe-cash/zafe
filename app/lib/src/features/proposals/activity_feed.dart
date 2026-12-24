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
import '../home/home_parts.dart';

sealed class ActivityItem {
  const ActivityItem();

  DateTime? get time;
}

class ProposalActivity extends ActivityItem {
  const ProposalActivity(this.proposal);
  final rust.ProposalInfo proposal;

  @override
  DateTime? get time => proposal.createdAt == BigInt.zero
      ? null
      : DateTime.fromMillisecondsSinceEpoch(proposal.createdAt.toInt() * 1000);
}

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
  const SignerChangeActivity(this.change);
  final rust_members.MemberChangeInfo change;

  @override
  DateTime? get time => change.createdAt == BigInt.zero
      ? null
      : DateTime.fromMillisecondsSinceEpoch(change.createdAt.toInt() * 1000);
}

class PastChangeActivity extends ActivityItem {
  const PastChangeActivity(this.change);
  final PastChange change;

  @override
  DateTime? get time => change.at;
}

List<ActivityItem> withChanges(
  List<ActivityItem> items,
  List<rust_members.MemberChangeInfo> changes, {
  List<PastChange> past = const [],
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
    final row = SignerChangeActivity(change);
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
}) {
  final a = [for (final p in proposals) ProposalActivity(p)];
  final b = [for (final r in received) ReceivedActivity(r)];
  final out = <ActivityItem>[];
  var i = 0, j = 0;
  while (i < a.length && j < b.length) {
    if (_key(a[i]) >= _key(b[j])) {
      out.add(a[i++]);
    } else {
      out.add(b[j++]);
    }
  }
  out
    ..addAll(a.skip(i))
    ..addAll(b.skip(j));
  for (final m in moves) {
    final at = out.indexWhere((x) => _key(x) < _key(m));
    at < 0 ? out.add(m) : out.insert(at, m);
  }
  return out;
}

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
    ReceivedActivity(:final received) => ReceivedRow(
      received: received,
      hideAmount: hideAmount,
      onTap: () => openReceived(context, received.txid),
    ),
    PolicyLapsedActivity(:final change) => StatusRow(
      title: 'Policy change not approved',
      detail: change.createdAt == BigInt.zero
          ? ''
          : momentOfSeconds(change.createdAt),
      icon: AppIcons.cross,
      onTap: () => context.push('/spending-policy/change/${change.id}'),
    ),
    SignerChangeActivity(:final change) => StatusRow(
      title: endedTitle(change),
      detail: change.createdAt == BigInt.zero
          ? ''
          : momentOfSeconds(change.createdAt),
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
