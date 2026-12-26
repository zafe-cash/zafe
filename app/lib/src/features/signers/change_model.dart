import '../../core/formatting/chain_day.dart';
import '../../core/formatting/member_label.dart';
import '../../core/security/desktop_secrets.dart' show thisDevice;
import '../../core/storage/member_names.dart';
import '../../core/widgets/app_icon.dart';
import '../../rust/api/members.dart' as rust;
import '../../rust/api/vault_ops.dart' as rust_ops;
import '../onboarding/setup_words.dart' show loseOneLoseAll;
import '../payments/payment_page_model.dart' show joinAnd, zecText;
import '../policy/policy_words.dart' show kOneCantStopChange, stopsWhen;
import '../proposals/objection_words.dart';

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
  decline,
  warnOthers,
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
    this.decline,
    this.secondary,
    this.tertiary,
    this.ask,
    this.askAgainNote,
    this.sayNo,
    this.showsStrip = true,
    this.cardTitle,
    this.cardDetail,
    this.whose,
  });

  final ({String title, String body})? whose;

  final bool showsStrip;
  final String? cardTitle;
  final String? cardDetail;

  final String headline;
  final String sub;
  final String stripTitle;
  final String? stripBody;
  final String stripIcon;
  final List<String> warnings;
  final String? note;
  final List<ChangeStep> steps;
  final ChangeButton? primary;
  final ChangeButton? decline;
  final ChangeButton? secondary;
  final ChangeButton? tertiary;
  final ChangeAct? ask;
  final String? askAgainNote;
  final SayNoWords? sayNo;

  List<ChangeButton> get buttons => [
    ?primary,
    ?decline,
    if (tertiary?.act == ChangeAct.warnOthers) ?tertiary,
    ?secondary,
    if (tertiary?.act != ChangeAct.warnOthers) ?tertiary,
  ];
}

class ChangeInput {
  const ChangeInput({
    required this.change,
    required this.me,
    required this.names,
    required this.clock,
    this.vaultName = 'the vault',
    this.isWatching = false,
    this.hasNextBackup = false,
  });

