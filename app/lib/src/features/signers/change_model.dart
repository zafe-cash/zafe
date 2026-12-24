import '../../core/formatting/chain_day.dart';
import '../../core/formatting/member_label.dart';
import '../../core/storage/member_names.dart';
import '../../core/widgets/app_icon.dart';
import '../../rust/api/members.dart' as rust;
import '../payments/payment_page_model.dart' show joinAnd, zecText;

enum ChangeAct {
  showInvite,
  compareWords,
  backUp,
  approve,
  follow,
  takeBack,
  callOff,
  putAway,
  removeVault,
}

class ChangeStep {
  const ChangeStep(this.title, {this.detail, this.done = false});
  final String title;
  final String? detail;
  final bool done;
}

class ChangeButton {
  const ChangeButton(this.act, this.label);
  final ChangeAct act;
  final String label;

  @override
  bool operator ==(Object other) =>
      other is ChangeButton && other.act == act && other.label == label;

  @override
  int get hashCode => Object.hash(act, label);

  @override
  String toString() => '${act.name} "$label"';
}

class ChangePageModel {
  const ChangePageModel({
    required this.headline,
    required this.sub,
    required this.stripTitle,
    this.stripBody,
    this.stripIcon = AppIcons.time,
    this.warnings = const [],
    this.note,
    this.steps = const [],
    this.primary,
    this.secondary,
  });

  final String headline;
  final String sub;
  final String stripTitle;
  final String? stripBody;
  final String stripIcon;
  final List<String> warnings;
  final String? note;
  final List<ChangeStep> steps;
  final ChangeButton? primary;
  final ChangeButton? secondary;
}

class ChangeInput {
  const ChangeInput({
    required this.change,
    required this.me,
    required this.names,
    required this.clock,
    this.vaultName = 'the vault',
  });

  final rust.MemberChangeInfo change;
  final String? me;
  final SignerNames names;
  final ChainClock? clock;
  final String vaultName;

  String who(String key) => memberLabel(key, me: me, names: names);
}

bool changeEnded(rust.MemberChangeInfo c) =>
    c.stage == rust.MemberChangeStage.takenBack ||
    c.stage == rust.MemberChangeStage.calledOff ||
    c.stage == rust.MemberChangeStage.lapsed;

bool changeLive(rust.MemberChangeInfo c) =>
    !c.isPutAway && c.stage != rust.MemberChangeStage.takenBack;

bool changeHoldsPayments(rust.MemberChangeInfo c) =>
    c.stage == rust.MemberChangeStage.approved ||
    c.stage == rust.MemberChangeStage.waiting ||
    c.stage == rust.MemberChangeStage.done;

bool changeWaitsForPhones(rust.MemberChangeInfo c) =>
    !c.isPutAway &&
    (c.action == rust.MemberChangeAction.waitForJoiners ||
        c.action == rust.MemberChangeAction.compareWords);

String movedLine(ChangeInput input) {
  final c = input.change;
  final where = c.movingZat == BigInt.zero
      ? 'The vault moved to its new address.'
      : '${zecText(c.movingZat)} moved to the new address.';
  if (c.action == rust.MemberChangeAction.left) return where;
  if (c.canFollow) return '$where Switch to keep paying.';
  final at = c.followsAtHeight == null || input.clock == null
      ? 'in a few minutes'
      : input.clock!.day(c.followsAtHeight!);
  return '$where This phone can switch $at.';
}

bool changeOpen(rust.MemberChangeInfo c) =>
    c.stage == rust.MemberChangeStage.waitingForJoiners ||
    c.stage == rust.MemberChangeStage.open ||
    c.stage == rust.MemberChangeStage.lapsed ||
    c.stage == rust.MemberChangeStage.calledOff;

List<rust.JoinerInfo> joinersToCompare(rust.MemberChangeInfo c) => [
  for (final j in c.joiners)
    if (j.member != null && j.words != null && !j.confirmedByMe) j,
];

String sizeLine(rust.MemberChangeInfo c) =>
    c.newThreshold == c.oldThreshold && c.newMembers == c.oldMembers
    ? 'Still ${c.newThreshold} of ${c.newMembers} to send'
    : '${c.newThreshold} of ${c.newMembers} to send, now ${c.oldThreshold} of ${c.oldMembers}';

