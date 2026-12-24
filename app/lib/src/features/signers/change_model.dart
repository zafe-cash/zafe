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
    this.ring,
    this.warnings = const [],
    this.steps = const [],
    this.primary,
    this.secondary,
  });

  final String headline;
  final String sub;
  final String stripTitle;
  final String? stripBody;
  final String stripIcon;
  final double? ring;
  final List<String> warnings;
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
    this.waitDays,
    this.vaultName = 'the vault',
  });

  final rust.MemberChangeInfo change;
  final String? me;
  final SignerNames names;
  final ChainClock? clock;
  final int? waitDays;
  final String vaultName;

  String who(String key) => memberLabel(key, me: me, names: names);
}

bool changeLive(rust.MemberChangeInfo c) => switch (c.stage) {
  rust.MemberChangeStage.takenBack || rust.MemberChangeStage.calledOff => false,
  _ => true,
};

bool changeHoldsPayments(rust.MemberChangeInfo c) =>
    c.stage == rust.MemberChangeStage.approved ||
    c.stage == rust.MemberChangeStage.waiting;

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
  final joining = c.joiners.length;
  final joinerText = joining == 0
      ? ''
      : named.length == joining
      ? joinAnd(named)
      : joining == 1
      ? 'A new signer'
      : '$joining new signers';
  String cap(String text) =>
      text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
  if (joining > 0 && leavers.length == 1 && joining == 1) {
    return '$joinerText replaces ${leavers.single}';
  }
  if (joining > 0 && leavers.isEmpty) {
    return '$joinerText ${joining == 1 ? 'joins' : 'join'}';
  }
  final leave = iLeave && leavers.length == 1
      ? 'You leave'
      : '${cap(joinAnd(leavers))} ${leavers.length == 1 ? 'leaves' : 'leave'}';
  if (joining == 0) return leave;
  final lower = named.length == joining
      ? joinerText
      : joinerText[0].toLowerCase() + joinerText.substring(1);
  return '$leave, $lower ${joining == 1 ? 'joins' : 'join'}';
}

String _wait(ChangeInput input) {
  final days = input.waitDays;
  return days == null
      ? 'at once'
      : 'after the policy\'s wait of $days day${days == 1 ? '' : 's'}';
}

String _moves(ChangeInput input) {
  final c = input.change;
  if (c.movingZat == BigInt.zero) return 'No money to move.';
  final parts = ['${zecText(c.movingZat)} moves ${_wait(input)}.'];
  if (c.leftBehindZat > BigInt.zero) {
    parts.add(
      '${zecText(c.leftBehindZat)} stays for payments already approved.',
    );
  }
  return parts.join(' ');
}

List<String> changeWarnings(ChangeInput input) {
  final c = input.change;
  if (!changeLive(c) || c.stage == rust.MemberChangeStage.done) return const [];
  return [
    if (c.stuckIfApprovedZat > BigInt.zero)
      '${zecText(c.stuckIfApprovedZat)} at the old address can\'t be moved by the signers who stay.'
    else if (!c.lateCoinsCanFollow)
      'After this, money sent to the old address can\'t be moved.',
    if (c.everyoneMustApprove)
      'Every signer must approve every payment. One phone lost without a backup locks the vault.',
  ];
}

