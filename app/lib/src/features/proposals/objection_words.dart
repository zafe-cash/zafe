import '../../core/formatting/joined.dart';

const kApproveAnyway = 'Approve anyway';
const kWarnOthers = 'Warn the others';
const kDecline = 'Decline';
const kDeclined = 'Declined';
const kDeclineStopsNothing = 'Declining only tells the others.';
const kNotDeclined = 'You already approved this, so it isn\'t declined.';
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
  required Iterable<String> declined,
  required String proposer,
  required String? me,
}) => [
  for (final key in members)
    if (key != me &&
        key != proposer &&
        !approvals.contains(key) &&
        !declined.contains(key))
      key,
];

String callFirst(List<String> names, {required String proposer}) =>
    names.length > 3
    ? 'If this looks wrong, call the other signers before $proposer.'
    : 'If this looks wrong, call ${joinAnd(names)} before $proposer.';

bool _needsMe({
  required int threshold,
  required Iterable<String> members,
  required Iterable<String> approvals,
  required String? me,
}) =>
    me != null &&
    !approvals.contains(me) &&
    members.where((key) => key != me).length < threshold;

typedef DeclinedWords = ({String title, String body, bool byOthers});

DeclinedWords? declinedWords({
  required int threshold,
  required Iterable<String> members,
  required Iterable<String> approvals,
  required Iterable<String> declined,
  required String? me,
  required String Function(String key) nameOf,
  required bool canApprove,
}) {
  if (declined.isEmpty) return null;
  final others = [
    for (final key in declined)
      if (key != me) nameOf(key),
  ];
  final mine = declined.contains(me);
  return (
    title: others.isEmpty
        ? 'You declined'
        : 'Declined by ${joinAnd([...others, if (mine) 'you'])}',
    body: canApprove && !mine
        ? 'Ask why before you approve.'
        : _needsMe(
            threshold: threshold,
            members: members,
            approvals: approvals,
            me: me,
          )
        ? kNotWithoutYou
        : '$threshold of ${members.length} can still approve it.',
    byOthers: others.isNotEmpty,
  );
}

typedef SayNoWords = ({String title, String? body});

SayNoWords? sayNoWords({
  required int threshold,
  required Iterable<String> members,
  required Iterable<String> approvals,
  required String proposer,
  required String? me,
  required String Function(String key) nameOf,
  Iterable<String> declined = const [],
  bool canDecline = false,
  required String one,
  required String many,
  bool canGoWrong = true,
}) {
  final left = threshold - approvals.length;
  if (left <= 0) return null;
  final others = whoCanStillApprove(
    members: members,
    approvals: approvals,
    declined: declined,
    proposer: proposer,
    me: me,
  );
  final needsMe = _needsMe(
    threshold: threshold,
    members: members,
    approvals: approvals,
    me: me,
  );
  final rest = [
    if (needsMe) kNotWithoutYou,
    if (canGoWrong && proposer != me && others.isNotEmpty)
      callFirst([
        for (final key in others) nameOf(key),
      ], proposer: nameOf(proposer)),
    if (canDecline && !needsMe) kDeclineStopsNothing,
  ];
  return (
    title: moreApprovals(left, one: one, many: many),
    body: rest.isEmpty ? null : rest.join(' '),
  );
}

String warnAbout(String what, {required String vaultName}) =>
    'Don\'t approve the $what in $vaultName until we\'ve talked. I didn\'t expect it.';