  final rust.MemberChangeInfo change;
  final bool hasNextBackup;
  final String? me;
  final SignerNames names;
  final ChainClock? clock;
  final String vaultName;
  final bool isWatching;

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

bool hasLeft(rust.MemberChangeInfo c, String? me) =>
    c.action == rust.MemberChangeAction.left ||
    (c.stage == rust.MemberChangeStage.done && c.leaving.contains(me));

const kPhoneShowsNext = 'Your phone shows what comes next.';

const kMovedTitle = 'The vault moved to a new address';
const kSwitchLabel = 'Switch to the new address';

String payAgainLine(ChangeInput input) {
  final at = input.change.followsAtHeight;
  if (input.change.canFollow) return 'Switch to pay again.';
  return at == null || input.clock == null || input.clock!.reached(at)
      ? 'You can pay again in a few minutes.'
      : 'You can pay again from ${input.clock!.day(at)}.';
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

String mismatchBody(ChangeInput input, {required bool canDismiss}) => canDismiss
    ? 'Someone else may hold the invite. This removes them. Send the new signer the invite another way, not in the same chat.'
    : input.change.proposer == input.me
    ? 'Someone else may hold the invite. Take this change back, propose it again, and send the new invite another way.'
    : 'Someone else may hold the invite. Tell ${input.who(input.change.proposer)}: only they can take this change back.';

enum SeatTone { plain, joins, unknown }

class ChangeSeat {
  const ChangeSeat(
    this.keyHex,
    this.label, {
    this.tone = SeatTone.plain,
    this.unnamed,
  });
  final String keyHex;
  final String label;
  final SeatTone tone;
  final String? unnamed;

  String? nameIn(SignerNames names, {required String? me}) =>
      names.nameOf(keyHex) ?? (keyHex == me ? null : unnamed);
}

({List<ChangeSeat> after, List<ChangeSeat> leaving}) changeSeats(
  rust.MemberChangeInfo c, {
  bool isWatching = false,
}) {
  final ended = changeEnded(c);
  final done = c.stage == rust.MemberChangeStage.done;
  return (
    after: [
      for (final j in c.joiners)
        if (j.member case final key?)
          ended
              ? ChangeSeat(key, 'Didn\'t join', unnamed: 'New signer')
              : j.confirmedByMe || isWatching || !changeOpen(c)
              ? ChangeSeat(
                  key,
                  done ? 'Joined' : 'Joins',
                  tone: SeatTone.joins,
                  unnamed: 'New signer',
                )
              : ChangeSeat(
                  key,
                  'Not compared',
                  tone: SeatTone.unknown,
                  unnamed: 'New signer',
                ),
      if (!ended && !done)
        for (final key in c.staying) ChangeSeat(key, 'Stays'),
    ],
    leaving: [
      for (final key in c.leaving)
        ChangeSeat(
          key,
          ended
              ? 'Still a signer'
              : done
              ? 'Past signer'
              : 'Leaves',
        ),
    ],
  );
}

String askedLine(ChangeInput input) {
  final c = input.change;
  final asks = c.proposer != input.me && changeOpen(c) && !changeEnded(c);
  return '${input.who(c.proposer)} ${asks ? 'asks' : 'asked'} to change signers';
}

String sizeLine(rust.MemberChangeInfo c) =>
    c.newThreshold == c.oldThreshold && c.newMembers == c.oldMembers
    ? 'Still ${c.newThreshold} of ${c.newMembers} to send'
    : 'To send: ${c.oldThreshold} of ${c.oldMembers} → ${c.newThreshold} of ${c.newMembers}';

String? fewerNeeded(rust.MemberChangeInfo c) {
  final settled =
      c.stage == rust.MemberChangeStage.done ||
      c.stage == rust.MemberChangeStage.takenBack;
  return settled ? null : fewerToSend(c.oldThreshold, c.newThreshold);
}

String? fewerToSend(int before, int after) => after >= before
    ? null
    : 'Only $after ${after == 1 ? 'signer' : 'signers'} will be needed to send, down from $before';

String stillSigners(ChangeInput input) {
  final leaving = input.change.leaving;
  final others = [
    for (final k in leaving)
      if (k != input.me) input.who(k),
  ];
  if (leaving.isEmpty) return 'The signers didn\'t change';
  if (others.length < leaving.length) {
    return others.isEmpty
        ? 'You\'re still a signer'
        : '${joinAnd(others)} and you are still signers';
  }
  return others.length == 1
      ? '${others.single} is still a signer'
      : '${joinAnd(others)} are still signers';
}

String changeHeadline(ChangeInput input) {
  final c = input.change;
  final done = c.stage == rust.MemberChangeStage.done;
  final iLeave = c.leaving.contains(input.me);
  if (c.leaving.isEmpty && c.joining == 0) {
    if (c.oldThreshold == c.newThreshold) return 'Same signers, new keys';
    final now = '${c.newThreshold} of ${c.newMembers} signers to send';
    return '${done ? 'Now ' : ''}$now, not ${c.oldThreshold}';
  }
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
  final join = done
      ? 'joined'
      : joining == 1
      ? 'joins'
      : 'join';
  if (joining == 1 && leavers.length == 1) {
    return '$joinerText ${done ? 'replaced' : 'replaces'} ${leavers.single}';
  }
  if (joining > 0 && leavers.isEmpty) {
    return '$joinerText $join';
  }
  final leave = iLeave
      ? leavers.length == 1
            ? done
                  ? 'You\'re no longer a signer'
                  : 'You stop being a signer'
            : '${cap(joinAnd(leavers))} ${done ? 'are no longer signers' : 'stop being signers'}'
      : '${cap(joinAnd(leavers))} ${done
            ? 'left'
            : leavers.length == 1
            ? 'leaves'
            : 'leave'}';
  if (joining == 0) return leave;
  final lower = allNamed
      ? joinerText
      : joinerText[0].toLowerCase() + joinerText.substring(1);
  return '$leave, $lower $join';
}

String waitText(BigInt waitSecs) {
  final secs = waitSecs.toInt();
  if (secs <= 0) return 'at once';
  final hours = (secs / 3600).round();
  if (hours < 48) return 'about $hours hour${hours == 1 ? '' : 's'} later';
  final days = (secs / 86400).round();
  return 'about $days days later';
}

String handoverTitle(rust.MemberChangeInfo c) => c.movingZat == BigInt.zero
    ? 'The vault gets a new address'
    : c.leftBehindZat > BigInt.zero || c.stuckAtOldZat > BigInt.zero
    ? 'The money moves to a new address'
    : 'All the money moves to a new address';

String handover(ChangeInput input, {required bool isAsked}) {
  final c = input.change;
  final again = changeEnded(c);
  final last =
      isAsked && (again ? 0 : c.approvals.length) + 1 >= c.oldThreshold;
  final who = last
      ? 'you approve'
      : '${c.oldThreshold} of ${c.oldMembers} approve';
  final waits = c.waitSecs > BigInt.zero;
  final when = waits
      ? '${waitText(c.waitSecs).replaceFirst(' later', '')} after $who'
      : last
      ? 'as soon as you approve'
      : 'at once after $who';
  final moves = c.movingZat > BigInt.zero;
  return [
    moves
        ? '${zecText(c.movingZat)}${isAsked && !again ? ',' : ' moves'} $when.'
        : 'No money moves.',
    if (moves && !waits) 'There is no time to stop it.',
    if (c.leftBehindZat > BigInt.zero && c.stuckIfApprovedZat == BigInt.zero)
      '${zecText(c.leftBehindZat)} stays at the old address for a payment under way. If any is left over, ${c.oldThreshold} of the signers who stay can move it here later.',
  ].join(' ');
}

Iterable<String> declinersOf(rust.MemberChangeInfo c) =>
    c.declined.map((d) => d.member);

bool declinedByMe(ChangeInput input) =>
    declinersOf(input.change).contains(input.me);

bool canDecline(ChangeInput input) {
  final c = input.change;
  return !input.isWatching &&
      changeOpen(c) &&
      !changeEnded(c) &&
      !c.canTakeBack &&
      !c.approvals.contains(input.me) &&
      !declinedByMe(input) &&
      c.action != rust.MemberChangeAction.nothing;
}

DeclinedWords? changeDeclined(ChangeInput input) {
  final c = input.change;
  if (!changeOpen(c)) return null;
  return declinedWords(
    threshold: c.oldThreshold,
    members: [...c.staying, ...c.leaving],
    approvals: c.approvals,
    declined: declinersOf(c),
    me: input.me,
    nameOf: input.who,
    canApprove: !input.isWatching && !c.approvals.contains(input.me),
  );
}

bool canObject(ChangeInput input) {
  final c = input.change;
  return !input.isWatching &&
      changeOpen(c) &&
      !changeEnded(c) &&
      c.proposer != input.me &&
      !c.approvals.contains(input.me) &&
      c.action != rust.MemberChangeAction.nothing;
}

SayNoWords? howToSayNo(ChangeInput input) {
  final c = input.change;
  final what = c.movingZat == BigInt.zero
      ? 'the signers'
      : c.leftBehindZat > BigInt.zero || c.stuckAtOldZat > BigInt.zero
      ? 'the money'
      : 'all the money';
  final verb = c.movingZat == BigInt.zero ? 'change' : 'move';
  return sayNoWords(
    threshold: c.oldThreshold,
    members: [...c.staying, ...c.leaving],
    approvals: c.approvals,
    declined: declinersOf(c),
    canDecline: canDecline(input),
    proposer: c.proposer,
    me: input.me,
    nameOf: input.who,
    one: '${verb}s $what',
    many: '$verb $what',
  );
}

String warnAboutChange(ChangeInput input) =>
    warnAbout('signer change', vaultName: input.vaultName);

String? changedMind(ChangeInput input) {
  final c = input.change;
  if (!c.approvals.contains(input.me) || !changeOpen(c) || changeEnded(c)) {
    return null;
  }
  return c.waitSecs > BigInt.zero
      ? 'You approved. Once ${c.oldThreshold} have, ${c.oldThreshold} of ${c.oldMembers} can still cancel it before the money moves.'
      : null;
}

String tellAboutChange(ChangeInput input) =>
    '${input.vaultName}: a change of signers is waiting for you. Open Zafe to see it.';

List<String> stayWarnings({
  required BigInt stuckZat,
  required bool lateCoinsCanFollow,
  required bool everyoneMustApprove,
  required int members,
}) => [
  if (stuckZat > BigInt.zero)
    '${zecText(stuckZat)} at the old address gets stuck: after this change nobody can move it in Zafe.',
  if (!lateCoinsCanFollow)
    'After this change nobody can move money sent to the old address in Zafe.',
  if (everyoneMustApprove) everyoneNeeded(members),
];

String everyoneNeeded(int signers) =>
    'Every payment will need ${signers == 2 ? 'both' : 'all $signers'} signers. ${loseOneLoseAll(signers)}';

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
    members: c.newMembers,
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
    required this.amountZat,
  });
  final BigInt amountZat;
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
        amountZat: old.amountZat,
        title: '${zecText(old.amountZat)} at an old address gets stuck',
        body: switch (offer) {
          StuckOffer.move =>
            '$needs Move it first, or nobody can move it in Zafe after this change.',
          StuckOffer.openMove =>
            '$needs Its move is waiting for approvals. After this change nobody can move it in Zafe.',
          StuckOffer.none =>
            '$needs After this change nobody can move it in Zafe.',
        },
        offer: offer,
        movePayment: asked,
      );
    }(),
];

