import 'dart:typed_data';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:zafe/src/core/security/desktop_secrets.dart';
import 'package:zafe/src/core/errors/sync_failure.dart' show isServerBusy;
import 'package:zafe/src/features/proposals/set_aside.dart'
    show setAsideProvider;
import 'package:zafe/src/core/storage/member_names.dart';
import 'package:zafe/src/providers/policy_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/tx_chain_facts_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/members.dart' as members;
import 'package:zafe/src/rust/api/vault.dart' as rust;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'fakes.dart';
import 'payments.dart';

final minedFacts = rust.TxChainFacts(
  minedHeight: heightAt(DateTime(2026, 12, 19, 17, 3)),
  confirmations: 9870,
  blockTimeSecs: secs(DateTime(2026, 12, 19, 17, 3)).toInt(),
);

final bothApproved = [
  step(rust.ProposalStep.approved, maya, proposedAt),
  step(rust.ProposalStep.approved, me, now),
];

final asked = pay(
  'a',
  amount: 12.5,
  memo: 'Audit',
  holds: 20,
  steps: [bothApproved.first],
);
final waiting = pay(
  'w',
  approvals: [maya, me],
  stage: rust.ProposalStage.waiting,
  steps: bothApproved,
);
final collecting = pay(
  'c',
  author: me,
  approvals: [me],
  steps: [step(rust.ProposalStep.approved, me, proposedAt)],
);
final cancelling = pay(
  'x',
  approvals: [maya, me],
  stage: rust.ProposalStage.cancelling,
  cancelSigners: [me],
  steps: [...bothApproved, step(rust.ProposalStep.cancelAsked, me, now)],
);
final ready = pay(
  'r',
  approvals: [maya, me],
  waits: false,
  stage: rust.ProposalStage.approved,
  steps: bothApproved,
);
final sentTwo = [
  for (final (id, amount, memo, day) in [
    ('s1', 15.5, 'Translations', DateTime(2026, 12, 19, 17, 3)),
    ('s2', 3, 'Domain names', DateTime(2026, 12, 17, 15, 3)),
  ])
    pay(
      id,
      amount: amount,
      memo: memo,
      waits: false,
      approvals: [maya, me],
      stage: rust.ProposalStage.sent,
      settled: day,
      holds: 0,
      txid: '7d1c90ab4e7d1c90ab4e7d1c90ab4e7d1c90ab4e7d1c90ab4e7d1c90ab4e0011',
    ),
];

class FakePolicyActions implements PolicyActions {
  FakePolicyActions(this.calls);
  final List<String> calls;

  @override
  Future<rust.PolicyChangeQuote> quote(rust.SpendingPolicy? policy) async {
    final waits =
        policy == null ||
        policy.limitZat > policy50.limitZat ||
        policy.periodDays < policy50.periodDays ||
        policy.delayDays < policy50.delayDays;
    return rust.PolicyChangeQuote(
      startsAtHeight: waits ? heightAt(goesOut) : null,
      approveByHeight: waits ? heightAt(approveBy) : null,
    );
  }

  @override
  Future<String> propose(rust.SpendingPolicy? policy) async {
    calls.add('limit ${policy == null ? 'off' : policy.limitZat}');
    return 'new';
  }

  @override
  Future<bool> decline(String changeId) async {
    calls.add('decline limit $changeId');
    return true;
  }

  @override
  Future<void> approve(String changeId) async =>
      calls.add('approve limit $changeId');
}

rust.PolicyInfo policyNow({
  bool off = false,
  List<rust.PolicyChangeInfo> changes = const [],
  bool scheduled = false,
  num counted = 18.5,
}) => rust.PolicyInfo(
  height: tipHeight,
  now: off ? null : policy50,
  countedZat: zat(counted),
  nextHeight: scheduled ? heightAt(goesOut) : null,
  next: scheduled ? policyOf(200) : null,
  changes: changes,
);

rust.PolicyChangeInfo limitChange(
  String id, {
  rust.SpendingPolicy? policy,
  bool waits = true,
  bool mine = false,
  bool accepted = false,
  bool lapsed = false,
  List<String> declined = const [],
}) => rust.PolicyChangeInfo(
  id: id,
  author: mine ? me : maya,
  createdAt: secs(proposedAt),
  policy: policy,
  startsAtHeight: waits ? heightAt(goesOut) : null,
  approveByHeight: waits ? heightAt(approveBy) : null,
  approvals: [
    rust.PolicyApprovalInfo(author: mine ? me : maya, at: secs(proposedAt)),
  ],
  approvedByMe: mine,
  accepted: accepted,
  lapsed: lapsed,
  declined: [for (final d in declined) declineOf(d)],
);