String changeHeadline(ChangeInput input) {
  final c = input.change;
  final iLeave = c.leaving.contains(input.me);
  final leavers = [
    for (final k in c.leaving)
      if (k != input.me) input.who(k),
    if (iLeave) 'you',
  ];
  final named = [
    for (final j in c.joiners)
      if (j.member != null && input.names.nameOf(j.member!) != null)
        input.who(j.member!),
  ];
  final joining = c.joining;
  final allNamed = named.length == joining && c.joiners.length == joining;
  final joinerText = joining == 0
      ? ''
      : allNamed
      ? joinAnd(named)
      : joining == 1
      ? 'A new signer'
      : '$joining new signers';
  String cap(String text) =>
      text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
  if (joining == 1 && leavers.length == 1) {
    return '$joinerText replaces ${leavers.single}';
  }
  if (joining > 0 && leavers.isEmpty) {
    return '$joinerText ${joining == 1 ? 'joins' : 'join'}';
  }
  final leave = iLeave && leavers.length == 1
      ? 'You leave'
      : '${cap(joinAnd(leavers))} ${leavers.length == 1 ? 'leaves' : 'leave'}';
  if (joining == 0) return leave;
  final lower = allNamed
      ? joinerText
      : joinerText[0].toLowerCase() + joinerText.substring(1);
  return '$leave, $lower ${joining == 1 ? 'joins' : 'join'}';
}

String waitText(BigInt waitSecs) {
  final secs = waitSecs.toInt();
  if (secs <= 0) return 'at once';
  final hours = (secs / 3600).round();
  if (hours < 48) return 'about $hours hour${hours == 1 ? '' : 's'} later';
  final days = (secs / 86400).round();
  return 'about $days days later';
}

String _moves(ChangeInput input) {
  final c = input.change;
  final parts = [
    c.movingZat == BigInt.zero
        ? 'No money moves.'
        : '${zecText(c.movingZat)} moves ${waitText(c.waitSecs)}.',
    if (c.leftBehindZat > BigInt.zero && c.stuckIfApprovedZat == BigInt.zero)
      '${zecText(c.leftBehindZat)} stays at the old address. What is left there later takes a tap and ${c.oldThreshold} approvals to move.',
  ];
  return parts.join(' ');
}

String _approveBy(ChangeInput input) {
  final by = input.change.approveByHeight;
  if (by == null || input.clock == null) return '';
  return ' Approve by ${input.clock!.day(by)}.';
}

List<String> stayWarnings({
  required BigInt stuckZat,
  required bool lateCoinsCanFollow,
  required bool everyoneMustApprove,
}) => [
  if (stuckZat > BigInt.zero)
    '${zecText(stuckZat)} at the old address can\'t be moved by the signers who stay.',
  if (!lateCoinsCanFollow)
    'Money sent to the old address after this can\'t be moved.',
  if (everyoneMustApprove)
    'Every signer must approve every payment. One phone lost without a backup locks the vault.',
];

List<String> changeWarnings(ChangeInput input) {
  final c = input.change;
  if (c.stage == rust.MemberChangeStage.takenBack ||
      c.stage == rust.MemberChangeStage.done) {
    return const [];
  }
  return stayWarnings(
    stuckZat: c.blockers.isEmpty ? c.stuckIfApprovedZat : BigInt.zero,
    lateCoinsCanFollow: c.lateCoinsCanFollow,
    everyoneMustApprove: c.everyoneMustApprove,
  );
}

enum BlockerAct { openPayment, moveLate, combine, wait }

class BlockerLine {
  const BlockerLine(this.title, this.body, this.act);
  final String title;
  final String body;
  final BlockerAct act;
}

BlockerLine blockerLine(
  rust.MemberChangeBlocker b, {
  required ChainClock? clock,
  required int approvals,
}) {
  final amount = zecText(b.amountZat);
  final clear = b.clearAtHeight == null || clock == null
      ? ''
      : ' Clear ${clock.day(b.clearAtHeight!)}.';
  return switch (b.state) {
    rust.MemberChangeBlockerState.canGoOut => BlockerLine(
      'An approved $amount payment is in the way',
      'Cancel it, or wait until it is paid.',
      BlockerAct.openPayment,
    ),
    rust.MemberChangeBlockerState.beingCancelled => BlockerLine(
      'A $amount payment is being cancelled',
      'Nothing to do but wait.$clear',
      BlockerAct.openPayment,
    ),
    rust.MemberChangeBlockerState.settling => BlockerLine(
      'A $amount payment is settling',
      'Nothing to do but wait.$clear',
      BlockerAct.wait,
    ),
    rust.MemberChangeBlockerState.moveItFirst => BlockerLine(
      '$amount is still at an earlier address',
      'Move it here first.',
      BlockerAct.moveLate,
    ),
    rust.MemberChangeBlockerState.combineCoins => BlockerLine(
      'Too many coins to move at once',
      'Combine them first: $approvals approvals, no wait.',
      BlockerAct.combine,
    ),
  };
}

