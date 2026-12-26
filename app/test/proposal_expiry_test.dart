import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/features/proposals/proposal_status.dart';
import 'package:zafe/src/features/send/send_screen.dart' show zecDecimal;
import 'package:zafe/src/notifications/actionable.dart';
import 'package:zafe/src/rust/api/vault_ops.dart';

import 'support/proposals.dart' show proposal;

void main() {
  group('expiry', () {
    test('a day is 3,456 blocks', () {
      expect(blocksIn(999, 1000), 'about 1 minute');
      expect(blocksIn(1000 - 120, 1000), 'about 50 minutes');
      expect(blocksIn(1000 - 144, 1000), 'about 1 hour');
      expect(blocksIn(0, 7 * 3456), 'about 7 days');
      expect(blocksToSeconds(20, 10), 0);
    });

    test('a delayed payment asks for nothing', () {
      final waiting = proposal(
        'p',
        stage: ProposalStage.waiting,
        myVote: MyVote.approved,
        expiryHeight: 9000,
        sendsAtHeight: 3456,
      );
      expect(needsMyAction(waiting, height: 0), isFalse);
      for (final stage in [ProposalStage.expired, ProposalStage.cantTellYet]) {
        expect(needsMyAction(proposal('p', stage: stage)), isFalse);
      }
    });

    test('past their height, proposals need no action', () {
      final items = [
        proposal('a', expiryHeight: 1000),
        proposal('b', stage: ProposalStage.approved, expiryHeight: 1000),
      ];
      expect(actionableCount(items, height: 999), 2);
      expect(actionableCount(items, height: 1000), 0);
      expect(actionableCount(items), 2);
    });
  });

  test('needs you: what this member must do, and nothing else', () {
    final vote = proposal('a');
    final voted = proposal('b', myVote: MyVote.approved);
    final send = proposal(
      'c',
      stage: ProposalStage.approved,
      myVote: MyVote.approved,
    );
    final expired = proposal('e', expiryHeight: 10);
    expect(needsMyAction(vote), isTrue);
    expect(needsMyAction(voted), isFalse);
    expect(needsMyAction(send), isTrue);
    expect(needsMyAction(expired, height: 10), isFalse);
  });

  test('propose again fills the amount field with plain decimal ZEC', () {
    expect(zecDecimal(BigInt.from(150000000)), '1.5');
    expect(zecDecimal(BigInt.from(100000000)), '1');
    expect(zecDecimal(BigInt.one), '0.00000001');
    expect(zecDecimal(BigInt.zero), '0');
  });
}