const twoDays = 172800;
final newcomer = joiner(confirmed: true, state: members.JoinerState.ready);

final changeInvited = change(
  'c1',
  stage: members.MemberChangeStage.waitingForJoiners,
  action: members.MemberChangeAction.waitForJoiners,
  joiners: [joiner(key: null, state: members.JoinerState.invited, words: null)],
  canTakeBack: true,
  waitSecs: twoDays,
);
final changeWords = change(
  'c1',
  proposer: maya,
  stage: members.MemberChangeStage.waitingForJoiners,
  action: members.MemberChangeAction.compareWords,
  joiners: [joiner()],
  waitSecs: twoDays,
);
final changeBackup = change(
  'c1',
  proposer: maya,
  action: members.MemberChangeAction.saveAndBackUp,
  joiners: [joiner(confirmed: true, state: members.JoinerState.named)],
  waitSecs: twoDays,
);
final changeApprove = change(
  'c1',
  proposer: maya,
  action: members.MemberChangeAction.approve,
  joiners: [newcomer],
  ready: [me, maya, nina],
  approvals: [maya],
  waitSecs: twoDays,
  approveBy: heightAt(expires),
);
final changeOthers = change(
  'c1',
  action: members.MemberChangeAction.waitForOthers,
  joiners: [newcomer],
  ready: [me, maya, nina],
  approvals: [me],
  waitSecs: twoDays,
  approveBy: heightAt(expires),
);
final changeMoving = change(
  'c1',
  proposer: maya,
  stage: members.MemberChangeStage.waiting,
  joiners: [newcomer],
  ready: [me, maya, nina],
  approvals: [me, maya],
  movesAt: heightAt(goesOut),
  waitSecs: twoDays,
);
final changeLapsed = change(
  'c1',
  proposer: maya,
  stage: members.MemberChangeStage.lapsed,
  action: members.MemberChangeAction.approve,
  joiners: [newcomer],
  ready: [me, maya, nina],
  waitSecs: twoDays,
);
final changeMoved = change(
  'c1',
  proposer: maya,
  stage: members.MemberChangeStage.done,
  action: members.MemberChangeAction.follow,
  joiners: [newcomer],
  approvals: [me, maya],
  canFollow: true,
);
final changeLeft = change(
  'c1',
  proposer: maya,
  leaving: [me],
  stage: members.MemberChangeStage.done,
  action: members.MemberChangeAction.left,
  joiners: [newcomer],
);

class LinkedVaultState extends FakeVaultState {
  @override
  Uint8List? get material => null;

  @override
  Uint8List? get view => Uint8List(32);
}

final eightOthers = [
  maya,
  ravi,
  for (var i = 1; i < 7; i++)
    '${(i * 2654435761 % 4294967296).toRadixString(16).padLeft(8, '0')}'
        '${maya.substring(8)}',
];

final longNames = SignerNames(
  local: {
    maya: 'Alexandra Papadopoulou-Winterbottom',
    ravi: 'Christopher Montgomery the Third',
    for (final (i, key) in eightOthers.skip(2).indexed)
      key: 'Treasury committee member ${i + 3}',
  },
  shared: const {},
);

class NineVaultState extends FakeVaultState {
  @override
  rust.VaultSummary? get summary => rust.VaultSummary(
    vaultId: vaultId,
    name: 'International Shielded Grants Committee',
    network: 'main',
    threshold: 5,
    members: [me, ...eightOthers],
  );
}

