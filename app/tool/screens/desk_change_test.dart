import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/desktop/desktop_kit.dart' show DeskHover;
import 'package:zafe/src/rust/api/members.dart';

import '../../test/support/desk_change.dart';
import '../../test/support/desk_states.dart';
import '../../test/support/fakes.dart';
import '../../test/support/payments.dart';
import 'desk_kit.dart';

const _path = '/signers/change/c1';
const _words = '/signers/change/c1/words/$nina';

Future<void> _press(WidgetTester tester, String label) async {
  for (var i = 0; i < 12 && find.text(label).evaluate().isEmpty; i++) {
    final rest = find.text('See the rest');
    if (rest.evaluate().isEmpty) break;
    await tester.tap(rest.last, warnIfMissed: false);
    await tester.pump(const Duration(seconds: 1));
  }
  await tester.tap(find.text(label).last);
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

Future<void> _down(WidgetTester tester) async {
  await tester.dragFrom(const Offset(600, 300), const Offset(0, -900));
}

final _fewer = change(
  'c1',
  proposer: maya,
  action: MemberChangeAction.approve,
  leaving: const [],
  joiners: [joiner(confirmed: true)],
  ready: const [me, maya, nina],
  approvals: const [maya],
  waitSecs: twoDays,
  oldThreshold: 3,
  oldMembers: 5,
  newMembers: 6,
);
final _declined = change(
  'c1',
  proposer: maya,
  action: MemberChangeAction.approve,
  joiners: [newcomer],
  ready: [me, maya, nina],
  approvals: [maya],
  declined: [ravi],
  waitSecs: twoDays,
);

final _iDeclined = change(
  'c1',
  proposer: maya,
  action: MemberChangeAction.approve,
  joiners: [newcomer],
  ready: [me, maya, nina],
  approvals: [maya],
  declined: [me],
  waitSecs: twoDays,
);

void main() {
  testWidgets('computer signer change', (tester) async {
    await shootDesk(tester, 'change', [
      for (final (name, c) in [
        ('01-invited-proposer', changeInvited),
        ('02-words', changeWords),
        ('03-backup', changeBackup),
        ('04-approve', changeApprove),
        ('04b-declined', _declined),
        ('04c-you-declined', _iDeclined),
        ('04d-fewer', _fewer),
        ('05-others-proposer', changeOthers),
        ('06-others-approver', notApprover),
        ('07-leaver-asked', leaverAsk),
        ('08-strands', strands),
        ('09-old-stuck', cutsOff(2)),
        ('10-blocked', inTheWay),
        ('11-many-blockers', manyInTheWay),
        ('12-moving', changeMoving),
        ('13-moving-last-day', lastDayMoving),
        ('14-leaver-moving', leaverMoving),
        ('15-moved-soon', movedSoon),
        ('16-moved', changeMoved),
        ('17-left', changeLeft),
        ('18-lapsed', changeLapsed),
        ('19-called-off', calledOff),
        ('20-taken-back', takenBack),
      ])
        DeskShot(
          name,
          () => signersWith(changes: [c], items: [if (c == inTheWay) waiting]),
          path: _path,
        ),
      DeskShot(
        '21-old-movable',
        () => signersWith(changes: [cutsOff(2)], late: [lateAt()]),
        path: _path,
      ),
      DeskShot(
        '22-stuck-grew',
        () => signersWith(
          changes: [cutsOff(2)],
          next: [cutsOff(3.5)],
          fails: grew,
        ),
        path: _path,
        act: (t) => _press(t, 'Approve the change'),
      ),
      DeskShot(
        '23-nine-approve',
        () => signersWith(
          vault: NineVaultState(),
          named: longNames,
          changes: [
            nine(approvals: [maya]),
          ],
        ),
        path: _path,
      ),
      DeskShot(
        '24-nine-approve-down',
        () => signersWith(
          vault: NineVaultState(),
          named: longNames,
          changes: [
            nine(approvals: [maya]),
          ],
        ),
        path: _path,
        act: _down,
      ),
      DeskShot(
        '25-nine-moving',
        () => signersWith(
          vault: NineVaultState(),
          named: longNames,
          changes: [
            nine(
              stage: MemberChangeStage.waiting,
              action: MemberChangeAction.nothing,
              approvals: [me, ...eightOthers.take(4)],
              movesAt: heightAt(goesOut),
            ),
          ],
        ),
        path: _path,
      ),
      DeskShot(
        '26-password',
        () => signersWith(changes: [changeApprove], asksPassword: true),
        path: _path,
        act: (t) => _press(t, 'Approve the new signer'),
      ),
      DeskShot(
        '27-take-back',
        () => signersWith(changes: [changeInvited]),
        path: _path,
        act: (t) => _press(t, 'Take back'),
      ),
      DeskShot(
        '28-ask-cancel',
        () => signersWith(changes: [changeMoving]),
        path: _path,
        act: (t) => _press(t, 'Ask to cancel the change'),
      ),
      DeskShot(
        '29-tell',
        () => signersWith(changes: [changeOthers]),
        path: _path,
        act: (t) => _press(t, 'Tell them'),
      ),
      DeskShot('30-gone', signersWith, path: _path),
      DeskShot(
        '31-asked-to-cancel',
        () => signersWith(changes: [changeMoving], items: [cancelAsked]),
        path: _path,
      ),
      DeskShot(
        '32-left-no-backup',
        () => signersWith(changes: [changeLeft], isBackedUp: false),
        path: _path,
      ),
    ]);
  });

  testWidgets('computer plan and invite', (tester) async {
    await shootDesk(tester, 'plan', [
      DeskShot(
        '01-add',
        () => signersWith(preview: previewWith(waitSecs: twoDays)),
        path: '/signers/change?join=1',
      ),
      DeskShot(
        '01b-still-reading',
        () => signersWith(previewFails: stillReading),
        path: '/signers/change?join=1',
      ),
      DeskShot(
        '02-replace',
        () => signersWith(preview: previewWith(waitSecs: twoDays)),
        path: '/signers/change?leave=$ravi&join=1',
      ),
      DeskShot(
        '03-remove',
        () => signersWith(
          preview: previewWith(everyone: true, waitSecs: twoDays),
        ),
        path: '/signers/change?leave=$ravi',
      ),
      DeskShot(
        '03b-remove-fewer',
        () => signersWith(
          preview: previewWith(waitSecs: twoDays),
          vault: ThreeOfFiveState(),
        ),
        path: '/signers/change?leave=$ravi',
        act: (t) => t.tap(
          find.byWidgetPredicate(
            (w) => w is DeskHover && w.semanticsLabel == 'Fewer',
          ),
        ),
      ),
      DeskShot(
        '04-remove-stuck',
        () => signersWith(
          preview: previewWith(stuckAtOld: [stuckAfter()], waitSecs: twoDays),
          late: [lateAt()],
        ),
        path: '/signers/change?leave=$ravi',
      ),
      DeskShot(
        '05-blocked',
        () => signersWith(
          items: [waiting],
          preview: previewWith(blockers: [blocker()], waitSecs: twoDays),
        ),
        path: '/signers/change?leave=$ravi&join=1',
      ),
      DeskShot(
        '06-nine',
        () => signersWith(
          vault: NineVaultState(),
          named: longNames,
          preview: previewWith(waitSecs: twoDays),
        ),
        path: '/signers/change?leave=${eightOthers[3]}&join=1',
      ),
      DeskShot(
        '07-password',
        () => signersWith(
          asksPassword: true,
          preview: previewWith(waitSecs: twoDays),
        ),
        path: '/signers/change?leave=$ravi&join=1',
        act: (t) => _press(t, 'Propose and invite'),
      ),
      DeskShot(
        '08-invite',
        () => signersWith(changes: [changeInvited]),
        path: '/signers/change/c1/invite',
      ),
    ]);
  });

  testWidgets('computer safety words', (tester) async {
    await shootDesk(tester, 'words', [
      DeskShot(
        '01-compare',
        () => signersWith(changes: [changeWords]),
        path: _words,
      ),
      DeskShot(
        '02-differ',
        () => signersWith(changes: [changeWords]),
        path: _words,
        act: (t) => _press(t, 'They don\'t match'),
      ),
      DeskShot(
        '03-differ-on-change',
        () => signersWith(changes: [changeWords]),
        path: _path,
        act: (t) async {
          await _press(t, 'Compare safety words');
          await _press(t, 'They don\'t match');
          await _press(t, 'See the change');
        },
      ),
      DeskShot(
        '04-differ-proposer',
        () => signersWith(changes: [_mine]),
        path: _words,
        act: (t) => _press(t, 'They don\'t match'),
      ),
      DeskShot(
        '05-confirmed',
        () => signersWith(changes: [_confirmed]),
        path: _words,
      ),
      DeskShot(
        '06-waiting',
        () => signersWith(changes: [_noWords]),
        path: _words,
      ),
      DeskShot(
        '08-six',
        () => signersWith(changes: [changeSixWords]),
        path: _words,
      ),
      DeskShot(
        '07-password',
        () => signersWith(changes: [changeWords], asksPassword: true),
        path: _words,
        act: (t) => _press(t, 'We read them out. They match.'),
      ),
    ]);
  });

  testWidgets('computer joiner', (tester) async {
    await shootDesk(tester, 'join', [
      DeskShot(
        '01-waiting',
        () => signersWith(vault: JoiningVaultState(), peers: const []),
        path: '/setup',
      ),
      DeskShot(
        '02-words',
        () => signersWith(vault: JoiningVaultState()),
        path: '/setup',
      ),
      DeskShot(
        '03-words-nine',
        () => signersWith(vault: JoiningVaultState(), peers: eightPeers),
        path: '/setup',
      ),
      DeskShot(
        '15-words-six-nine',
        () => signersWith(vault: JoiningVaultState(), peers: eightPeersSix),
        path: '/setup',
      ),
      DeskShot(
        '16-newcomer-words-six',
        () => signersWith(
          vault: JoinedVaultState(total: 0),
          inEffect: false,
          peers: eightPeersSix,
        ),
        path: '/join-words',
      ),
      DeskShot(
        '04-differ',
        () => signersWith(vault: JoiningVaultState()),
        path: '/setup',
        act: (t) => pressSeen(t, 'They don\'t match'),
      ),
      DeskShot(
        '05-confirmed',
        () => signersWith(
          vault: JoiningVaultState(),
          restored: 'regular fancy about business',
          peers: eightPeers,
        ),
        path: '/setup',
      ),
      DeskShot(
        '06-over',
        () => signersWith(vault: JoiningVaultState(), over: [maya]),
        path: '/setup',
      ),
      DeskShot(
        '07-offline',
        () => signersWith(
          vault: JoiningVaultState(),
          restored: 'regular fancy about business',
          joinFails: offlineError,
        ),
        path: '/setup',
      ),
      DeskShot(
        '08-joined',
        () => signersWith(vault: JoinedVaultState(total: 0), inEffect: false),
        path: '/joined',
      ),
      DeskShot(
        '09-newcomer-home',
        () => signersWith(vault: JoinedVaultState(total: 0), inEffect: false),
      ),
      DeskShot(
        '10-newcomer-words',
        () => signersWith(
          vault: JoinedVaultState(total: 0),
          inEffect: false,
          peers: eightPeers,
        ),
        path: '/join-words',
      ),
      DeskShot(
        '11-newcomer-over',
        () => signersWith(
          vault: JoinedVaultState(total: 0),
          inEffect: false,
          over: [maya],
        ),
      ),
      DeskShot(
        '12-newcomer-receive',
        () => signersWith(vault: JoinedVaultState(total: 0), inEffect: false),
        path: '/receive',
      ),
      DeskShot(
        '13-newcomer-receive-over',
        () => signersWith(
          vault: JoinedVaultState(total: 0),
          inEffect: false,
          over: [maya],
        ),
        path: '/receive',
      ),
      DeskShot(
        '14-newcomer-receive-unknown',
        () => signersWith(vault: JoinedVaultState(total: 0), seatFails: true),
        path: '/receive',
      ),
    ]);
  });
}

final _mine = change(
  'c1',
  stage: MemberChangeStage.waitingForJoiners,
  action: MemberChangeAction.compareWords,
  joiners: [joiner()],
  canTakeBack: true,
  waitSecs: twoDays,
);
final _confirmed = change(
  'c1',
  proposer: maya,
  action: MemberChangeAction.saveAndBackUp,
  joiners: [joiner(confirmed: true)],
  waitSecs: twoDays,
);
final _noWords = change(
  'c1',
  proposer: maya,
  stage: MemberChangeStage.waitingForJoiners,
  action: MemberChangeAction.waitForJoiners,
  joiners: [joiner(words: null, state: JoinerState.invited)],
  waitSecs: twoDays,
);