bool movesNow(List<StuckLine> lines) =>
    lines.any((line) => line.offer == StuckOffer.move);

bool canMoveFirst(List<StuckLine> lines) =>
    lines.any((line) => line.offer != StuckOffer.none);

String leaveBehind(String act, List<StuckLine> lines) =>
    '$act and leave ${zecText(lines.fold(BigInt.zero, (sum, line) => sum + line.amountZat))} behind';

enum BlockerAct { openPayment, combine, wait }

class BlockerLine {
  const BlockerLine(this.title, this.body, this.act, {this.waits = false});
  final bool waits;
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
      : ' Done by ${clock.day(b.clearAtHeight!)}.';
  return switch (b.state) {
    rust.MemberChangeBlockerState.canGoOut => BlockerLine(
      'Approved payment: $amount',
      'Cancel it, or wait until it is paid.',
      BlockerAct.openPayment,
    ),
    rust.MemberChangeBlockerState.beingCancelled => BlockerLine(
      'Payment being cancelled: $amount',
      'Nothing to do.$clear',
      BlockerAct.openPayment,
      waits: true,
    ),
    rust.MemberChangeBlockerState.settling => BlockerLine(
      'Payment settling: $amount',
      'Nothing to do.$clear',
      BlockerAct.wait,
      waits: true,
    ),
    _ => BlockerLine(
      'The money is in too many small amounts',
      'Combine them first. That needs $approvals approvals.',
      BlockerAct.combine,
    ),
  };
}