const kStallNote =
    'If a signer who is leaving keeps holding this up, remove that signer alone first.';

ChangePageModel changePage(ChangeInput input) {
  final c = input.change;
  final me = input.me;
  final iLeave = c.leaving.contains(me);
  final headline = changeHeadline(input);
  final sub = sizeLine(c);
  final k = c.oldThreshold;
  final n = c.oldMembers;
  final warnings = changeWarnings(input);
  final again =
      c.stage == rust.MemberChangeStage.lapsed ||
      c.stage == rust.MemberChangeStage.calledOff;
  final steps = [
    if (c.joining > 0)
      ChangeStep(
        'Compare safety words',
        done:
            joinersToCompare(c).isEmpty &&
            c.joiners.every((j) => j.confirmedByMe),
      ),
    if (!iLeave)
      ChangeStep(
        'Save your new backup',
        done: me != null && c.ready.contains(me),
      ),
    ChangeStep(
      'Approve',
      detail: again ? null : '${c.approvals.length} of $k approved',
      done: !again && me != null && c.approvals.contains(me),
    ),
  ];
  const putAway = ChangeButton(ChangeAct.putAway, 'Put away');
  final takeBack = c.canTakeBack
      ? const ChangeButton(ChangeAct.takeBack, 'Take back')
      : null;
  final day = c.movesAtHeight == null || input.clock == null
      ? null
      : input.clock!.day(c.movesAtHeight!);
  switch (c.stage) {
    case rust.MemberChangeStage.takenBack:
      return ChangePageModel(
        headline: headline,
        sub: sub,
        stripTitle: 'Taken back',
        stripBody: 'Nothing moved.',
        stripIcon: AppIcons.cross,
        secondary: c.isPutAway ? null : putAway,
      );
    case rust.MemberChangeStage.done:
      if (c.action == rust.MemberChangeAction.left) {
        return ChangePageModel(
          headline: 'You left ${input.vaultName}',
          sub: 'Your key still opens the old address. Keep your backup.',
          stripTitle: 'The vault moved',
          stripIcon: AppIcons.checkCircle,
          secondary: const ChangeButton(
            ChangeAct.removeVault,
            'Remove from this phone',
          ),
        );
      }
      final at = c.followsAtHeight == null || input.clock == null
          ? 'in a few minutes'
          : input.clock!.day(c.followsAtHeight!);
      return ChangePageModel(
        headline: headline,
        sub: sub,
        stripTitle: 'The vault moved',
        stripBody: c.canFollow
            ? 'It has a new address and new signers.'
            : 'This phone can switch $at.',
        stripIcon: AppIcons.checkCircle,
        primary: c.canFollow
            ? const ChangeButton(ChangeAct.follow, 'Switch to the new vault')
            : null,
      );
    case rust.MemberChangeStage.approved || rust.MemberChangeStage.waiting:
      return ChangePageModel(
        headline: headline,
        sub: sub,
        stripTitle: day == null
            ? 'Approved'
            : input.clock!.reached(c.movesAtHeight!)
            ? 'The vault is moving'
            : 'Vault moves $day',
        stripBody: iLeave
            ? 'After that you are no longer a signer.'
            : '${c.movingZat == BigInt.zero ? 'No money moves.' : '${zecText(c.movingZat)} moves.'} No new payments until it has.',
        stripIcon: AppIcons.time,
        warnings: warnings,
        secondary: ChangeButton(
          ChangeAct.callOff,
          'Cancel the change ($k of $n)',
        ),
      );
    case rust.MemberChangeStage.waitingForJoiners ||
        rust.MemberChangeStage.open ||
        rust.MemberChangeStage.lapsed ||
        rust.MemberChangeStage.calledOff:
      break;
  }
  final waiting = c.joiners
      .where((j) => j.state == rust.JoinerState.invited)
      .length;
  final blocked = c.blockers.isNotEmpty;
  final leaverNote = iLeave ? ' You would no longer be a signer.' : '';
  final String title;
  String? body;
  var icon = AppIcons.time;
  ChangeButton? primary;
  switch (c.action) {
    case rust.MemberChangeAction.waitForJoiners:
      title = waiting > 0
          ? 'Waiting for $waiting to join'
          : 'Waiting for the new signer\'s phone';
      body = waiting == 0
          ? 'Safety words show here once it is open in Zafe.'
          : c.proposer == me
          ? 'Send the invite only to them.'
          : '${input.who(c.proposer)} has the invite.';
      icon = AppIcons.user;
      if (waiting > 0 && c.proposer == me) {
        primary = const ChangeButton(ChangeAct.showInvite, 'Show invite');
      }
    case rust.MemberChangeAction.compareWords:
      title = 'Someone joined';
      body = 'Compare safety words to know who it is.';
      icon = AppIcons.user;
      primary = const ChangeButton(
        ChangeAct.compareWords,
        'Compare safety words',
      );
    case rust.MemberChangeAction.saveAndBackUp:
      title = 'Save your new backup';
      body = 'The vault gets new keys. This backup holds them.';
      icon = AppIcons.lock;
      primary = const ChangeButton(ChangeAct.backUp, 'Back up now');
    case rust.MemberChangeAction.approve:
      title = blocked
          ? 'Can\'t be approved yet'
          : 'Moves when $k of $n approve';
      body = blocked
          ? 'Clear what is in the way first.'
          : '${_moves(input)}${_approveBy(input)}$leaverNote';
      if (!blocked) {
        primary = const ChangeButton(ChangeAct.approve, 'Approve');
      }
    case rust.MemberChangeAction.waitForOthers:
      final missing = c.readyNeeded - c.ready.length;
      final left = k - c.approvals.length;
      title = c.approvals.isNotEmpty && left > 0 && !again
          ? 'Needs $left more approval${left == 1 ? '' : 's'}'
          : missing > 0
          ? 'Waiting for $missing more to save a backup'
          : 'Waiting for the others';
      body = '${_moves(input)}${_approveBy(input)}$leaverNote';
      icon = AppIcons.users;
    case rust.MemberChangeAction.nothing ||
        rust.MemberChangeAction.follow ||
        rust.MemberChangeAction.left:
      title = 'Nothing to do here';
      body = 'Another change of signers was approved.';
  }
  final stalled = !c.lateCoinsCanFollow && (blocked || again);
  if (again) {
    final called = c.stage == rust.MemberChangeStage.calledOff;
    final next = switch (c.action) {
      rust.MemberChangeAction.approve when !blocked =>
        'Approve again to go ahead.',
      rust.MemberChangeAction.nothing => 'Another change was approved.',
      _ => 'It can be approved again.',
    };
    return ChangePageModel(
      headline: headline,
      sub: sub,
      stripTitle: called
          ? 'Called off: nothing moved'
          : 'Not finished: nothing moved',
      stripBody:
          '${called ? 'The signers cancelled it.' : 'Its approval didn\'t go through.'} $next',
      stripIcon: AppIcons.time,
      warnings: warnings,
      note: stalled ? kStallNote : null,
      steps: steps,
      primary: primary,
      secondary: takeBack ?? putAway,
    );
  }
  return ChangePageModel(
    headline: headline,
    sub: sub,
    stripTitle: title,
    stripBody: body,
    stripIcon: icon,
    warnings: warnings,
    note: stalled ? kStallNote : null,
    steps: steps,
    primary: primary,
    secondary: takeBack,
  );
}

