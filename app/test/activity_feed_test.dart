import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/formatting/chain_day.dart';
import 'package:zafe/src/features/proposals/activity_feed.dart';
import 'package:zafe/src/features/proposals/activity_screen.dart';
import 'package:zafe/src/providers/sent_before_provider.dart';
import 'package:zafe/src/rust/api/vault_ops.dart';

ProposalInfo proposal(String id, int createdAt) => ProposalInfo(
  id: id,
  author: 'aa',
  isMine: false,
  payments: const [],
  totalZat: BigInt.one,
  stage: ProposalStage.sent,
  approvals: const [],
  rejections: const [],
  myVote: MyVote.none,
  threshold: 2,
  rejectionThreshold: 2,
  createdAt: BigInt.from(createdAt),
  expiryHeight: 0,
  sendsAtHeight: null,
  holdsZat: BigInt.zero,
  steps: const [],
  cancelSigners: const [],
  sentAnyway: false,
  oneMemberCancels: false,
  competesWith: const [],
  nobodyAskedToCancel: false,
);

ReceivedInfo receipt(String txid, int time, {int height = 10}) => ReceivedInfo(
  txid: txid,
  amountZat: BigInt.one,
  minedHeight: height,
  blockTimeSecs: time,
  confirmations: height == 0 ? 0 : 1,
  memo: '',
  isCoinbase: false,
);

String id(ActivityItem item) => switch (item) {
  ProposalActivity(:final proposal) => proposal.id,
  ReceivedActivity(:final received) => received.txid,
  PastPaymentActivity(:final past) => past.proposal.id,
  UnloggedActivity(:final spend) => spend.txid,
  final RelayMovedActivity m => 'moved-${m.record.logIndex}',
  PolicyLapsedActivity(:final change) => 'lapsed-${change.id}',
  SignerChangeActivity(:final change) => 'signers-${change.id}',
  PastChangeActivity(:final change) => 'switched-${change.text}',
};

void main() {
  test('merges newest first, pending receipts on top, unknown times last', () {
    final merged = mergeActivity(
      [proposal('p3', 300), proposal('p1', 100), proposal('p0', 0)],
      [receipt('pending', 0, height: 0), receipt('r2', 200), receipt('r0', 50)],
    );
    expect(merged.map(id), ['pending', 'p3', 'r2', 'p1', 'r0', 'p0']);
  });

  test('what left before a change of signers fits in by time, once', () {
    PastPayment past(String id, int at) => PastPayment(
      kind: PastKind.paid,
      proposal: proposal(id, at),
      feeZat: BigInt.one,
    );
    UnloggedSpend left(String txid, {int time = 0, int height = 0}) =>
        UnloggedSpend(
          txid: txid,
          leftZat: BigInt.one,
          minedHeight: height,
          blockTimeSecs: time,
          confirmations: 1,
          isUnapproved: true,
        );
    final now = [proposal('p3', 1000)];
    final merged = mergeActivity(
      now,
      [receipt('r2', 900)],
      before: activityBefore(
        SentBeforeState(
          payments: [past('p3', 1000), past('b1', 950), past('b0', 100)],
          unlogged: [left('gone', height: 6), left('old', time: 500)],
        ),
        now,
        clock: ChainClock(
          height: 10,
          tipTimeSecs: 1000,
          now: DateTime.fromMillisecondsSinceEpoch(1000000),
        ),
      ),
    );
    expect(merged.map(id), ['p3', 'b1', 'gone', 'r2', 'old', 'b0']);
  });

  test('pending receipts belong to this week', () {
    final now = DateTime(2026, 9, 30, 12);
    final sections = activitySections(
      mergeActivity(
        [proposal('p', DateTime(2026, 8, 3).millisecondsSinceEpoch ~/ 1000)],
        [receipt('pending', 0, height: 0)],
      ),
      now: now,
    );
    expect(sections.map((s) => s.$1), ['This week', 'August 2026']);
  });
}