List<Override> deskWith({
  List<rust.ProposalInfo> items = const [],
  List<String>? calls,
  VaultState? vault,
  FakeVault Function()? notifier,
  List<members.MemberChangeInfo> changes = const [],
  List<members.LateCoinsInfo> late = const [],
  rust.PolicyInfo? policy,
  rust.ReviewInfo? review,
  rust.PaymentQuote? quote,
  Object? relayError,
  Object? failCancel,
  bool hideAmounts = false,
  bool allowUnlock = true,
  rust.ChainClockInfo? serverClock,
  DateTime? clockNow,
  rust.ContactInfo? contact,
  bool isEarlierUnread = false,
  List<rust.UnapprovedSpendDetail> left = const [],
  MemoryPastChanges? past,
  bool isBackedUp = true,
  bool inEffect = true,
  List<String> over = const [],
  SignerNames? named,
  List<rust.ProposalInfo> Function(String call)? after,
  Map<String, SendState> sends = const {},
  bool asksPassword = false,
  rust.SentBefore before = const rust.SentBefore(payments: [], unlogged: []),
  List<rust.SetAsideInfo> aside = const [],
  List<rust.UnprovenSpendInfo> unproven = const [],
}) {
  final log = calls ?? <String>[];
  return [
    ...vaultOverrides(
      items: items,
      calls: log,
      vault: vault,
      notifier: notifier,
      policy: policy,
      review: review,
      quote: quote,
      relayError: relayError,
      failCancel: failCancel,
      hideAmounts: hideAmounts,
      allowUnlock: allowUnlock,
      serverClock: serverClock,
      contact: contact,
      isEarlierUnread: isEarlierUnread,
      changes: false,
      after: after,
      clockNow: clockNow ?? now,
      names: named,
      sends: sends,
      authenticator: asksPassword ? PasswordAuthenticator() : null,
      before: before,
    ),
    ...homeOverrides(
      unapproved: left,
      isBackedUp: isBackedUp,
      unproven: unproven,
    ),
    ...changeOverrides(
      changes: changes,
      late: late,
      calls: log,
      past: past ?? MemoryPastChanges(),
      isBusy: isServerBusy(relayError),
    ),
    setAsideProvider.overrideWith((ref) async => aside),
    ...seatOverrides(inEffect: inEffect, over: over),
    ...joinOverrides(calls: log),
    policyActionsProvider.overrideWithValue(FakePolicyActions(log)),
    txChainFactsProvider.overrideWith((ref, id) async => minedFacts),
  ];
}

final fourPayments = [
  asked,
  waiting,
  pay(
    'b',
    amount: 4.25,
    memo: 'Hosting',
    approvals: [ravi, me],
    author: ravi,
    stage: rust.ProposalStage.waiting,
    steps: bothApproved,
  ),
  ready,
];

List<Override> fourWaiting({bool more = false, List<String>? calls}) =>
    deskWith(
      calls: calls,
      items: [...fourPayments, if (more) collecting, ...sentTwo],
      changes: [if (more) changeApprove],
      policy: more
          ? policyNow(changes: [limitChange('p1', policy: policyOf(200))])
          : policyNow(),
    );

List<Override> newcomerHome({List<String> over = const []}) =>
    deskWith(vault: JoinedVaultState(total: 0), inEffect: false, over: over);

List<Override> linkedHome({List<rust.ProposalInfo> items = const []}) =>
    deskWith(
      items: items,
      vault: LinkedVaultState(),
      policy: policyNow(counted: 18.5),
    );

const bigAmount = 1234567.12345678;

List<Override> bigHome() => deskWith(
  vault: FakeVaultState(total: bigAmount, held: 1000000.00000001),
  items: [
    pay(
      'big',
      amount: 1000000.00000001,
      memo: 'Endowment',
      approvals: [maya, me],
      stage: rust.ProposalStage.waiting,
      steps: bothApproved,
    ),
    pay('big2', amount: 234567.12345678, memo: 'Second half'),
  ],
);

List<Override> nineHome() => deskWith(
  vault: NineVaultState(),
  named: longNames,
  items: [
    asked,
    pay('n2', amount: 3, author: eightOthers[4], memo: 'Travel'),
    waiting,
  ],
);