ChangePageModel changePage(ChangeInput input) {
  final c = input.change;
  final me = input.me;
  final iLeave = c.leaving.contains(me);
  final headline = changeHeadline(input);
  final sub = sizeLine(c);
  final k = c.oldThreshold;
  final n = c.oldMembers;
  final warnings = changeWarnings(input);
  final wordsLeft = joinersToCompare(c);
  final hasJoiners = c.joiners.isNotEmpty;
  final steps = iLeave
      ? const <ChangeStep>[]
      : [
          if (hasJoiners)
            ChangeStep(
              'Compare safety words',
              done:
                  wordsLeft.isEmpty && c.joiners.every((j) => j.confirmedByMe),
            ),
          ChangeStep(
            'Save your new backup',
            done: me != null && c.ready.contains(me),
          ),
          ChangeStep(
            'Approve',
            detail: '${c.approvals.length} of $k approved',
            done: me != null && c.approvals.contains(me),
          ),
        ];
  final callOff = ChangeButton(
    ChangeAct.callOff,
    'Cancel the change ($k of $n)',
  );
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
      );
    case rust.MemberChangeStage.calledOff:
      return ChangePageModel(
        headline: headline,
        sub: sub,
        stripTitle: 'Called off',
        stripBody: 'Nothing moved.',
        stripIcon: AppIcons.cross,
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
      return ChangePageModel(
        headline: headline,
        sub: sub,
        stripTitle: 'The vault moved',
        stripBody: c.action == rust.MemberChangeAction.follow
            ? 'It has a new address and new signers.'
            : 'This phone can switch in a few minutes.',
        stripIcon: AppIcons.checkCircle,
        primary: c.action == rust.MemberChangeAction.follow
            ? const ChangeButton(ChangeAct.follow, 'Switch to the new vault')
            : null,
      );
    case rust.MemberChangeStage.approved || rust.MemberChangeStage.waiting:
      return ChangePageModel(
        headline: headline,
        sub: sub,
        stripTitle: day == null ? 'Moving now' : 'Vault moves $day',
        stripBody: iLeave
            ? 'After that you are no longer a signer. One signer can\'t stop it.'
            : 'No new payments until it has moved.',
        ring: 0,
        warnings: warnings,
        secondary: callOff,
      );
    case rust.MemberChangeStage.waitingForJoiners ||
        rust.MemberChangeStage.open:
      break;
  }
  final waiting = c.joiners
      .where((j) => j.state == rust.JoinerState.invited)
      .length;
  final String title;
  String? body;
  var icon = AppIcons.time;
  ChangeButton? primary;
  switch (c.action) {
    case rust.MemberChangeAction.waitForJoiners:
      title = 'Waiting for $waiting to join';
      body = 'Send the invite only to them.';
      icon = AppIcons.user;
      if (c.proposer == me) {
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
      body = 'The vault gets new keys. Your old backup won\'t open it.';
      icon = AppIcons.lock;
      primary = const ChangeButton(ChangeAct.backUp, 'Back up now');
    case rust.MemberChangeAction.approve:
      title = 'Moves when $k of $n approve';
      body = _moves(input);
      primary = const ChangeButton(ChangeAct.approve, 'Approve');
    case rust.MemberChangeAction.waitForOthers:
      final missing = c.readyNeeded - c.ready.length;
      title = c.approvals.isNotEmpty
          ? 'Needs ${k - c.approvals.length} more approval${k - c.approvals.length == 1 ? '' : 's'}'
          : missing > 0
          ? 'Waiting for $missing more to save a backup'
          : 'Waiting for the others';
      body = _moves(input);
      icon = AppIcons.users;
    case rust.MemberChangeAction.left:
      title = 'You would leave ${input.vaultName}';
      body = 'It takes $k of $n to approve. One signer can\'t stop it.';
      icon = AppIcons.user;
    case rust.MemberChangeAction.nothing || rust.MemberChangeAction.follow:
      title = 'Moves when $k of $n approve';
      body = _moves(input);
  }
  return ChangePageModel(
    headline: headline,
    sub: sub,
    stripTitle: title,
    stripBody: body,
    stripIcon: icon,
    warnings: warnings,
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
    this.action,
    this.ring,
  });
  final String id;
  final String title;
  final String detail;
  final bool needsMe;
  final String? action;
  final double? ring;
}

ChangeCard? changeCard(ChangeInput input) {
  final c = input.change;
  if (!changeLive(c)) return null;
  final model = changePage(input);
  final needsMe =
      model.primary != null && model.primary!.act != ChangeAct.showInvite;
  if (c.stage == rust.MemberChangeStage.done &&
      c.action != rust.MemberChangeAction.follow) {
    return null;
  }
  return ChangeCard(
    id: c.id,
    title: model.stripTitle,
    detail: model.headline,
    needsMe: needsMe,
    action: needsMe ? 'Review' : null,
    ring: model.ring,
  );
}

String lateTitle(rust.LateCoinsInfo late) => late.isStuck
    ? '${zecText(late.amountZat)} at an old address can\'t be moved'
    : '${zecText(late.amountZat)} arrived at the old address';

String lateBody(rust.LateCoinsInfo late) => late.isStuck
    ? 'It needs ${late.required_} of its signers. Only ${late.holders} stayed.'
    : '${late.required_} of the signers who stayed can move it here.';
