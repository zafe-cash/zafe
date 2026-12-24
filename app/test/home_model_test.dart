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
    final old = {'a', 'b', 'c'};
    final items = inProgress(
      [open, waits, ready],
      clock: clockAt(),
      atOldAddress: old,
    );
    expect(items.map((i) => i.proposalId), ['a', 'b', 'c']);
    for (final item in items) {
      expect(item.detail, contains(kFromOldAddress));
    }
    expect(actionableCount([open, ready]), 2);
    expect(actionableCount([open, ready], atOldAddress: old), 0);
    expect(
      heldLine(
        _balance(),
        [waits],
        clock: clockAt(),
        me: me,
        atOldAddress: old,
      ),
      isNot(contains('until')),
    );
  });

  test('held line leads with what is free and says until when', () {
    expect(
      heldLine(_balance(), [waiting], clock: clockAt(), me: me),
      'Only 42.3748 free until $out',
    );
    expect(
      heldLine(_balance(held: 0), [waiting], clock: clockAt(), me: me),
      isNull,
    );
  });

  test('held for my own unapproved-by-others payment reads as set aside', () {
    final mine = pay('m', author: me, approvals: [me]);
    expect(
      heldLine(_balance(), [mine], clock: clockAt(), me: me),
      'Only 42.3748 free while your payment waits',
    );
  });

  test('money still settling after a cancel says when it is free', () {
    final cancelled = pay(
      'c',
      approvals: [maya, me],
      stage: rust.ProposalStage.cancelled,
      settled: now.subtract(const Duration(seconds: 10 * kBlockSeconds)),
    );
    expect(
      heldLine(_balance(), [cancelled], clock: clockAt(), me: me),
      'Only 42.3748 free for about 9 min',
    );
    expect(
      heldLine(_balance(), const [], clock: clockAt(), me: me),
      'Only 42.3748 free',
    );
  });

  test('once the wait has passed the held line runs to the expiry', () {
    final late = clockAt(goesOut.add(const Duration(hours: 2)));
    final ready = pay(
      'r',
      approvals: [maya, me],
      stage: rust.ProposalStage.approved,
    );
    expect(
      heldLine(
        rust.Balance(
          height: late.height,
          tipTimeSecs: BigInt.from(late.tipTimeSecs),
          spendableZat: zat(42.3748),
          heldZat: zat(100),
          totalZat: zat(142.3748),
        ),
        [ready],
        clock: late,
        me: me,
      ),
      'Only 42.3748 free until ${dayOf(expires)}',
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
    expect(items[2].detail, 'Q1 grants · can still go out $out');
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
    expect(items.single.title, 'Policy changes $out');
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
    expect(asks.single.who, 'Maya asks to change the policy');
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
    expect(recentDetail(cancelled), 'Q1 grants · ${momentOf(at)}');
    expect(
      recentTitle(
        pay('s', stage: rust.ProposalStage.stopped),
        me: me,
        names: names,
      ),
      'Taken back',
    );
    expect(inRecent(waiting, clockAt()), isFalse);
    expect(inRecent(cancelled, clockAt()), isTrue);
  });

  test('ask card: who, payee with memo, and the wait', () {
    final p = pay('a');
    expect(askWho(p, me: me, names: names), 'Maya asks to send');
    expect(
      askDetail(p, clockAt()),
      'Waits until $out\nTo u1k3v8m...f6d8s0a · "Q1 grants"',
    );
    final ready = pay(
      'r',
      approvals: [maya, me],
      stage: rust.ProposalStage.approved,
    );
    expect(askWho(ready, me: me, names: names), 'Ready to send');
    expect(
      askDetail(ready, clockAt()),
      startsWith('Any signer can send it before ${dayOf(expires)}'),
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
      'Still every 7 days, out after 2 days',
    );
    expect(changedParts(now, null), ['No spending policy']);
    expect(unchangedParts(now, null), startsWith('Was 50'));
    expect(changeKind(_policy(200), waits: true), PolicyChangeKind.looser);
    expect(changeKind(_policy(20), waits: false), PolicyChangeKind.stricter);
    expect(changeKind(null, waits: true), PolicyChangeKind.off);
    expect(policyShort(null), 'Off');
  });
}
