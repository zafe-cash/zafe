import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/features/proposals/proposal_status.dart';
import 'package:zafe/src/features/send/send_screen.dart' show zecDecimal;
import 'package:zafe/src/notifications/vault_updates.dart';
import 'package:zafe/src/rust/api/vault_ops.dart';

import 'vault_updates_test.dart' show proposal;

void main() {
  group('expiry', () {
    final open = proposal('p', expiryHeight: 1000);

    test(
      'an unsent proposal expires once the tip reaches its expiry height',
      () {
        expect(proposalExpired(open, null), isFalse, reason: 'height unknown');
        expect(proposalExpired(open, 999), isFalse);
        expect(proposalExpired(open, 1000), isTrue);
        expect(proposalTitle(open, height: 1000), 'Expired');
        expect(proposalTitle(open, height: 999), 'Needs your approval');
      },
    );

    test(
      'finished proposals and ones without an expiry never show as expired',
      () {
        for (final stage in [
          ProposalStage.sent,
          ProposalStage.rejected,
          ProposalStage.cancelled,
        ]) {
          expect(
            proposalExpired(proposal('p', stage: stage, expiryHeight: 10), 99),
            isFalse,
          );
        }
        expect(proposalExpired(proposal('p'), 99), isFalse);
      },
    );

    test('time left reads in minutes, hours or days (25 s blocks)', () {
      expect(expiresIn(open, 999), 'about 1 minute');
      expect(expiresIn(open, 1000 - 120), 'about 50 minutes');
      expect(expiresIn(open, 1000 - 144), 'about 1 hour');
      final week = proposal('p', expiryHeight: 7 * 3456);
      expect(expiresIn(week, 0), 'about 7 days');
      expect(blocksToSeconds(20, 10), 0);
    });

    test('a delayed payment says when it sends and asks for nothing', () {
      final waiting = proposal(
        'p',
        stage: ProposalStage.waiting,
        myVote: MyVote.approved,
        expiryHeight: 9000,
        sendsAtHeight: 3456,
      );
      expect(needsMyAction(waiting, height: 0), isFalse);
      expect(sendsIn(waiting, 0), 'Sends in about 24 hours');
      expect(sendsIn(waiting, 3456), 'Sends soon');
      expect(proposalExpired(waiting, 100), isFalse);
      final expired = proposal('p', stage: ProposalStage.expired);
      expect(proposalExpired(expired, null), isTrue);
      expect(needsMyAction(expired), isFalse);
    });

    test('expired proposals need no action', () {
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