const kStallNote =
    'If a signer who is leaving keeps holding this up, remove that signer alone first.';

String whoRemoved(ChangeInput input) {
  final c = input.change;
  final asked = c.proposer == input.me ? 'You' : input.who(c.proposer);
  final approved = c.approvals.length < c.oldThreshold
      ? c.oldThreshold
      : c.approvals.length;
  final day = c.createdAt == BigInt.zero
      ? ''
      : ' on ${dayOf(DateTime.fromMillisecondsSinceEpoch(c.createdAt.toInt() * 1000))}';
  return '$asked asked$day, and $approved of ${c.oldMembers} approved.';
}

String leftKeyNote(rust.MemberChangeInfo c) => c.lateCoinsCanFollow
    ? 'The others don\'t need your key any more. You can remove this vault.'
    : 'Zafe can\'t move money sent to the old address now. Your key still counts there.';

String keepBackupLine(DateTime? on) =>
    'You ${on == null ? 'have a backup' : 'saved a backup on ${dayOf(on)}'}. Keep it.';

String removeLeftBody({required bool isNeeded, required bool isBackedUp}) =>
    !isNeeded
    ? 'This deletes your key from $thisDevice. The others don\'t need it any more.'
          '${isBackedUp ? '' : ' No backup was made on $thisDevice.'}'
    : isBackedUp
    ? 'This deletes your key from $thisDevice. It still counts at the old address: keep its backup.'
    : 'No backup was made on $thisDevice. This deletes your key for good, and it still counts at the old address.';

bool swapsOne(rust.MemberChangeInfo c) =>
    c.joining == 1 && c.leaving.length == 1;

({String title, String body})? newPhoneLine(ChangeInput input) {
  final c = input.change;
  if (input.isWatching || !swapsOne(c) || !changeOpen(c) || changeEnded(c)) {
    return null;
  }
  if (c.joiners.every((j) => j.words == null && !j.confirmedByMe)) return null;
  final leaver = c.leaving.single;
  if (leaver == input.me || c.proposer == input.me) return null;
  final name = input.who(leaver);
  final compared = c.joiners.where((j) => j.confirmedByMe).firstOrNull;
  if (compared != null) {
    final key = compared.member;
    final named = key != null && input.names.nameOf(key) != null;
    return (
      title:
          'You compared words with ${named ? input.who(key) : 'the new signer'}',
      body: 'If $name didn\'t read them to you, it isn\'t $name\'s new device.',
    );
  }
  return (
    title: 'Is it a new device for $name?',
    body: 'Call $name. It is only if $name reads you the same safety words.',
  );
}

