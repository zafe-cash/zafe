import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/config/network_config.dart';
import 'package:zafe/src/core/formatting/chain_day.dart';
import 'package:zafe/src/features/home/home_model.dart';
import 'package:zafe/src/features/policy/policy_words.dart';
import 'package:zafe/src/notifications/actionable.dart';
import 'package:zafe/src/rust/api/vault.dart' show SpendingPolicy;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/payments.dart';

rust.Balance _balance({num total = 142.3748, num held = 100}) => rust.Balance(
  height: tipHeight,
  tipTimeSecs: secs(now),
  spendableZat: zat(total - held),
  heldZat: zat(held),
  totalZat: zat(total),
);

SpendingPolicy _policy(num limit, {int period = 7, int delay = 1}) =>
    SpendingPolicy(limitZat: zat(limit), periodDays: period, delayDays: delay);

rust.PolicyChangeInfo _change(
  String id, {
  SpendingPolicy? policy,
  bool mine = false,
  bool accepted = false,
  bool lapsed = false,
  int? starts,
}) => rust.PolicyChangeInfo(
  id: id,
  author: maya,
  createdAt: secs(proposedAt),
  policy: policy,
  startsAtHeight: starts,
  approveByHeight: starts == null ? null : heightAt(approveBy),
  approvals: [
    rust.PolicyApprovalInfo(author: maya, at: secs(proposedAt)),
    if (mine) rust.PolicyApprovalInfo(author: me, at: secs(now)),
  ],
  approvedByMe: mine,
  accepted: accepted,
  lapsed: lapsed,
);