class ChangeCard {
  const ChangeCard({
    required this.id,
    required this.title,
    required this.detail,
    required this.needsMe,
  });
  final String id;
  final String title;
  final String detail;
  final bool needsMe;
}

ChangeCard? changeCard(ChangeInput input) {
  final c = input.change;
  if (!changeLive(c)) return null;
  final model = changePage(input);
  return ChangeCard(
    id: c.id,
    title: model.stripTitle,
    detail: model.headline,
    needsMe:
        model.primary != null && model.primary!.act != ChangeAct.showInvite,
  );
}

String endedTitle(rust.MemberChangeInfo c) => switch (c.stage) {
  rust.MemberChangeStage.takenBack => 'Signer change taken back',
  rust.MemberChangeStage.calledOff => 'Signer change called off',
  rust.MemberChangeStage.lapsed => 'Signer change not finished',
  rust.MemberChangeStage.done => 'Signers changed',
  _ => 'Signer change',
};

String lateTitle(rust.LateCoinsInfo late) => late.isStuck
    ? '${zecText(late.amountZat)} at an old address can\'t be moved'
    : '${zecText(late.amountZat)} is at an old address';

String lateBody(rust.LateCoinsInfo late) => late.isStuck
    ? 'It needs ${late.required_} of its signers. Only ${late.holders} stayed.'
    : late.movePayment != null
    ? 'Its move is waiting for approvals.'
    : late.canSign
    ? '${late.required_} of the signers who stayed can move it here.'
    : 'Signers who were in the vault before the change can move it here.';
