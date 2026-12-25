import '../../core/formatting/joined.dart';

const kApproveAnyway = 'Approve anyway';
const kWarnOthers = 'Warn the others';
const kNotWithoutYou = 'It can\'t go ahead without your approval.';

String _count(int count) => switch (count) {
  1 => 'One',
  2 => 'Two',
  3 => 'Three',
  4 => 'Four',
  _ => '$count',
};

String moreApprovals(int left, {required String one, required String many}) =>
    left == 1
    ? 'One more approval $one.'
    : '${_count(left)} more approvals $many.';

List<String> whoCanStillApprove({
  required Iterable<String> members,
  required Iterable<String> approvals,
  required String proposer,
  required String? me,
}) => [
  for (final key in members)
    if (key != me && key != proposer && !approvals.contains(key)) key,
];

String callFirst(List<String> names, {required String proposer}) =>
    names.length > 3
    ? 'If this looks wrong, call the other signers before $proposer.'
    : 'If this looks wrong, call ${joinAnd(names)} before $proposer.';

String objectionNote({
  required int threshold,
  required Iterable<String> members,
  required Iterable<String> approvals,
  required String proposer,
  required String? me,
  required String Function(String key) nameOf,
  required String one,
  required String many,
  bool canGoWrong = true,
}) {
  final left = threshold - approvals.length;
  if (left <= 0) return '';
  final open = members.where((key) => !approvals.contains(key) && key != me);
  final others = whoCanStillApprove(
    members: members,
    approvals: approvals,
    proposer: proposer,
    me: me,
  );
  return [
    moreApprovals(left, one: one, many: many),
    if (open.length < left && me != null && !approvals.contains(me))
      kNotWithoutYou,
    if (canGoWrong && proposer != me && others.isNotEmpty)
      callFirst([
        for (final key in others) nameOf(key),
      ], proposer: nameOf(proposer)),
  ].join(' ');
}

String warnAbout(String what, {required String vaultName}) =>
    'Don\'t approve the $what in $vaultName until we\'ve talked. I didn\'t expect it.';