rust.MemberChangeAction _actionSeen(ChangeInput input) {
  final c = input.change;
  if (!input.isWatching || c.action != rust.MemberChangeAction.nothing) {
    return c.action;
  }
  return c.stage == rust.MemberChangeStage.waitingForJoiners
      ? rust.MemberChangeAction.waitForJoiners
      : rust.MemberChangeAction.waitForOthers;
}

String _nothingMoved(rust_ops.ServerDoubt? doubt) => switch (doubt) {
  null => 'Nothing moved.',
  rust_ops.ServerDoubt.oneServer =>
    'Only one Zcash server confirmed that. If it\'s wrong, the money could still move to the new address.',
  rust_ops.ServerDoubt.secondDiffers =>
    'Another Zcash server shows the money moving to the new address. Pick another Zcash server to compare.',
};

ChangePageModel changePage(ChangeInput input) {
  final backedUp = input.hasNextBackup;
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
    if (c.joining > 0 && !input.isWatching)
      ChangeStep(
        'Compare safety words',
        done:
            joinersToCompare(c).isEmpty &&
            c.joiners.every((j) => j.confirmedByMe),
      ),
    if (!iLeave)
      ChangeStep(
        'Save your new backup',
        done: me != null && (backedUp || c.ready.contains(me)),
      ),
    ChangeStep(
      'Approve',
      detail: again ? null : '${c.approvals.length} of $k approved',
      done: !again && me != null && c.approvals.contains(me),
    ),
  ];
  const putAway = ChangeButton(ChangeAct.putAway, 'Hide', quiet: true);
  final takeBack = c.canTakeBack
      ? const ChangeButton(ChangeAct.takeBack, 'Take back')
      : null;
  final day = c.movesAtHeight == null || input.clock == null
      ? null
      : input.clock!.day(c.movesAtHeight!);
  switch (c.stage) {
    case rust.MemberChangeStage.takenBack:
      return ChangePageModel(
        headline: stillSigners(input),
        sub:
            '${c.proposer == me ? 'You' : input.who(c.proposer)} took the change back. Nothing moved.',
        stripTitle: 'Taken back',
        showsStrip: false,
        primary: c.isPutAway ? null : putAway,
      );
    case rust.MemberChangeStage.done:
      if (hasLeft(c, me)) {
        return ChangePageModel(
          headline: 'You\'re no longer a signer of ${input.vaultName}',
          sub: whoRemoved(input),
          stripTitle: 'The vault moved to a new address',
          stripBody: input.isWatching ? kPhoneShowsNext : leftKeyNote(c),
          stripIcon: AppIcons.checkCircle,
          primary: input.isWatching
              ? null
              : ChangeButton(
                  ChangeAct.removeVault,
                  'Remove from $thisDevice',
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
        secondary: const ChangeButton(
          ChangeAct.callOff,
          'Ask to cancel the change',
          quiet: true,
        ),
        askAgainNote: day != null && input.clock!.reached(c.movesAtHeight!)
            ? 'Stops only if $k of $n agree before it is through. $kOneCantStopChange'
            : stopsWhen(
                day == null ? null : input.clock,
                c.movesAtHeight ?? 0,
                k,
                n,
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
  final action = _actionSeen(input);
  final whose = newPhoneLine(input);
  final stillWhose = action == rust.MemberChangeAction.compareWords
      ? null
      : whose;
  switch (action) {
    case rust.MemberChangeAction.waitForJoiners:
      final hasStarted = c.joiners.any(
        (j) => j.words == null && j.hasStarted && !j.confirmedByMe,
      );
      title = waiting > 0
          ? 'Waiting for $waiting to join'
          : 'Waiting for the new signer\'s device';
      body = waiting == 0
          ? input.isWatching
                ? 'Safety words show on your phone.'
                : hasStarted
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
      title = whose?.title ?? 'Someone joined';
      body = whose?.body ?? 'Compare safety words to know who it is.';
      icon = AppIcons.user;
      primary = const ChangeButton(
        ChangeAct.compareWords,
        'Compare safety words',
      );
    case rust.MemberChangeAction.saveAndBackUp:
      title = backedUp ? 'Backup saved' : 'Save your new backup';
      body = backedUp
          ? 'Finish tells the other signers.'
          : 'The vault gets new keys. This backup holds them.';
      icon = backedUp ? AppIcons.checkCircle : AppIcons.lock;
      primary = ChangeButton(
        ChangeAct.backUp,
        backedUp ? 'Finish' : 'Back up now',
      );
    case rust.MemberChangeAction.approve:
      title = blocked ? 'Can\'t be approved yet' : handoverTitle(c);
      body = blocked ? null : '${handover(input, isAsked: true)}$leaverNote';
      if (!blocked) {
        icon = AppIcons.wallet;
        primary = ChangeButton(
          ChangeAct.approve,
          c.joining > 0
              ? 'Approve the new signer${c.joining == 1 ? '' : 's'}'
              : 'Approve the change',
          quiet: iLeave || declinedByMe(input),
        );
      }
    case rust.MemberChangeAction.waitForOthers:
      final missing = c.readyNeeded - c.ready.length;
      final left = k - c.approvals.length;
      title = c.approvals.isNotEmpty && left > 0 && !again
          ? 'Needs $left more approval${left == 1 ? '' : 's'}'
          : missing > 0
          ? 'Waiting for $missing more to save a backup'
          : 'Waiting for the others';
      body = '${handover(input, isAsked: false)}$leaverNote';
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
    final asksAgain = primary?.act == ChangeAct.approve;
    final elsewhere = action == rust.MemberChangeAction.nothing;
    return ChangePageModel(
      headline: stillSigners(input),
      sub:
          '${called ? '$k of $n cancelled the change.' : 'The change didn\'t go through.'} ${_nothingMoved(c.serverDoubt)}${elsewhere ? ' Another change was approved.' : ''}',
      cardTitle: called
          ? c.serverDoubt == null
                ? 'Cancelled: nothing moved'
                : 'Cancelled'
          : 'Not finished: nothing moved',
      cardDetail: headline,
      whose: stillWhose,
      stripTitle: asksAgain ? 'If you approve again' : title,
      stripBody: asksAgain ? handover(input, isAsked: true) : body,
      stripIcon: asksAgain ? AppIcons.wallet : icon,
      showsStrip: asksAgain || blocked,
      warnings: warnings,
      note: stalled ? kStallNote : null,
      steps: primary == null || asksAgain ? const [] : steps,
      primary: putAway,
      secondary: primary == null
          ? null
          : ChangeButton(
              primary.act,
              asksAgain ? 'Approve again' : primary.label,
            ),
      tertiary: takeBack,
      ask: primary?.act,
    );
  }
  return ChangePageModel(
    headline: headline,
    sub: sub,
    whose: stillWhose,
    cardTitle: primary?.act == ChangeAct.backUp && backedUp
        ? 'Finish your new backup'
        : null,
    stripTitle: title,
    stripBody: body,
    stripIcon: icon,
    warnings: warnings,
    note: stalled ? kStallNote : null,
    steps: steps,
    primary: primary,
    secondary: takeBack,
    decline: canDecline(input)
        ? const ChangeButton(ChangeAct.decline, kDecline)
        : null,
    tertiary: canObject(input)
        ? const ChangeButton(ChangeAct.warnOthers, kWarnOthers, quiet: true)
        : null,
    ask: primary?.act,
    sayNo: canObject(input) ? howToSayNo(input) : null,
  );
}

class ChangeCard {
  const ChangeCard({
    required this.id,
    required this.title,
    required this.detail,
    required this.needsMe,
    this.follows = false,
    this.fewer,
  });
  final String? fewer;
  final bool follows;
  final String id;
  final String title;
  final String detail;
  final bool needsMe;
}

String? changeBody(ChangeInput input) {
  final card = changeCard(input);
  return card == null ? null : [?card.fewer, card.title].join('\n');
}

ChangeCard? changeCard(ChangeInput input) {
  final c = input.change;
  if (!changeLive(c)) return null;
  final model = changePage(input);
  return ChangeCard(
    id: c.id,
    fewer: fewerNeeded(c),
    title: model.cardTitle ?? model.stripTitle,
    detail: model.cardDetail ?? model.headline,
    needsMe:
        model.ask != null &&
        model.ask != ChangeAct.showInvite &&
        (model.ask == ChangeAct.follow || !declinedByMe(input)),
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
    ? 'Nobody can move ${zecText(late.amountZat)} at an old address in Zafe'
    : '${zecText(late.amountZat)} is at an old address';

String lateBody(rust.LateCoinsInfo late) => late.isStuck
    ? 'It needs ${late.required_} of its signers, and ${late.holders == 0 ? 'none' : 'only ${late.holders}'} stayed.'
    : late.movePayment != null
    ? 'Its move is waiting for approvals.'
    : late.canSign
    ? '${late.required_} of you can bring it here.'
    : 'Signers who were in the vault before the change can move it here.';
