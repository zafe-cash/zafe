import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/config/network_config.dart';
import 'package:zafe/src/core/formatting/chain_day.dart';
import 'package:zafe/src/features/signers/change_model.dart';
import 'package:zafe/src/notifications/actionable.dart';
import 'package:zafe/src/rust/api/members.dart' as rust;

import 'support/fakes.dart';
import 'support/payments.dart';

const _twoDays = 172800;

ChangeInput _in(rust.MemberChangeInfo c, {String who = me}) => ChangeInput(
  change: c,
  me: who,
  names: names,
  clock: clockAt(),
  vaultName: 'Grants',
);

void main() {
  test('a change of only the number says the number', () {
    String line(int from, int to, {bool isDone = false}) => changeHeadline(
      _in(
        change(
          'c1',
          proposer: maya,
          leaving: const [],
          oldThreshold: from,
          newThreshold: to,
          stage: isDone
              ? rust.MemberChangeStage.done
              : rust.MemberChangeStage.open,
        ),
      ),
    );
    expect(line(3, 2), '2 of 3 signers to send, not 3');
    expect(line(3, 2, isDone: true), 'Now 2 of 3 signers to send, not 3');
    expect(line(2, 2), 'Same signers, new keys');
    expect(line(2, 2, isDone: true), 'Same signers, new keys');
  });

  test('a saved backup still asks for Finish, on Home too', () {
    final input = ChangeInput(
      change: change(
        'c1',
        proposer: maya,
        action: rust.MemberChangeAction.saveAndBackUp,
        joiners: [joiner(confirmed: true)],
      ),
      me: me,
      names: names,
      clock: clockAt(),
      hasNextBackup: true,
    );
    final page = changePage(input);
    expect(page.stripTitle, 'Backup saved');
    expect(page.stripBody, 'Finish tells the other signers.');
    expect(page.primary!.label, 'Finish');
    final card = changeCard(input)!;
    expect(card.title, 'Finish your new backup');
    expect(card.needsMe, isTrue);
  });

  test('headlines say who joins and leaves, and the new size', () {
    expect(
      changeHeadline(_in(change('a', joining: 1))),
      'A new signer replaces Ravi',
    );
    expect(changeHeadline(_in(change('a'))), 'Ravi leaves');
    expect(
      changeHeadline(_in(change('a', leaving: [], joining: 1))),
      'A new signer joins',
    );
    expect(
      changeHeadline(_in(change('a'), who: ravi)),
      'You stop being a signer',
    );
    expect(
      changeHeadline(_in(change('a', leaving: [ravi, maya], joining: 1))),
      'Ravi and Maya leave, a new signer joins',
    );
    expect(sizeLine(change('a', joining: 1)), 'Still 2 of 3 to send');
    expect(sizeLine(change('a')), 'To send: 2 of 3 → 2 of 2');
  });

  test('the seat count comes from the bridge, not the room', () {
    final crowded = change(
      'a',
      joining: 1,
      joiners: [
        joiner(),
        joiner(key: maya),
      ],
    );
    expect(changeHeadline(_in(crowded)), 'A new signer replaces Ravi');
  });

  test('proposer waiting for the newcomer: show the invite, may take back', () {
    final c = change(
      'a',
      stage: rust.MemberChangeStage.waitingForJoiners,
      action: rust.MemberChangeAction.waitForJoiners,
      joiners: [
        joiner(key: null, state: rust.JoinerState.invited, words: null),
      ],
      canTakeBack: true,
    );
    final mine = changePage(_in(c));
    expect(mine.stripTitle, 'Waiting for 1 to join');
    expect(
      mine.primary,
      const ChangeButton(ChangeAct.showInvite, 'Show invite'),
    );
    expect(mine.secondary, const ChangeButton(ChangeAct.takeBack, 'Take back'));
    final other = changePage(_in(c, who: maya));
    expect(other.primary, isNull);
    expect(other.stripBody, endsWith('has the invite.'));
    expect(changeCard(_in(c))!.needsMe, isFalse);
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
          joiners: [joiner(confirmed: true)],
        ),
      ),
    );
    expect(backup.primary, const ChangeButton(ChangeAct.backUp, 'Back up now'));
    final approve = changePage(
      _in(
        change(
          'a',
          action: rust.MemberChangeAction.approve,
          joiners: [joiner(confirmed: true, state: rust.JoinerState.ready)],
          ready: [me, maya, nina],
          waitSecs: _twoDays,
          approveBy: heightAt(goesOut),
        ),
      ),
    );
    expect(
      approve.primary,
      const ChangeButton(ChangeAct.approve, 'Approve the new signer'),
    );
    expect([for (final s in approve.steps) s.done], [true, true, false]);
    expect(approve.stripTitle, 'All the money moves to a new address');
    expect(approve.stripBody, contains(', about 2 days after 2 of 3 approve.'));
    expect(approve.stripBody, isNot(contains('no time to stop')));
    expect(approve.sayNo, isNull);
    expect(approve.tertiary, isNull);
  });

  test('the wait is the bridge\'s, in hours or days', () {
    expect(waitText(BigInt.zero), 'at once');
    expect(waitText(BigInt.from(3600)), 'about 1 hour later');
    expect(waitText(BigInt.from(86400)), 'about 24 hours later');
    expect(waitText(BigInt.from(_twoDays)), 'about 2 days later');
  });

  test('what moves and what stays are separate amounts', () {
    final m = changePage(
      _in(
        change(
          'a',
          action: rust.MemberChangeAction.approve,
          joining: 1,
          moving: 42.3748,
          leftBehind: 100,
        ),
      ),
    );
    expect(m.stripBody, startsWith('42.3748'));
    expect(m.stripTitle, 'The money moves to a new address');
    expect(m.stripBody, contains(', at once after 2 of 3 approve.'));
    expect(m.stripBody, contains('There is no time to stop it.'));
    expect(m.stripBody, contains('100'));
    expect(
      m.stripBody,
      endsWith('2 of the signers who stay can move it here later.'),
    );
  });

  test('money that would be stuck is said plainly, once', () {
    final c = change(
      'a',
      action: rust.MemberChangeAction.approve,
      leaving: [ravi, maya],
      joining: 1,
      moving: 0,
      leftBehind: 20,
      stuck: 20,
      lateCanFollow: false,
    );
    final stuck = changeWarnings(_in(c));
    expect(
      stuck.first,
      '20 TAZ at the old address gets stuck: after this change nobody can move it in Zafe.',
    );
    expect(
      stuck[1],
      'After this change nobody can move money sent to the old address in Zafe.',
    );
    final body = changePage(_in(c)).stripBody!;
    expect(body, startsWith('No money moves.'));
    expect(body, isNot(contains('stays')));
    expect(changeWarnings(_in(change('a', joining: 1))), isEmpty);
  });

  test('something in the way: no approve, each item with its way out', () {
    final c = change(
      'a',
      action: rust.MemberChangeAction.approve,
      leaving: [ravi, maya],
      joining: 1,
      lateCanFollow: false,
      blockers: [blocker()],
    );
    final m = changePage(_in(c));
    expect(m.primary, isNull);
    expect(m.stripTitle, 'Can\'t be approved yet');
    expect(m.note, kStallNote);
    expect(changeCard(_in(c))!.needsMe, isFalse);
    BlockerLine line(rust.MemberChangeBlocker b) =>
        blockerLine(b, clock: clockAt(), approvals: 2);
    expect(line(blocker()).act, BlockerAct.openPayment);
    expect(line(blocker()).title, startsWith('Approved payment: 80'));
    final settling = line(
      blocker(
        state: rust.MemberChangeBlockerState.settling,
        clearAt: heightAt(goesOut),
      ),
    );
    expect(settling.act, BlockerAct.wait);
    expect(settling.body, contains('Done by ${dayOf(goesOut)}'));
    final coins = line(
      blocker(
        kind: rust.MemberChangeBlockerKind.tooManyCoins,
        state: rust.MemberChangeBlockerState.combineCoins,
      ),
    );
    expect(coins.act, BlockerAct.combine);
    expect(coins.body, 'Combine them first. That needs 2 approvals.');
  });

  test('money a change cuts off: how much, where, and whether it can move', () {
    List<StuckLine> lines(List<rust.LateCoinsInfo> late, {bool can = true}) =>
        stuckLines([stuckAfter()], late: late, canMove: can);
    final now = lines([lateAt()]).single;
    expect(
      now.title,
      '2 $kZcashDefaultCurrencyTicker at an old address gets stuck',
    );
    expect(now.address, oldAddress);
    expect(now.offer, StuckOffer.move);
    expect(now.body, contains('needs 2 of its signers and only 1 stays'));
    final asked = lines([lateAt(move: 'm')]).single;
    expect(asked.offer, StuckOffer.openMove);
    expect(asked.movePayment, 'm');
    for (final none in [
      lines([lateAt()], can: false),
      lines([lateAt(canSign: false)]),
      lines([lateAt(address: 'other')]),
      lines(const []),
    ]) {
      expect(none.single.offer, StuckOffer.none);
      expect(none.single.body, contains('nobody can move it in Zafe'));
    }
  });

  test('approved: the day it moves, no new payments, k can cancel', () {
    final m = changePage(
      _in(
        change(
          'a',
          stage: rust.MemberChangeStage.waiting,
          joining: 1,
          approvals: [me, maya],
          movesAt: heightAt(goesOut),
        ),
      ),
    );
    expect(m.stripTitle, 'Vault moves ${dayOf(goesOut)}');
    expect(m.stripBody, endsWith('moves. No new payments until it has.'));
    expect(m.steps, isEmpty);
    expect(m.primary, isNull);
    expect(
      m.secondary,
      const ChangeButton(
        ChangeAct.callOff,
        'Ask to cancel the change',
        quiet: true,
      ),
    );
    expect(
      m.askAgainNote,
      'Stops when 2 of 3 agree, before ${dayOf(goesOut)}. One signer alone can\'t stop it.',
    );
  });

  test('once the move is due it says moving, not a later day', () {
    final c = change(
      'a',
      stage: rust.MemberChangeStage.waiting,
      joining: 1,
      approvals: [me, maya],
      movesAt: tipHeight - 2,
    );
    expect(changePage(_in(c)).stripTitle, 'The vault is moving');
    expect(changeCard(_in(c))!.title, 'The vault is moving');
  });

  test('polling runs only while phones are awaited', () {
    expect(
      changeWaitsForPhones(
        change('a', action: rust.MemberChangeAction.waitForJoiners),
      ),
      isTrue,
    );
    expect(
      changeWaitsForPhones(
        change('a', action: rust.MemberChangeAction.compareWords),
      ),
      isTrue,
    );
    expect(
      changeWaitsForPhones(
        change('a', action: rust.MemberChangeAction.approve),
      ),
      isFalse,
    );
  });

  test('done: the switch only when the bridge says it can', () {
    final early = change(
      'a',
      stage: rust.MemberChangeStage.done,
      action: rust.MemberChangeAction.follow,
      joining: 1,
      followsAt: heightAt(goesOut),
    );
    final wait = changePage(_in(early));
    expect(wait.primary, isNull);
    expect(wait.stripTitle, kMovedTitle);
    expect(wait.stripBody, 'You can pay again from ${dayOf(goesOut)}.');
    expect(changeCard(_in(early))!.needsMe, isFalse);
    final ready = changePage(
      _in(
        change(
          'a',
          stage: rust.MemberChangeStage.done,
          action: rust.MemberChangeAction.follow,
          joining: 1,
          canFollow: true,
        ),
      ),
    );
    expect(ready.primary, const ChangeButton(ChangeAct.follow, kSwitchLabel));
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
    expect(left.headline, 'You\'re no longer a signer of Grants');
    expect(left.sub, contains(' asked on ${dayOf(proposedAt)}, and '));
    expect(left.buttons.single.act, ChangeAct.removeVault);
  });

  test('someone removed learns who asked and if their key still matters', () {
    ChangePageModel left({required bool canFollow, String proposer = maya}) =>
        changePage(
          _in(
            change(
              'a',
              proposer: proposer,
              leaving: [ravi],
              approvals: [maya, me],
              stage: rust.MemberChangeStage.done,
              action: rust.MemberChangeAction.left,
              lateCanFollow: canFollow,
            ),
            who: ravi,
          ),
        );
    expect(
      left(canFollow: true).sub,
      'Maya asked on ${dayOf(proposedAt)}, and 2 of 3 approved.',
    );
    expect(
      left(canFollow: true, proposer: ravi).sub,
      'You asked on ${dayOf(proposedAt)}, and 2 of 3 approved.',
    );
    expect(left(canFollow: true).stripBody, contains('You can remove this'));
    expect(
      left(canFollow: false).stripBody,
      startsWith('Zafe can\'t move money sent to the old address now'),
    );
  });

  test('a swap of one signer asks if it is only a new device', () {
    ({String title, String body})? line({
      bool compared = false,
      String proposer = maya,
    }) => newPhoneLine(
      _in(
        change(
          'a',
          proposer: proposer,
          leaving: [ravi],
          joining: 1,
          action: rust.MemberChangeAction.compareWords,
          joiners: [joiner(confirmed: compared)],
        ),
      ),
    );
    expect(line()!.title, 'Is it a new device for Ravi?');
    expect(line()!.body, startsWith('Call Ravi.'));
    expect(
      line(compared: true)!.title,
      'You compared words with the new signer',
    );
    expect(line(compared: true)!.body, startsWith('If Ravi didn\'t read'));
    expect(line(proposer: me), isNull);
    expect(
      newPhoneLine(_in(change('a', leaving: [ravi], proposer: maya))),
      isNull,
    );
  });

  test('removing a key that still counts says what is lost', () {
    String body({required bool isNeeded, required bool isBackedUp}) =>
        removeLeftBody(isNeeded: isNeeded, isBackedUp: isBackedUp);
    expect(
      body(isNeeded: true, isBackedUp: false),
      startsWith(
        'No backup was made on this phone. This deletes your key for good',
      ),
    );
    expect(
      body(isNeeded: true, isBackedUp: true),
      endsWith('It still counts at the old address: keep its backup.'),
    );
    expect(body(isNeeded: false, isBackedUp: true), isNot(contains('backup')));
    expect(
      body(isNeeded: false, isBackedUp: false),
      endsWith('No backup was made on this phone.'),
    );
    expect(keepBackupLine(null), 'You have a backup. Keep it.');
  });

  group('the note that says how to object', () {
    String? note(
      List<String> approvals, {
      String proposer = maya,
      String who = me,
      double moving = 100,
      double left = 0,
    }) {
      final words = changePage(
        _in(
          change(
            'a',
            action: rust.MemberChangeAction.approve,
            proposer: proposer,
            approvals: approvals,
            leftBehind: left,
            moving: moving,
          ),
          who: who,
        ),
      ).sayNo;
      return words == null ? null : [words.title, ?words.body].join('. ');
    }

    test('counts what is missing and never sends you to who approved', () {
      expect(
        note([maya]),
        'One more approval moves all the money. If this looks wrong, call Ravi before Maya. Declining only tells the others.',
      );
      expect(
        note([ravi]),
        'One more approval moves all the money. Declining only tells the others.',
      );
    });

    test('says all only when all of it moves', () {
      expect(
        note([maya], left: 2),
        startsWith('One more approval moves the money'),
      );
      expect(
        note([maya], moving: 0),
        startsWith('One more approval changes the signers'),
      );
    });

    test('is not for whoever asked or already approved', () {
      expect(note([maya], proposer: me), isNull);
      expect(note([me]), isNull);
    });
  });

  test('comparing words and asking about a new device are one card', () {
    final asked = changePage(
      _in(
        change(
          'a',
          proposer: maya,
          leaving: [ravi],
          joining: 1,
          action: rust.MemberChangeAction.compareWords,
          joiners: [joiner()],
        ),
      ),
    );
    expect(asked.stripTitle, 'Is it a new device for Ravi?');
    expect(asked.stripBody, startsWith('Call Ravi.'));
    expect(asked.primary!.act, ChangeAct.compareWords);
    expect(asked.whose, isNull);
    final compared = changePage(
      _in(
        change(
          'a',
          proposer: maya,
          leaving: [ravi],
          joining: 1,
          action: rust.MemberChangeAction.approve,
          joiners: [joiner(confirmed: true)],
        ),
      ),
    );
    expect(compared.whose!.body, startsWith('If Ravi didn\'t read'));
    expect(compared.stripTitle, isNot(contains('Is it')));
  });

  test('the one who leaves is asked like the others, without a backup', () {
    final m = changePage(
      _in(
        change(
          'a',
          action: rust.MemberChangeAction.approve,
          proposer: maya,
          joiners: [joiner(confirmed: true, state: rust.JoinerState.ready)],
          ready: [me, maya, nina],
        ),
        who: ravi,
      ),
    );
    expect(m.headline, 'A new signer replaces you');
    expect(
      [for (final s in m.steps) s.title],
      ['Compare safety words', 'Approve'],
    );
    expect(
      m.stripBody,
      endsWith('You would no longer be a signer. It can go ahead without you.'),
    );
    expect(m.primary!.act, ChangeAct.approve);
  });

  test('an ask offers Decline and Warn, and nothing to put it off', () {
    ChangePageModel page({String proposer = maya, bool canTakeBack = false}) =>
        changePage(
          _in(
            change(
              'a',
              action: rust.MemberChangeAction.saveAndBackUp,
              proposer: proposer,
              approveBy: tipHeight + 9000,
              canTakeBack: canTakeBack,
            ),
          ),
        );
    expect(page().sayNo, (
      title: 'Two more approvals move all the money',
      body:
          'If this looks wrong, call Ravi before Maya. Declining only tells the others.',
    ));
    expect(
      [for (final b in page().buttons) b.act],
      [ChangeAct.backUp, ChangeAct.decline, ChangeAct.warnOthers],
    );
    final mine = page(proposer: me, canTakeBack: true);
    expect(mine.secondary!.act, ChangeAct.takeBack);
    expect(mine.sayNo, isNull);
  });

  test('ended: taken back, cancelled and lapsed; they can be hidden', () {
    final back = change('a', stage: rust.MemberChangeStage.takenBack);
    expect(changePage(_in(back)).showsStrip, isFalse);
    expect(changePage(_in(back)).headline, 'Ravi is still a signer');
    expect(
      changePage(_in(back)).sub,
      'You took the change back. Nothing moved.',
    );
    expect(
      changePage(_in(back)).buttons.single,
      const ChangeButton(ChangeAct.putAway, 'Hide', quiet: true),
    );
    expect(changeCard(_in(back)), isNull);
    final called = changePage(
      _in(
        change(
          'a',
          stage: rust.MemberChangeStage.calledOff,
          action: rust.MemberChangeAction.approve,
          ready: [me, maya],
          approvals: [maya, ravi],
        ),
      ),
    );
    expect(called.headline, 'Ravi is still a signer');
    expect(called.sub, '2 of 3 cancelled the change. Nothing moved.');
    expect(called.stripTitle, 'If you approve again');
    expect(called.primary!.act, ChangeAct.putAway);
    expect(
      called.secondary,
      const ChangeButton(ChangeAct.approve, 'Approve again'),
    );
    expect(called.steps, isEmpty);
    final lapsed = changePage(
      _in(
        change(
          'a',
          stage: rust.MemberChangeStage.lapsed,
          action: rust.MemberChangeAction.waitForOthers,
          ready: [me, maya],
        ),
      ),
    );
    expect(lapsed.sub, 'The change didn\'t go through. Nothing moved.');
    expect(lapsed.showsStrip, isFalse);
    final away = change(
      'a',
      stage: rust.MemberChangeStage.lapsed,
      isPutAway: true,
    );
    expect(changeLive(away), isFalse);
    expect(changeCard(_in(away)), isNull);
  });

  test('a rival of a change that went ahead asks for nothing', () {
    final m = changePage(
      _in(change('a', action: rust.MemberChangeAction.nothing)),
    );
    expect(m.primary, isNull);
    expect(m.stripTitle, 'Nothing to do here');
  });

  test('the badge counts steps that wait for this phone', () {
    expect(
      changeStepsWaiting([
        change('a', action: rust.MemberChangeAction.approve),
        change(
          'b',
          action: rust.MemberChangeAction.approve,
          blockers: [blocker()],
        ),
        change('c', action: rust.MemberChangeAction.waitForOthers),
        change(
          'd',
          stage: rust.MemberChangeStage.done,
          action: rust.MemberChangeAction.follow,
        ),
        change(
          'e',
          stage: rust.MemberChangeStage.done,
          action: rust.MemberChangeAction.follow,
          canFollow: true,
        ),
        change(
          'f',
          action: rust.MemberChangeAction.compareWords,
          isPutAway: true,
        ),
      ]),
      2,
    );
  });

  test('late money: movable, asked, not this phone\'s, or stuck', () {
    rust.LateCoinsInfo late({
      bool stuck = false,
      bool canSign = true,
      String? asked,
    }) => rust.LateCoinsInfo(
      address: 't3old',
      amountZat: zat(0.5),
      holders: stuck ? 1 : 2,
      required_: 2,
      isStuck: stuck,
      canSign: canSign,
      movePayment: asked,
    );
    expect(lateTitle(late()), endsWith('is at an old address'));
    expect(lateBody(late()), '2 of you can bring it here.');
    expect(lateBody(late(asked: 'p1')), 'Its move is waiting for approvals.');
    expect(
      lateBody(late(canSign: false)),
      'Signers who were in the vault before the change can move it here.',
    );
    expect(
      lateTitle(late(stuck: true)),
      allOf(
        startsWith('Nobody can move '),
        endsWith('at an old address in Zafe'),
      ),
    );
    expect(
      lateBody(late(stuck: true)),
      'It needs 2 of its signers, and only 1 stayed.',
    );
  });
}
