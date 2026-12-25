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
  notNow,
}

class ChangeStep {
  const ChangeStep(this.title, {this.detail, this.done = false});
  final String title;
  final String? detail;
  final bool done;
}

class ChangeButton {
  const ChangeButton(this.act, this.label, {this.quiet = false});
  final ChangeAct act;
  final String label;
  final bool quiet;

  @override
  bool operator ==(Object other) =>
      other is ChangeButton &&
      other.act == act &&
      other.label == label &&
      other.quiet == quiet;

  @override
  int get hashCode => Object.hash(act, label, quiet);

  @override
  String toString() => '${quiet ? 'quiet ' : ''}${act.name} "$label"';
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
    this.tertiary,
    this.ask,
    this.askAgainNote,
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
  final ChangeButton? tertiary;
  final ChangeAct? ask;
  final String? askAgainNote;

  List<ChangeButton> get buttons => [?primary, ?secondary, ?tertiary];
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

const kMovedTitle = 'The vault moved to a new address';
const kSwitchLabel = 'Switch to the new address';

String payAgainLine(ChangeInput input) {
  final at = input.change.followsAtHeight;
  if (input.change.canFollow) return 'Switch to pay again.';
  return at == null || input.clock == null || input.clock!.reached(at)
      ? 'You can pay again in a few minutes.'
      : 'You can pay again from ${input.clock!.day(at)}.';
}

const _aDayOfBlocks = 24 * 3600 ~/ kBlockSeconds;

bool _lastDay(ChangeInput input) {
  final by = input.change.approveByHeight;
  final clock = input.clock;
  return by != null && clock != null && by - clock.height <= _aDayOfBlocks;
}

String quietMoment(ChangeInput input) {
  final c = input.change;
  return [
    c.id,
    c.stage.name,
    c.action.name,
    c.blockers.isEmpty ? 'clear' : 'blocked',
    joinersToCompare(c).length,
    c.ready.length,
    c.approvals.length,
    _lastDay(input) ? 'last' : 'open',
  ].join(':');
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
    : 'To send: ${c.oldThreshold} of ${c.oldMembers} → ${c.newThreshold} of ${c.newMembers}';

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

enum StuckOffer { move, openMove, none }

class StuckLine {
  const StuckLine({
    required this.address,
    required this.title,
    required this.body,
    this.offer = StuckOffer.none,
    this.movePayment,
  });
  final String address;
  final String title;
  final String body;
  final StuckOffer offer;
  final String? movePayment;
}

String stuckAgain(BigInt amountZat) =>
    'The amount changed: ${zecText(amountZat)} gets stuck. Approve again if that is all right.';

List<StuckLine> stuckLines(
  List<rust.LateCoinsInfo> stuck, {
  required List<rust.LateCoinsInfo> late,
  required bool canMove,
}) => [
  for (final old in stuck)
    () {
      final now = late.where((l) => l.address == old.address).firstOrNull;
      final asked = now?.movePayment;
      final offer = !canMove || now == null || now.isStuck
          ? StuckOffer.none
          : asked != null
          ? StuckOffer.openMove
          : now.canSign
          ? StuckOffer.move
          : StuckOffer.none;
      final needs =
          'It needs ${old.required_} of its signers and ${old.holders == 0 ? 'none stays' : 'only ${old.holders} ${old.holders == 1 ? 'stays' : 'stay'}'}.';
      return StuckLine(
        address: old.address,
        title: '${zecText(old.amountZat)} at an old address gets stuck',
        body: switch (offer) {
          StuckOffer.move =>
            '$needs Move it first, or nobody can move it after this change.',
          StuckOffer.openMove =>
            '$needs Its move is waiting for approvals. After this change nobody can move it.',
          StuckOffer.none => '$needs After this change nobody can move it.',
        },
        offer: offer,
        movePayment: asked,
      );
    }(),
];

enum BlockerAct { openPayment, combine, wait }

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
    _ => BlockerLine(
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
  const putAway = ChangeButton(ChangeAct.putAway, 'Hide');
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
        primary: c.isPutAway ? null : putAway,
      );
    case rust.MemberChangeStage.done:
      if (c.action == rust.MemberChangeAction.left) {
        return ChangePageModel(
          headline: 'You left ${input.vaultName}',
          sub: 'Your key still opens the old address. Keep your backup.',
          stripTitle: 'The vault moved',
          stripIcon: AppIcons.checkCircle,
          primary: const ChangeButton(
            ChangeAct.removeVault,
            'Remove from this phone',
            quiet: true,
          ),
        );
      }
      return ChangePageModel(
        headline: headline,
        sub: sub,
        stripTitle: kMovedTitle,
        stripBody: payAgainLine(input),
        stripIcon: AppIcons.checkCircle,
        primary: c.canFollow
            ? const ChangeButton(ChangeAct.follow, kSwitchLabel)
            : null,
        ask: c.canFollow ? ChangeAct.follow : null,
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
  final leaverNote = !iLeave
      ? ''
      : n - 1 >= k
      ? ' You would no longer be a signer. It can go ahead without you.'
      : ' You would no longer be a signer.';
  final String title;
  String? body;
  var icon = AppIcons.time;
  ChangeButton? primary;
  switch (c.action) {
    case rust.MemberChangeAction.waitForJoiners:
      final hasStarted = c.joiners.any(
        (j) => j.words == null && j.hasStarted && !j.confirmedByMe,
      );
      title = waiting > 0
          ? 'Waiting for $waiting to join'
          : 'Waiting for the new signer\'s phone';
      body = waiting == 0
          ? hasStarted
                ? 'It started on the safety words. Ask them to keep Zafe open.'
                : 'Safety words show here once it is open in Zafe.'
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
        primary = ChangeButton(ChangeAct.approve, 'Approve', quiet: iLeave);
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
  final putsOff =
      takeBack == null &&
      (primary?.act == ChangeAct.compareWords ||
          primary?.act == ChangeAct.backUp ||
          primary?.act == ChangeAct.approve);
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
          ? 'Cancelled: nothing moved'
          : 'Not finished: nothing moved',
      stripBody:
          '${called ? 'The signers cancelled it.' : 'Its approval didn\'t go through.'} $next',
      stripIcon: AppIcons.time,
      warnings: warnings,
      note: stalled ? kStallNote : null,
      steps: steps,
      primary: putAway,
      secondary: primary == null
          ? null
          : ChangeButton(
              primary.act,
              primary.act == ChangeAct.approve
                  ? 'Approve again'
                  : primary.label,
              quiet: true,
            ),
      tertiary: takeBack,
      ask: primary?.act,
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
    secondary:
        takeBack ??
        (putsOff ? const ChangeButton(ChangeAct.notNow, 'Not now') : null),
    ask: primary?.act,
    askAgainNote: !putsOff
        ? null
        : c.approveByHeight == null || _lastDay(input)
        ? 'Zafe asks again when another signer acts.'
        : 'Zafe asks again when another signer acts, or on the last day.',
  );
}

class ChangeCard {
  const ChangeCard({
    required this.id,
    required this.title,
    required this.detail,
    required this.needsMe,
    required this.moment,
    this.follows = false,
  });
  final String moment;
  final bool follows;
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
    needsMe: model.ask != null && model.ask != ChangeAct.showInvite,
    moment: quietMoment(input),
    follows: model.ask == ChangeAct.follow,
  );
}

String endedTitle(rust.MemberChangeInfo c) => switch (c.stage) {
  rust.MemberChangeStage.takenBack => 'Signer change taken back',
  rust.MemberChangeStage.calledOff => 'Signer change cancelled',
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