void main() {
  final out = dayOf(goesOut);
  final waiting = pay(
    'w',
    approvals: [maya, me],
    stage: rust.ProposalStage.waiting,
  );

  test('payments at the old address are in progress and never ask', () {
    final open = pay('a');
    final waits = pay(
      'b',
      approvals: [maya, me],
      stage: rust.ProposalStage.waiting,
    );
    final ready = pay(
      'c',
      approvals: [maya, me],
      stage: rust.ProposalStage.approved,
    );
    final items = inProgress([
      atOld(open),
      atOld(waits),
      atOld(ready),
    ], clock: clockAt());
    expect(items.map((i) => i.proposalId), ['b', 'c']);
    for (final item in items) {
      expect(item.detail, contains(kFromOldAddress));
    }
    expect(actionableCount([open, ready]), 2);
    expect(actionableCount([atOld(open), atOld(ready)]), 0);
    expect(inRecent(atOld(open), clockAt()), isTrue);
    expect(recentTitle(atOld(open), me: me, names: names), 'Not approved');
  });

  test('held line names the payment and says the rest comes back', () {
    final one = pay(
      'w',
      amount: 80,
      stage: rust.ProposalStage.waiting,
      holds: 100,
    );
    final sent = pay('s', amount: 5, stage: rust.ProposalStage.sent);
    expect(
      heldLine(_balance(), [one, sent]),
      '42.3748 to spend now. The 80 $kTicker payment ties up 100. What\'s left over comes back.',
    );
    const several =
        '42.3748 to spend now. Payments tie up 100. What\'s left over comes back.';
    expect(heldLine(_balance(), const []), several);
    expect(
      heldLine(_balance(), [pay('a', holds: 60), pay('b', holds: 40)]),
      several,
    );
    expect(heldLine(_balance(), [pay('a', holds: 60)]), several);
    expect(heldLine(_balance(held: 0), [one]), isNull);
    expect(heldLine(null, const []), isNull);
  });

  test('without a connection it says what still goes out and who stops it', () {
    String? says(
      List<rust.ProposalInfo> payments, {
      List<String> others = const ['Maya', 'Ravi'],
      bool hide = false,
      ChainClock? clock,
    }) => stillGoesOut(
      payments,
      clock: clock ?? clockAt(),
      others: others,
      hide: hide,
    );
    rust.ProposalInfo waits(String id, {num amount = 80}) =>
        pay(id, amount: amount, stage: rust.ProposalStage.waiting);
    final day = clockAt().day(waits('w').sendsAtHeight!);
    expect(says([pay('open')]), isNull);
    expect(
      says([waits('w')]),
      '80 $kTicker still goes out $day. To stop it, ask Maya or Ravi.',
    );
    expect(
      says([waits('w')], hide: true),
      'A payment still goes out $day. To stop it, ask Maya or Ravi.',
    );
    expect(
      says([waits('w'), waits('x')]),
      '2 payments still go out, the first $day. To stop them, ask Maya or Ravi.',
    );
    expect(says([waits('w')], others: []), '80 $kTicker still goes out $day.');
    expect(says([waits('w')], clock: clockAt(DateTime(2026, 12, 25))), isNull);
  });

  test('a row without a message recalls only an earlier one', () {
    rust.ProposalInfo sent(String id, String memo, int day) => pay(
      id,
      memo: memo,
      stage: rust.ProposalStage.sent,
      settled: DateTime(2026, 12, day),
    );
    final middle = sent('b', '', 10);
    final items = [sent('a', 'Rent', 5), middle, sent('c', 'Audit', 15)];
    expect(memoBefore(middle, items), 'Rent');
    expect(memoBefore(middle, [middle, sent('c', 'Audit', 15)]), isNull);
    expect(memoBefore(items.first, items), isNull);
    expect(
      recentDetail(middle, before: 'Rent').split('\n').first,
      endsWith('"Rent" before'),
    );
  });

  test('in progress: collecting, waiting, cancelling, never what needs me', () {
    final items = inProgress([
      pay('a', author: me, approvals: [me]),
      waiting,
      pay('c', approvals: [maya, me], stage: rust.ProposalStage.cancelling),
      pay('n'),
      pay('s', stage: rust.ProposalStage.sent, approvals: [maya, me]),
    ], clock: clockAt());
    expect(
      [for (final i in items) i.title],
      ['Needs 1 more approval', 'Goes out $out', 'Cancelling'],
    );
    expect(items[1].ring, isNotNull);
    expect(
      items[2].detail,
      'To u1k3v8m…f6d8s0a · "Q1 grants" · can still go out $out',
    );
  });

  test('policy: scheduled and my pending change are in progress', () {
    final policy = rust.PolicyInfo(
      height: tipHeight,
      now: _policy(50),
      countedZat: zat(18.5),
      nextHeight: heightAt(goesOut),
      next: _policy(200),
      changes: [_change('x', policy: _policy(200), mine: true, accepted: true)],
    );
    final items = inProgress(const [], clock: clockAt(), policy: policy);
    expect(items.single.title, 'Limit changes $out');
    expect(items.single.detail, startsWith('Limit 50 → 200'));
    expect(items.single.detail, endsWith('200 $kZcashDefaultCurrencyTicker'));
  });

  test('lapsed and accepted changes never ask or show as in progress', () {
    final policy = rust.PolicyInfo(
      height: tipHeight,
      now: _policy(50),
      countedZat: BigInt.zero,
      changes: [
        _change('lapsed', policy: _policy(200), lapsed: true),
        _change('mine-lapsed', policy: _policy(300), mine: true, lapsed: true),
        _change('done', policy: _policy(20), accepted: true),
        _change('open', policy: _policy(100), starts: heightAt(goesOut)),
      ],
    );
    final asks = policyAsks(policy, me: me, names: names);
    expect([for (final a in asks) a.change.id], ['open']);
    expect(asks.single.who, 'Maya asks to change the limit');
    expect(inProgress(const [], clock: clockAt(), policy: policy), isEmpty);
  });

  test('a cancel of my payment by someone else is a notice until opened', () {
    final cancelled = pay(
      'x',
      author: me,
      approvals: [me, maya],
      stage: rust.ProposalStage.cancelled,
      canceller: ravi,
    );
    final notices = cancelNotices(
      [cancelled],
      me: me,
      names: names,
      seen: const {},
    );
    expect(notices.single.title, 'Ravi cancelled your payment');
    expect(
      cancelNotices([cancelled], me: me, names: names, seen: const {'x'}),
      isEmpty,
    );
    final mine = pay(
      'y',
      author: me,
      approvals: [me, maya],
      stage: rust.ProposalStage.cancelled,
      canceller: me,
    );
    expect(
      cancelNotices([mine], me: me, names: names, seen: const {}),
      isEmpty,
    );
  });

  test('recent rows say what happened and when', () {
    final at = DateTime(2026, 12, 23, 14, 31);
    final cancelled = pay(
      'x',
      approvals: [me, maya],
      stage: rust.ProposalStage.cancelled,
      canceller: ravi,
      settled: at,
    );
    expect(recentTitle(cancelled, me: me, names: names), 'Cancelled by Ravi');
    expect(
      recentDetail(cancelled),
      'To u1k3v8m…f6d8s0a · "Q1 grants"\n${momentOf(at)}',
    );
    expect(
      recentTitle(
        pay('s', stage: rust.ProposalStage.stopped),
        me: me,
        names: names,
      ),
      'Taken back',
    );
    final unread = pay('u', stage: rust.ProposalStage.cantTellYet);
    expect(recentTitle(unread, me: me, names: names), 'Can\'t tell yet');
    expect(inRecent(unread, clockAt()), isTrue);
    expect(inRecent(waiting, clockAt()), isFalse);
    expect(inRecent(cancelled, clockAt()), isTrue);
  });

  test('ask card: who, payee with memo, and the wait', () {
    final p = pay('a');
    expect(askWho(p, me: me, names: names), 'Maya asks to send');
    expect(
      askDetail(p, clockAt()),
      'Waits until $out\nTo u1k3v8m…f6d8s0a · "Q1 grants"',
    );
    final ready = pay(
      'r',
      approvals: [maya, me],
      stage: rust.ProposalStage.approved,
    );
    expect(askWho(ready, me: me, names: names), 'Approved, not sent yet');
    expect(
      askDetail(ready, clockAt()),
      startsWith(
        'Any signer can send it now. After ${dayOf(expires)} it can\'t go out.',
      ),
    );
  });

  test('policy words: headline, the rest, looser or stricter', () {
    final now = _policy(50);
    expect(
      changedParts(now, _policy(200)).single,
      startsWith('Limit 50 \u2192 200'),
    );
    expect(
      unchangedParts(now, _policy(200)),
      'Still counted over 7 days. Larger payments still wait 2 days.',
    );
    expect(changedParts(now, null), ['Turn off the limit']);
    expect(unchangedParts(now, null), startsWith('Now 50'));
    expect(changeKind(_policy(200), waits: true), PolicyChangeKind.looser);
    expect(changeKind(_policy(20), waits: false), PolicyChangeKind.stricter);
    expect(changeKind(null, waits: true), PolicyChangeKind.off);
    expect(policyShort(null), 'Off');
  });
}
