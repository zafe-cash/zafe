import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/formatting/chain_day.dart';
import 'package:zafe/src/features/payments/cancel_words.dart';
import 'package:zafe/src/features/payments/payment_page.dart' show paymentFacts;
import 'package:zafe/src/features/payments/payment_page_model.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/fakes.dart';
import 'support/payments.dart';

const _filled = PageButtonStyle.filled;
const _quiet = PageButtonStyle.quiet;
const _ghost = PageButtonStyle.ghost;

void main() {
  final out = dayOf(goesOut);
  final by = 'today, around\u00a010:00';
  final until = dayOf(expires);

  test('software elsewhere is named only one approval short', () {
    pageFor(List<String> approvals) => paymentPage(
      inputOf(
        pay(
          'a',
          waits: false,
          approvals: approvals,
          threshold: 3,
          stage: rust.ProposalStage.rejected,
        ),
      ),
    );
    expect(pageFor([maya]).approvalsWorkUntil, isNull);
    expect(pageFor([maya, ravi]).approvalsWorkUntil, isNotNull);
    expect(
      stillSendsLine(pay('a', approvals: [maya]), 'Friday'),
      startsWith('If another signer approves it in other software'),
    );
    expect(
      stillSendsLine(pay('a', approvals: [maya, ravi]), 'Friday'),
      'Other software can still send it until Friday.',
    );
  });

  test('a public address is said once, by the address', () {
    final facts = paymentFacts(
      inputOf(pay('a')),
      checked: rust.ReviewInfo(
        verified: true,
        problem: '',
        feeZat: BigInt.from(10000),
        changeZat: BigInt.zero,
        isPublic: true,
        waits: false,
      ),
      past: null,
      mined: null,
      hide: false,
    );
    expect(facts.map((f) => f.$1), isNot(contains('Public address')));
  });

  test('a cancel says what it still needs', () {
    String warning(List<String> approvals, int threshold) =>
        cancelWarning(pay('a', approvals: approvals, threshold: threshold), me);
    expect(warning([maya, me], 2), startsWith('It can still go out until'));
    expect(warning([maya], 2), startsWith('It can still go out until'));
    expect(
      warning([maya], 3),
      'Zafe won\'t send it. The cancel isn\'t final until another signer\'s device signs it.',
    );
    expect(warning([], 3), contains('until 2 more signers\' devices sign it.'));
  });

  test('the limit adds up what was already counted', () {
    String reason(num amount, num counted) => limitReason(
      zat(amount),
      zat(counted),
      policy50,
      fallback: policyLine(policy50),
    ).replaceAll('\u00a0', ' ');
    expect(reason(40, 18.5), contains('already counted, this is 58.5'));
    expect(reason(80, 18.5), startsWith('Over 50'));
    expect(limitLeft(policy50, zat(18.5)), startsWith('31.5'));
    expect(limitLeft(policy50, zat(50)), contains('used up'));
  });

  test('dates are days, with the hour only in the last 24 hours', () {
    final clock = clockAt();
    expect(clock.day(heightAt(goesOut)), out);
    expect(clock.day(heightAt(approveBy)), 'tomorrow, around\u00a010:00');
    expect(
      clockAt(DateTime(2026, 12, 23, 7)).day(
        heightAt(approveBy) -
            heightAt(DateTime(2026, 12, 23, 7)) +
            heightAt(DateTime(2026, 12, 23, 7)),
      ),
      by,
    );
    final behind = ChainClock(
      height: tipHeight,
      tipTimeSecs: secs(now).toInt(),
      now: now.add(const Duration(hours: 1)),
    );
    expect(behind.day(heightAt(goesOut)), 'about $out');
  });

  test('my proposal that waits, collecting approvals', () {
    final m = paymentPage(inputOf(pay('a', author: me, approvals: [me])));
    expect(m.title, 'Proposed');
    expect(m.nextTitle, 'Needs 1 more approval');
    expect(m.nextBody, 'By tomorrow, around\u00a010:00. Would go out $out.');
    expect(m.buttons, const [
      PageButton(PageAct.tellThem, _quiet),
      PageButton(PageAct.cancel, _ghost),
    ]);
    expect(m.struck, isFalse);
  });

  test('my proposal within the limit can be taken back', () {
    final m = paymentPage(
      inputOf(pay('a', author: me, approvals: [me], waits: false)),
    );
    expect(m.nextBody, 'Goes out when Maya or Ravi approves.');
    expect(m.buttons, const [
      PageButton(PageAct.tellThem, _quiet),
      PageButton(PageAct.takeBack, _ghost),
    ]);
  });

  test('no take back once someone else approved', () {
    final p = pay('a', author: me, approvals: [me, maya], waits: false);
    final three = rust.ProposalInfo(
      id: p.id,
      author: p.author,
      isMine: true,
      payments: p.payments,
      totalZat: p.totalZat,
      stage: p.stage,
      approvals: p.approvals,
      rejections: p.rejections,
      myVote: p.myVote,
      threshold: 3,
      rejectionThreshold: 1,
      createdAt: p.createdAt,
      expiryHeight: p.expiryHeight,
      holdsZat: p.holdsZat,
      steps: p.steps,
      cancelSigners: p.cancelSigners,
      sentAnyway: false,
      oneMemberCancels: false,
      competesWith: const [],
      nobodyAskedToCancel: false,
    );
    expect(paymentPage(inputOf(three)).buttons, const [
      PageButton(PageAct.tellThem, _quiet),
    ]);
  });

  test('my own approval is missing', () {
    final m = paymentPage(inputOf(pay('a', author: me, approvals: [])));
    expect(m.nextTitle, 'Not approved by you yet');
    expect(m.buttons, const [PageButton(PageAct.approve, _filled)]);
  });

  test('I declined and can change my mind', () {
    final m = paymentPage(inputOf(pay('a', rejections: [me])));
    expect(m.title, 'Proposed');
    expect(m.nextTitle, 'Ravi can still approve it');
    expect(m.buttons, const [
      PageButton(PageAct.cancel, _quiet),
      PageButton(PageAct.approveInstead, _ghost),
    ]);
  });

  test('declined by enough is closed with no button', () {
    final m = paymentPage(
      inputOf(
        pay(
          'a',
          stage: rust.ProposalStage.rejected,
          rejections: [ravi, me],
          waits: false,
        ),
      ),
    );
    expect(m.title, 'Declined');
    expect(m.nextTitle, 'Declined by Ravi and you');
    expect(m.nextBody, kWontSend);
    expect(m.approvalsWorkUntil, until);
    expect(m.buttons, isEmpty);
    expect(m.struck, isFalse);
  });

  test('not approved in time: propose again says whether it replaces', () {
    final p = pay(
      'a',
      author: me,
      approvals: [me, maya],
      threshold: 3,
      stage: rust.ProposalStage.notApproved,
    );
    final m = paymentPage(inputOf(p, replacesOld: true));
    expect(m.title, 'Not approved');
    expect(m.nextTitle, 'Not approved in time');
    expect(m.note, kReplacesNote);
    expect(m.buttons, const [
      PageButton(PageAct.proposeAgain, _filled),
      PageButton(PageAct.cancel, _ghost),
    ]);
    expect(
      paymentPage(inputOf(p, replacesOld: false)).note,
      'A new one doesn\'t replace it.',
    );
    expect(paymentPage(inputOf(p)).note, isNull);
  });

  test('taken back is never called stopped and is not struck', () {
    final m = paymentPage(
      inputOf(
        pay(
          'a',
          author: me,
          approvals: [me],
          waits: false,
          stage: rust.ProposalStage.stopped,
          steps: [step(rust.ProposalStep.takenBack, me, now)],
        ),
      ),
    );
    expect(m.title, 'Taken back');
    expect(m.nextTitle, 'You took it back');
    expect(m.struck, isFalse);
    expect(m.buttons, const [PageButton(PageAct.proposeAgain, _quiet)]);
  });

  test('waiting: any signer can cancel, never the filled button', () {
    final m = paymentPage(
      inputOf(
        pay('a', approvals: [maya, me], stage: rust.ProposalStage.waiting),
      ),
    );
    expect(m.title, 'Waiting');
    expect(m.nextTitle, 'Goes out $out');
    expect(
      m.nextBody,
      'A signer\'s device sends it. If none has, open Zafe before $until.',
    );
    expect(m.note, '$kAnyCanCancel $kCancelTakes');
    expect(m.ring, isNotNull);
    expect(m.buttons, const [PageButton(PageAct.cancel, _quiet)]);
  });

  test('a cancel no server took offers Try again and another server', () {
    final m = paymentPage(
      inputOf(
        pay('a', approvals: [maya, me], stage: rust.ProposalStage.waiting),
        cancelFailed: const CancelFailure(why: 'No connection.'),
      ),
    );
    expect(m.alert!.title, kCancelNotThrough);
    expect(
      m.alert!.body,
      'No connection. The payment still goes out $out. '
      'Try another Zcash server, or ask Maya or Ravi to cancel it.',
    );
    expect(m.buttons, const [
      PageButton(PageAct.retryCancel, _filled),
      PageButton(PageAct.pickServer, _quiet),
    ]);
  });

  test('a cancel already in the log needs the others only to open Zafe', () {
    final m = paymentPage(
      inputOf(
        pay(
          'a',
          approvals: [maya, me],
          stage: rust.ProposalStage.cancelling,
          cancelSigners: [me, maya],
        ),
        cancelFailed: const CancelFailure(why: 'No answer.'),
      ),
    );
    expect(
      m.alert!.body,
      'No answer. Try another Zcash server, or ask Maya or Ravi to open Zafe: it sends the cancel too.',
    );
  });

  test('a cancel the others cannot see yet asks them to cancel too', () {
    final m = paymentPage(
      inputOf(
        pay(
          'a',
          approvals: [maya, me],
          stage: rust.ProposalStage.cancelling,
          canceller: me,
          cancelSigners: [me, maya],
        ),
        cancelFailed: const CancelFailure(why: 'No answer.'),
        isServerDown: true,
      ),
    );
    expect(m.nextBody, contains('once the server is back'));
    expect(
      m.alert!.body,
      'No answer. Try another Zcash server, or ask Maya or Ravi to cancel it.',
    );
  });

  test('money that may have moved is never called moved', () {
    final m = paymentPage(
      inputOf(
        pay('a', approvals: [maya, me], stage: rust.ProposalStage.waiting),
        cancelFailed: const CancelFailure(mayBeOut: true),
      ),
    );
    expect(m.alert!.title, 'Checking whether it already went out');
    expect(
      m.alert!.body,
      'The payment or another cancel may have gone through first.',
    );
    expect(m.buttons, const [
      PageButton(PageAct.checkNow, _filled),
      PageButton(PageAct.retryCancel, _quiet),
    ]);
  });

  test('cancelling that needs another phone names whose', () {
    final mine = paymentPage(
      inputOf(
        pay(
          'a',
          author: me,
          approvals: [me],
          stage: rust.ProposalStage.cancelling,
          cancelSigners: [me],
        ),
      ),
    );
    expect(mine.title, 'Cancelling');
    expect(mine.nextTitle, 'Waiting for Maya\'s or Ravi\'s device');
    expect(
      mine.nextBody,
      'Zafe won\'t send it. The cancel isn\'t final until Zafe runs there.',
    );
    expect(mine.note, startsWith('Zafe checks by itself. Tell them only'));
    expect(mine.note, isNot(contains('only one of the two')));
    expect(mine.buttons, const [
      PageButton(PageAct.tellThem, _quiet),
      PageButton(PageAct.proposeAgain, _ghost, enabled: false),
    ]);
    final approvedByOthers = paymentPage(
      inputOf(
        pay(
          'a',
          author: me,
          approvals: [me, maya],
          stage: rust.ProposalStage.cancelling,
          cancelSigners: [me],
        ),
      ),
    );
    expect(approvedByOthers.buttons, mine.buttons);
  });

  test('cancelling with enough signatures offers nothing', () {
    final m = paymentPage(
      inputOf(
        pay(
          'a',
          approvals: [maya, me],
          stage: rust.ProposalStage.cancelling,
          cancelSigners: [me, maya],
        ),
      ),
    );
    expect(m.nextTitle, 'Not confirmed yet');
    expect(m.nextBody, 'It can still go out $out.');
    expect(m.buttons, isEmpty);
    expect(m.struck, isFalse);
  });

  test('my cancelled payment is proposed again once the cancel confirms', () {
    PaymentPageModel page(List<String> signers) => paymentPage(
      inputOf(
        pay(
          'a',
          author: me,
          approvals: [maya, me],
          stage: rust.ProposalStage.cancelling,
          cancelSigners: signers,
        ),
      ),
    );
    const later = PageButton(PageAct.proposeAgain, _ghost, enabled: false);
    expect(page([me, maya]).note, kAgainAfterCancel);
    expect(page([me, maya]).buttons, const [later]);
    expect(page([me]).buttons.last, later);
    expect(page([me]).note, contains('once the cancel confirms'));
  });

  test('propose again waits while another cancel is on its way', () {
    final blocker = pay(
      'b',
      amount: 15,
      author: ravi,
      stage: rust.ProposalStage.cancelling,
      cancelSigners: [me],
    );
    final mine = pay(
      'a',
      author: me,
      approvals: [me],
      waits: false,
      stage: rust.ProposalStage.notApproved,
    );
    final m = paymentPage(
      inputOf(mine, all: [mine, blocker], cancelFirst: 'b'),
    );
    expect(m.buttons, const [
      PageButton(PageAct.proposeAgain, _filled, enabled: false),
    ]);
    expect(m.note, contains('15'));
    expect(m.note, contains('needs another signer\'s device'));
    expect(m.note, contains('You can propose again once that confirms.'));
    expect(paymentPage(inputOf(mine)).buttons.single.enabled, isTrue);
  });

  test('a payment at the old address: no approval, its cancel stays', () {
    PaymentPageModel page(rust.ProposalInfo p) =>
        paymentPage(inputOf(atOld(p)));
    final open = page(pay('a'));
    expect(open.nextTitle, 'Can\'t be approved any more');
    expect(open.buttons, const [PageButton(PageAct.cancel, _quiet)]);
    expect(page(pay('a', waits: false)).buttons, isEmpty);
    expect(
      page(pay('a', author: me, approvals: [me], waits: false)).buttons,
      const [PageButton(PageAct.proposeAgain, _filled)],
    );
    final waiting = page(
      pay('a', approvals: [maya, me], stage: rust.ProposalStage.waiting),
    );
    expect(waiting.nextTitle, 'Goes out $out');
    expect(waiting.nextBody, startsWith(kPaysFromOldAddress));
    expect(waiting.buttons, const [PageButton(PageAct.cancel, _quiet)]);
    final ready = page(
      pay('a', approvals: [maya, me], stage: rust.ProposalStage.approved),
    );
    expect(ready.buttons, const [PageButton(PageAct.cancel, _quiet)]);
    final cancelling = page(
      pay(
        'a',
        approvals: [maya, me],
        stage: rust.ProposalStage.cancelling,
        cancelSigners: [me],
      ),
    );
    expect(cancelling.nextTitle, 'Waiting for another signer\'s device');
    expect(cancelling.nextBody, endsWith(kPaysFromOldAddress));
  });

  test('cancelled says so only with the confirmed time', () {
    final at = DateTime(2026, 12, 23, 14, 31);
    final m = paymentPage(
      inputOf(
        pay(
          'a',
          approvals: [maya, me],
          stage: rust.ProposalStage.cancelled,
          canceller: me,
          settled: at,
          spender: const rust.SpenderInfo(
            kind: rust.SpenderKind.itsCancel,
            id: 'c',
          ),
        ),
      ),
    );
    expect(m.title, 'Cancelled');
    expect(m.nextTitle, 'It can\'t go out');
    expect(m.nextBody, 'Cancelled ${momentOf(at)}.');
    expect(m.struck, isTrue);
    expect(m.buttons, const [PageButton(PageAct.proposeAgain, _quiet)]);
  });

  test('a cancel claims no more than the servers showed', () {
    PaymentPageModel page(rust.ServerDoubt? doubt, {bool isPast = false}) =>
        paymentPage(
          inputOf(
            pay(
              'a',
              stage: rust.ProposalStage.cancelled,
              settled: now,
              doubt: doubt,
            ),
            clock: isPast
                ? clockAt(expires.add(const Duration(days: 1)))
                : null,
          ),
        );
    final one = page(rust.ServerDoubt.oneServer);
    expect(one.title, 'Cancelled');
    expect(one.nextTitle, 'One Zcash server confirmed it');
    expect(
      one.nextBody,
      endsWith('the payment could still go out until ${dayOf(expires)}.'),
    );
    final late = page(rust.ServerDoubt.oneServer, isPast: true);
    expect(late.nextBody, endsWith('the payment could still go out.'));
    final differs = page(rust.ServerDoubt.secondDiffers);
    expect(differs.nextTitle, kServersDiffer);
    expect(differs.nextBody, endsWith(kSecondShowsItSent));
    expect(page(null).nextTitle, 'It can\'t go out');
  });

  test('a sent payment another server lacks says so', () {
    final m = paymentPage(
      inputOf(
        pay(
          'a',
          stage: rust.ProposalStage.sent,
          settled: now,
          doubt: rust.ServerDoubt.secondDiffers,
        ),
      ),
    );
    expect(m.alert!.title, kServersDiffer);
  });

  test('paying again says until when the first may still go out', () {
    final clock = clockAt(now);
    final until = heightAt(expires);
    expect(
      waitsForTheFirst(clock, until, asksASecond: true),
      'Zafe can\'t rule out that both go out. You can propose this after ${dayOf(expires)}, or once a second Zcash server confirms the cancel.',
    );
    expect(
      waitsForTheFirst(clock, until, asksASecond: false),
      endsWith('after ${dayOf(expires)}.'),
    );
    expect(
      waitsForTheFirst(clock, clock.height, asksASecond: true),
      kTakeBackTheOther,
    );
  });

  test('a cancel that waits for days says since when, not 15 minutes', () {
    final asked = now.subtract(const Duration(days: 2));
    final m = paymentPage(
      inputOf(
        pay(
          'a',
          stage: rust.ProposalStage.cancelling,
          cancelSigners: [maya],
          canceller: maya,
          steps: [step(rust.ProposalStep.cancelAsked, maya, asked)],
        ),
      ),
    );
    expect(m.nextBody, contains('It was asked ${dayOf(asked)}.'));
    expect(m.nextBody, isNot(contains('15 minutes')));
    expect(m.nextBody, isNot(contains('can still go out')));
  });

  test('cancelled with nobody asking warns and offers nothing', () {
    final m = paymentPage(
      inputOf(
        pay(
          'a',
          approvals: [maya, me],
          stage: rust.ProposalStage.cancelled,
          nobodyAsked: true,
        ),
      ),
    );
    expect(m.alert!.title, 'No signer has said they cancelled this');
    expect(m.alert!.body, endsWith('Ask Maya and Ravi.'));
    expect(m.buttons, isEmpty);
  });

  test('only the vault says a payment expired, never the height alone', () {
    final byStage = paymentPage(
      inputOf(pay('a', stage: rust.ProposalStage.expired)),
    );
    expect(byStage.title, 'Expired');
    expect(byStage.nextTitle, 'Not sent in time');
    expect(byStage.nextBody, 'Expired $until.');
    expect(byStage.struck, isTrue);
    final late = clockAt(expires.add(const Duration(hours: 1)));
    for (final p in [
      pay('a', approvals: [maya, me]),
      pay('a', approvals: [maya, me], stage: rust.ProposalStage.approved),
      pay('a', approvals: [maya, me], stage: rust.ProposalStage.cantTellYet),
    ]) {
      final m = paymentPage(inputOf(p, clock: late));
      expect(m.title, 'Can\'t tell yet');
      expect(m.nextTitle, 'It may have gone out');
      expect(m.struck, isFalse);
      expect([for (final b in m.buttons) b.act], [PageAct.pickServer]);
    }
    final short = paymentPage(
      inputOf(pay('a', stage: rust.ProposalStage.cantTellYet), clock: late),
    );
    expect(short.nextTitle, 'Its time is over');
  });

  test('an expired payment says for how long it counts to the limit', () {
    PaymentPageInput late(
      int? blocks, {
      bool waits = false,
      bool limit = true,
    }) => inputOf(
      pay(
        'a',
        waits: waits,
        stage: rust.ProposalStage.expired,
        mayGoOutUntil: blocks == null ? null : tipHeight + blocks,
      ),
      hasLimit: limit,
    );
    expect(countedStill(late(450)), 'about 3 hours');
    expect(countedStill(late(4000)), '', reason: 'nobody knows how long');
    expect(countedStill(late(null)), isNull);
    expect(countedStill(late(450, limit: false)), isNull);
    expect(countedStill(late(450, waits: true)), isNull);
  });

  test('lost to another payment names it and when', () {
    final at = DateTime(2026, 12, 22, 16, 5);
    final other = pay('b', amount: 15, author: ravi, waits: false);
    final m = paymentPage(
      inputOf(
        pay(
          'a',
          amount: 30,
          author: me,
          approvals: [me],
          waits: false,
          stage: rust.ProposalStage.lost,
          settled: at,
          spender: const rust.SpenderInfo(
            kind: rust.SpenderKind.payment,
            id: 'b',
          ),
        ),
        all: [other],
      ),
    );
    expect(m.title, 'Not sent');
    expect(m.nextBody, startsWith('Ravi\'s 15'));
    expect(m.nextBody, endsWith('went out instead, ${momentOf(at)}.'));
    expect(m.buttons, const [PageButton(PageAct.proposeAgain, _filled)]);
  });

  test('dropped by a change of signers says so and names no payment', () {
    final at = DateTime(2026, 12, 24, 10, 2);
    final m = paymentPage(
      inputOf(
        pay(
          'a',
          author: me,
          approvals: [me],
          stage: rust.ProposalStage.lost,
          settled: at,
          spender: const rust.SpenderInfo(
            kind: rust.SpenderKind.memberChange,
            id: 'move',
          ),
        ),
      ),
    );
    expect(m.title, 'Not sent');
    expect(m.nextBody, 'Dropped when the signers changed, ${momentOf(at)}.');
    expect(m.alert, isNull);
    expect(m.buttons, const [PageButton(PageAct.proposeAgain, _filled)]);
  });

  test('money that left another way is an alert with no button', () {
    final m = paymentPage(
      inputOf(
        pay(
          'a',
          approvals: [maya, me],
          stage: rust.ProposalStage.lost,
          settled: DateTime(2026, 12, 23, 14, 31),
          spender: const rust.SpenderInfo(
            kind: rust.SpenderKind.unknown,
            id: 'x',
          ),
        ),
        unapproved: spent('x', left: 100),
      ),
    );
    expect(m.alert!.title, '100 TAZ was sent without approval in Zafe');
    expect(
      m.alert!.body,
      'On Dec\u00a023, 14:31. It used this payment\'s money, so this one can\'t go out. Call Maya and Ravi now.',
    );
    expect(m.alert!.isFirst && m.alert!.isUrgent, isTrue);
    expect(m.buttons, isEmpty);
  });

  test('ready to send', () {
    final m = paymentPage(
      inputOf(
        pay('a', approvals: [maya, me], stage: rust.ProposalStage.approved),
      ),
    );
    expect(m.title, 'Ready to send');
    expect(m.nextTitle, 'Approved, but no device has sent it yet');
    expect(
      m.nextBody,
      'Any signer can send it now. After $until it can\'t go out.',
    );
    expect(m.buttons, const [
      PageButton(PageAct.sendNow, _filled),
      PageButton(PageAct.cancel, _ghost),
    ]);
  });

  test('sending says not confirmed and has no button', () {
    final at = DateTime(2026, 12, 24, 10, 2);
    final m = paymentPage(
      inputOf(
        pay(
          'a',
          approvals: [maya, me],
          stage: rust.ProposalStage.sending,
          steps: [step(rust.ProposalStep.sent, me, at)],
        ),
      ),
    );
    expect(m.title, 'Sending');
    expect(m.nextBody, 'Sent ${momentOf(at)}. Not confirmed yet.');
    expect(m.buttons, isEmpty);
  });

  test('sent anyway warns', () {
    final m = paymentPage(
      inputOf(
        pay(
          'a',
          approvals: [maya, me],
          stage: rust.ProposalStage.sent,
          sentAnyway: true,
        ),
      ),
    );
    expect(m.title, 'Sent anyway');
    expect(m.alert!.title, endsWith('went out'));
  });

  test('a competing pair says only one can go out', () {
    final other = pay('b', amount: 15, author: ravi, waits: false);
    final m = paymentPage(
      inputOf(
        pay(
          'a',
          amount: 30,
          author: me,
          approvals: [me],
          waits: false,
          competesWith: ['b'],
        ),
        all: [other],
      ),
    );
    expect(m.nextBody, startsWith('Only this or Ravi\'s 15'));
    expect(m.buttons, const [
      PageButton(PageAct.tellThem, _quiet),
      PageButton(PageAct.takeBack, _ghost),
    ]);
  });

  test('history lists what happened with times, and the confirmed cancel', () {
    final lines = paymentHistory(
      inputOf(
        pay(
          'a',
          approvals: [maya, me],
          stage: rust.ProposalStage.cancelled,
          settled: DateTime(2026, 12, 23, 14, 31),
          spender: const rust.SpenderInfo(
            kind: rust.SpenderKind.itsCancel,
            id: 'c',
          ),
          steps: [
            step(rust.ProposalStep.approved, maya, proposedAt),
            step(rust.ProposalStep.approved, me, now),
            step(
              rust.ProposalStep.cancelAsked,
              me,
              DateTime(2026, 12, 23, 14, 20),
            ),
            step(
              rust.ProposalStep.cancelSigned,
              maya,
              DateTime(2026, 12, 23, 14, 21),
            ),
          ],
        ),
      ),
    );
    expect(
      [for (final l in lines) l.title],
      [
        'Proposed by Maya',
        'Approved by Maya',
        'You approved',
        'You asked to cancel',
        'Cancelled for good',
      ],
    );
    expect(lines.last.failed, isFalse);
    expect(lines.every((l) => l.at != null), isTrue);
  });

  test('Hide amounts masks every amount a line carries', () {
    final other = pay('b', amount: 15, author: ravi, waits: false);
    final lost = pay(
      'a',
      amount: 30,
      author: me,
      approvals: [me],
      waits: false,
      stage: rust.ProposalStage.lost,
      spender: const rust.SpenderInfo(kind: rust.SpenderKind.payment, id: 'b'),
    );
    final hidden = PaymentPageInput(
      proposal: lost,
      me: me,
      members: members3,
      names: names,
      clock: clockAt(),
      all: [other],
      hideAmounts: true,
    );
    expect(paymentPage(hidden).nextBody, isNot(contains('15')));
    final gone = PaymentPageInput(
      proposal: pay(
        'g',
        approvals: [maya, me],
        stage: rust.ProposalStage.lost,
        spender: const rust.SpenderInfo(
          kind: rust.SpenderKind.unknown,
          id: 'x',
        ),
      ),
      me: me,
      members: members3,
      names: names,
      clock: clockAt(),
      hideAmounts: true,
      unapproved: spent('x', left: 100),
    );
    expect(paymentPage(gone).alert!.body, isNot(contains('100')));
    expect(paymentPage(gone).alert!.title, contains('without approval'));
  });

  test('a replaced payment isn\'t called unapproved without the history', () {
    final gone = PaymentPageInput(
      proposal: pay(
        'g',
        approvals: [maya, me],
        stage: rust.ProposalStage.lost,
        spender: const rust.SpenderInfo(
          kind: rust.SpenderKind.unknown,
          id: 'x',
        ),
      ),
      me: me,
      members: members3,
      names: names,
      clock: clockAt(),
      unapproved: spent('x', left: 100),
      hasReadHistory: false,
    );
    final alert = paymentPage(gone).alert!;
    expect(alert.title, contains('left the vault'));
    expect('${alert.title} ${alert.body}', isNot(contains('approval')));
  });

  test('a declined payment that waits can still be cancelled', () {
    final m = paymentPage(
      inputOf(
        pay('a', stage: rust.ProposalStage.rejected, rejections: [ravi, me]),
      ),
    );
    expect(m.buttons, const [PageButton(PageAct.cancel, _quiet)]);
    final mine = paymentPage(
      inputOf(
        pay(
          'a',
          author: me,
          approvals: [me],
          waits: false,
          stage: rust.ProposalStage.rejected,
          rejections: [ravi, maya],
        ),
      ),
    );
    expect(mine.buttons, const [PageButton(PageAct.proposeAgain, _ghost)]);
  });

  test('a batch with one new address is flagged as a first payment', () {
    final sent = pay(
      'old',
      stage: rust.ProposalStage.sent,
      approvals: [maya, me],
    );
    final batch = pay(
      'b',
      payments: [
        rust.PaymentInfo(address: payee, amountZat: zat(1), memo: ''),
        rust.PaymentInfo(address: 'u1new', amountZat: zat(2), memo: ''),
      ],
    );
    final model = requestModel(
      inputOf(batch, all: [sent, batch]),
      review: null,
    );
    expect(model.newPayees, {'u1new'});
    expect(
      model.firstLine,
      '1 of 2 is a first payment. Ask Maya if the payee confirmed it on a call.',
    );
  });

  test('a payment held by the move names who can still propose it', () {
    String? line({required bool isAuthorLeaving}) => requestModel(
      inputOf(pay('a')),
      review: reviewOk(),
      isMoving: true,
      isAuthorLeaving: isAuthorLeaving,
    ).line;
    expect(line(isAuthorLeaving: false), contains('After that, Maya must'));
    expect(
      line(isAuthorLeaving: true),
      contains('After that, another signer must propose it again.'),
    );
  });

  test('paid before counts only payments sent to exactly this address', () {
    rust.ProposalInfo sent(String id, int day, {bool anyway = false}) => pay(
      id,
      memo: 'Week $day',
      stage: rust.ProposalStage.sent,
      settled: DateTime(2026, 12, day, 9),
      sentAnyway: anyway,
    );
    final near = pay(
      'near',
      payments: [
        rust.PaymentInfo(
          address: payee.replaceFirst('h5f4', 'h5f9'),
          amountZat: zat(1),
          memo: '',
        ),
      ],
      stage: rust.ProposalStage.sent,
      settled: DateTime(2026, 12, 20),
    );
    final all = [
      pay('ask'),
      sent('one', 11),
      sent('two', 18),
      sent('late', 19, anyway: true),
      near,
      pay('declined', stage: rust.ProposalStage.rejected),
      pay('waiting', stage: rust.ProposalStage.waiting),
    ];
    final model = requestModel(
      inputOf(all.first, all: all),
      review: reviewOk(),
    );
    expect(model.firstLine, isNull);
    expect(
      model.paidBefore,
      'Paid 2 times, last ${dayOf(DateTime(2026, 12, 18))}',
    );
    final known = paidBefore(all);
    expect([for (final k in known) k.times], [1, 2]);
    expect(known.last.memo, 'Week 18');
    expect(
      requestModel(inputOf(pay('x'), all: [pay('x')]), review: null).paidBefore,
      isNull,
    );
  });

  test('payments from before the signers changed count as paid', () {
    rust.EarlierPayments known(List<int> heights) => rust.EarlierPayments(
      isKnown: true,
      isUnread: false,
      payments: [
        for (final h in heights)
          rust.EarlierPayment(
            address: payee,
            amountZat: zat(1),
            minedHeight: h,
            blockTimeSecs: secs(DateTime(2026, 12, h)).toInt(),
          ),
      ],
    );
    RequestModel asked(
      rust.EarlierPayments earlier, [
      List<rust.ProposalInfo> all = const [],
    ]) => requestModel(
      inputOf(pay('a'), all: all, earlier: earlier),
      review: reviewOk(),
    );
    final before = asked(known([3, 5]));
    expect(before.firstLine, isNull);
    expect(
      before.paidBefore,
      'Paid 2 times, last ${dayOf(DateTime(2026, 12, 5))}',
    );
    final moved = atOld(pay('o', stage: rust.ProposalStage.sent));
    expect(
      asked(known([5]), [moved]).paidBefore,
      'Paid once, ${dayOf(DateTime(2026, 12, 5))}',
    );
    final elsewhere = pay(
      'e',
      stage: rust.ProposalStage.sent,
      payments: [
        rust.PaymentInfo(address: 't1elsewhere', amountZat: zat(1), memo: ''),
      ],
    );
    const unknown = rust.EarlierPayments(
      isKnown: false,
      isUnread: false,
      payments: [],
    );
    expect(
      asked(known(const []), [elsewhere]).firstLine,
      'First payment to this address. Ask Maya if the payee confirmed it on a call.',
    );
    expect(asked(unknown, [elsewhere]).firstLine, isNull);
    expect(asked(unknown, [elsewhere]).paidBefore, isNull);
  });

  test('any signer can cancel a waiting payment from the request', () {
    final model = requestModel(inputOf(pay('a')), review: reviewOk());
    expect(model.canCancel, isTrue);
    expect(model.note, 'Declining won\'t stop it.');
  });

  test('a payment that does not wait has no lone cancel', () {
    final model = requestModel(
      inputOf(pay('a', waits: false)),
      review: reviewOk(),
    );
    expect(model.canCancel, isFalse);
    expect(model.note, 'If you decline, Ravi can still approve it.');
  });

  test('what must not be approved offers no approval, and a lone cancel only '
      'where one signer can', () {
    RequestModel refused(rust.ProposalInfo p, rust.RefusalReason why) =>
        requestModel(inputOf(p), review: reviewRefused(why));
    final waits = refused(pay('a'), rust.RefusalReason.dontApprove);
    expect(waits.asksToApprove, isFalse);
    expect(waits.canCancel, isTrue);
    expect(waits.note, isNull);
    expect(waits.line, contains('could pay something this page doesn\'t show'));
    expect(waits.line, contains('Call Maya and Ravi.'));
    final now = refused(pay('a', waits: false), rust.RefusalReason.dontApprove);
    expect(now.canCancel, isFalse);
    final over = refused(pay('a'), rust.RefusalReason.over);
    expect(over.asksToApprove, isFalse);
    expect(over.canCancel, isFalse);
    expect(over.note, isNull);
    expect(over.line, contains('Nothing to do. Maya must propose it again.'));
  });

  test('a closing decline says nothing about who can still approve', () {
    for (final waits in [true, false]) {
      final model = requestModel(
        inputOf(pay('a', waits: waits, rejections: [ravi])),
        review: reviewOk(),
      );
      expect(model.note, isNull);
    }
  });
}
