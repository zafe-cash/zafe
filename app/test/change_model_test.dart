import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/formatting/chain_day.dart';
import 'package:zafe/src/features/signers/change_model.dart';
import 'package:zafe/src/rust/api/members.dart' as rust;

import 'support/fakes.dart';
import 'support/payments.dart';

ChangeInput _in(
  rust.MemberChangeInfo c, {
  String who = me,
  int? waitDays = 2,
}) => ChangeInput(
  change: c,
  me: who,
  names: names,
  clock: clockAt(),
  waitDays: waitDays,
  vaultName: 'Grants',
);

void main() {
  test('headlines say who joins and leaves, and the new size', () {
    expect(
      changeHeadline(_in(change('a', joiners: [joiner(key: null)]))),
      'A new signer replaces Ravi',
    );
    expect(changeHeadline(_in(change('a'))), 'Ravi leaves');
    expect(
      changeHeadline(
        _in(
          change('a', leaving: [], joiners: [joiner(key: null)], newMembers: 4),
        ),
      ),
      'A new signer joins',
    );
    expect(changeHeadline(_in(change('a'), who: ravi)), 'You leave');
    expect(sizeLine(change('a')), 'Still 2 of 3 to send');
    expect(
      sizeLine(change('a', newThreshold: 2, newMembers: 2)),
      '2 of 2 to send, now 2 of 3',
    );
  });

  test('proposer waiting for the newcomer: show the invite, may take back', () {
    final m = changePage(
      _in(
        change(
          'a',
          stage: rust.MemberChangeStage.waitingForJoiners,
          action: rust.MemberChangeAction.waitForJoiners,
          joiners: [
            joiner(key: null, state: rust.JoinerState.invited, words: null),
          ],
          canTakeBack: true,
        ),
      ),
    );
    expect(m.stripTitle, 'Waiting for 1 to join');
    expect(m.primary, const ChangeButton(ChangeAct.showInvite, 'Show invite'));
    expect(m.secondary, const ChangeButton(ChangeAct.takeBack, 'Take back'));
  });

  test('another signer waiting sees no invite button', () {
    final m = changePage(
      _in(
        change(
          'a',
          proposer: maya,
          stage: rust.MemberChangeStage.waitingForJoiners,
          action: rust.MemberChangeAction.waitForJoiners,
          joiners: [
            joiner(key: null, state: rust.JoinerState.invited, words: null),
          ],
        ),
      ),
    );
    expect(m.primary, isNull);
    expect(m.secondary, isNull);
  });

  test('words come first, then the backup, then approve', () {
    final words = changePage(
      _in(
        change(
          'a',
          action: rust.MemberChangeAction.compareWords,
          joiners: [joiner()],
        ),
      ),
    );
    expect(words.primary!.act, ChangeAct.compareWords);
    expect([for (final s in words.steps) s.done], [false, false, false]);
    final backup = changePage(
      _in(
        change(
          'a',
          action: rust.MemberChangeAction.saveAndBackUp,
          joiners: [joiner(words: null, confirmed: true)],
        ),
      ),
    );
    expect(backup.primary!.act, ChangeAct.backUp);
    expect([for (final s in backup.steps) s.done], [true, false, false]);
    final approve = changePage(
      _in(
        change(
          'a',
          action: rust.MemberChangeAction.approve,
          joiners: [joiner(words: null, confirmed: true)],
          ready: [me, maya, nina],
        ),
      ),
    );
    expect(approve.primary, const ChangeButton(ChangeAct.approve, 'Approve'));
    expect([for (final s in approve.steps) s.done], [true, true, false]);
    expect(approve.stripTitle, 'Moves when 2 of 3 approve');
    expect(approve.stripBody, startsWith('142.3748'));
    expect(approve.stripBody, contains('after the policy\'s wait of 2 days'));
  });

  test('what moves and what stays are separate amounts', () {
    final m = changePage(
      _in(
        change(
          'a',
          action: rust.MemberChangeAction.approve,
          moving: 42.3748,
          leftBehind: 100,
        ),
        waitDays: null,
      ),
    );
    expect(m.stripBody, startsWith('42.3748'));
    expect(m.stripBody, contains('moves at once.'));
    expect(m.stripBody, contains('100'));
    expect(m.stripBody, endsWith('stays for payments already approved.'));
  });

  test('money that would be stuck is said plainly', () {
    final stuck = changeWarnings(
      _in(change('a', stuck: 20, lateCanFollow: false)),
    );
    expect(stuck.single, startsWith('20'));
    expect(stuck.single, endsWith('can\'t be moved by the signers who stay.'));
    final later = changeWarnings(_in(change('a', lateCanFollow: false)));
    expect(
      later.single,
      'After this, money sent to the old address can\'t be moved.',
    );
    expect(changeWarnings(_in(change('a'))), isEmpty);
    expect(
      changeWarnings(_in(change('a', newThreshold: 2, newMembers: 2))).single,
      startsWith('Every signer must approve every payment.'),
    );
  });

  test('approved: the day it moves, no new payments, k can cancel', () {
    final m = changePage(
      _in(
        change(
          'a',
          stage: rust.MemberChangeStage.waiting,
          action: rust.MemberChangeAction.nothing,
          approvals: [me, maya],
          movesAt: heightAt(goesOut),
        ),
      ),
    );
    expect(m.stripTitle, 'Vault moves ${dayOf(goesOut)}');
    expect(m.stripBody, 'No new payments until it has moved.');
    expect(m.primary, isNull);
    expect(
      m.secondary,
      const ChangeButton(ChangeAct.callOff, 'Cancel the change (2 of 3)'),
    );
  });

  test('done: the stayer switches with a tap; the leaver is told', () {
    final stay = changePage(
      _in(
        change(
          'a',
          stage: rust.MemberChangeStage.done,
          action: rust.MemberChangeAction.follow,
        ),
      ),
    );
    expect(
      stay.primary,
      const ChangeButton(ChangeAct.follow, 'Switch to the new vault'),
    );
    final left = changePage(
      _in(
        change(
          'a',
          stage: rust.MemberChangeStage.done,
          action: rust.MemberChangeAction.left,
        ),
        who: ravi,
      ),
    );
    expect(left.headline, 'You left Grants');
    expect(left.sub, 'Your key still opens the old address. Keep your backup.');
    expect(left.primary, isNull);
    expect(left.secondary!.act, ChangeAct.removeVault);
  });

  test('the one who leaves has no steps and can\'t stop it alone', () {
    final m = changePage(
      _in(
        change('a', action: rust.MemberChangeAction.left, proposer: maya),
        who: ravi,
      ),
    );
    expect(m.headline, 'You leave');
    expect(m.steps, isEmpty);
    expect(m.stripBody, contains('One signer can\'t stop it.'));
    expect(m.primary, isNull);
  });

  test('taken back and called off say nothing moved', () {
    for (final (stage, title) in [
      (rust.MemberChangeStage.takenBack, 'Taken back'),
      (rust.MemberChangeStage.calledOff, 'Called off'),
    ]) {
      final m = changePage(_in(change('a', stage: stage)));
      expect(m.stripTitle, title);
      expect(m.stripBody, 'Nothing moved.');
      expect(m.primary, isNull);
      expect(m.secondary, isNull);
      expect(changeCard(_in(change('a', stage: stage))), isNull);
    }
  });

  test('Home card: needs me only when there is something to do', () {
    final ask = changeCard(
      _in(change('a', action: rust.MemberChangeAction.approve)),
    );
    expect(ask!.needsMe, isTrue);
    final wait = changeCard(
      _in(
        change(
          'a',
          stage: rust.MemberChangeStage.waiting,
          movesAt: heightAt(goesOut),
        ),
      ),
    );
    expect(wait!.needsMe, isFalse);
    expect(wait.title, 'Vault moves ${dayOf(goesOut)}');
  });

  test('late money: movable or stuck, with the numbers', () {
    final movable = rust.LateCoinsInfo(
      address: 't3old',
      amountZat: zat(0.5),
      holders: 2,
      required_: 2,
      isStuck: false,
    );
    expect(lateTitle(movable), endsWith('arrived at the old address'));
    final stuck = rust.LateCoinsInfo(
      address: 't3old',
      amountZat: zat(0.5),
      holders: 1,
      required_: 2,
      isStuck: true,
    );
    expect(lateTitle(stuck), endsWith('at an old address can\'t be moved'));
    expect(lateBody(stuck), 'It needs 2 of its signers. Only 1 stayed.');
  });
}