final askedInFull = pay(
  'a',
  payments: [toFullAddress],
  steps: [bothApproved.first],
);
final waitingInFull = pay(
  'w',
  payments: [toFullAddress],
  approvals: [maya, me],
  stage: rust.ProposalStage.waiting,
  steps: bothApproved,
);
final paidPayee = [
  pay(
    'paid',
    amount: 3,
    waits: false,
    approvals: [maya, me],
    stage: rust.ProposalStage.sent,
    settled: DateTime(2026, 12, 9, 12),
  ),
];
final longAsk = pay(
  'long',
  payments: [
    rust.PaymentInfo(
      address: fullAddress,
      amountZat: zat(80),
      memo: longMessage,
    ),
  ],
  steps: [bothApproved.first],
);
final manyAsk = pay(
  'many',
  amount: 78,
  payments: manyPayments,
  steps: [bothApproved.first],
);
final _declined = step(rust.ProposalStep.declined, me, now);
final declinedByMe = pay(
  'd',
  rejections: [me],
  steps: [bothApproved.first, _declined],
);
final declinedByAll = pay(
  'da',
  author: me,
  approvals: [me],
  rejections: [maya, ravi],
  stage: rust.ProposalStage.rejected,
  steps: [
    step(rust.ProposalStep.approved, me, proposedAt),
    step(rust.ProposalStep.declined, maya, now),
    step(rust.ProposalStep.declined, ravi, now),
  ],
);
final notApproved = pay(
  'na',
  author: me,
  approvals: [me],
  stage: rust.ProposalStage.notApproved,
  steps: [step(rust.ProposalStep.approved, me, proposedAt)],
);
final cancelled = pay(
  'cd',
  approvals: [maya, me],
  stage: rust.ProposalStage.cancelled,
  cancelSigners: [me, maya],
  settled: now,
  spender: const rust.SpenderInfo(kind: rust.SpenderKind.itsCancel, id: 'x'),
  steps: [...bothApproved, step(rust.ProposalStep.cancelAsked, me, now)],
);
final nobodyAsked = pay(
  'nob',
  approvals: [maya, me],
  stage: rust.ProposalStage.cancelled,
  nobodyAsked: true,
  settled: now,
  steps: bothApproved,
);
final expired = pay(
  'e',
  approvals: [maya, me],
  waits: false,
  stage: rust.ProposalStage.expired,
  steps: bothApproved,
);
final cantTell = pay(
  'u',
  approvals: [maya, me],
  waits: false,
  stage: rust.ProposalStage.cantTellYet,
  steps: bothApproved,
);
final lost = pay(
  'l',
  approvals: [maya, me],
  stage: rust.ProposalStage.lost,
  settled: now,
  spender: const rust.SpenderInfo(kind: rust.SpenderKind.payment, id: 's1'),
  steps: bothApproved,
);
final leftWithout = pay(
  'lw',
  approvals: [maya, me],
  stage: rust.ProposalStage.lost,
  settled: now,
  spender: const rust.SpenderInfo(kind: rust.SpenderKind.unknown, id: 'gone'),
  steps: bothApproved,
);

members.MemberChangeInfo watched(members.MemberChangeInfo c) =>
    members.MemberChangeInfo(
      id: c.id,
      proposer: c.proposer,
      createdAt: c.createdAt,
      stage: c.stage,
      leaving: c.leaving,
      staying: c.staying,
      joiners: [
        for (final j in c.joiners)
          if (c.ready.isEmpty &&
              c.stage == members.MemberChangeStage.waitingForJoiners)
            joiner(key: null, state: members.JoinerState.invited, words: null)
          else
            joiner(
              key: j.member,
              state: c.ready.contains(j.member)
                  ? members.JoinerState.ready
                  : members.JoinerState.named,
              words: null,
            ),
      ],
      oldThreshold: c.oldThreshold,
      oldMembers: c.oldMembers,
      newThreshold: c.newThreshold,
      newMembers: c.newMembers,
      everyoneMustApprove: c.everyoneMustApprove,
      ready: c.ready,
      readyNeeded: c.readyNeeded,
      approvals: c.approvals,
      declined: c.declined,
      approveByHeight: c.approveByHeight,
      movesAtHeight: c.movesAtHeight,
      doneAtHeight: c.doneAtHeight,
      movingZat: c.movingZat,
      leftBehindZat: c.leftBehindZat,
      lateCoinsCanFollow: c.lateCoinsCanFollow,
      stuckIfApprovedZat: c.stuckIfApprovedZat,
      blockers: c.blockers,
      stuckAtOldAddresses: c.stuckAtOldAddresses,
      stuckAtOldZat: c.stuckAtOldZat,
      joining: c.joining,
      waitBlocks: c.waitBlocks,
      waitSecs: c.waitSecs,
      canFollow: false,
      followsAtHeight: c.followsAtHeight,
      isPutAway: c.isPutAway,
      canTakeBack: false,
      action: members.MemberChangeAction.nothing,
    );
