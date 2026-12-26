import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:zafe/src/core/errors/sync_failure.dart' show isServerBusy;
import 'package:zafe/src/features/proposals/set_aside.dart'
    show setAsideProvider;
import 'package:zafe/src/core/storage/member_names.dart';
import 'package:zafe/src/providers/member_changes_provider.dart';
import 'package:zafe/src/providers/tx_chain_facts_provider.dart';
import 'package:zafe/src/providers/vault_address_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/core/security/desktop_secrets.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/members.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'desk_states.dart';
import 'fakes.dart';
import 'payments.dart';

const stageOpen = MemberChangeStage.open;
const wait = MemberChangeAction.waitForOthers;
const approve = MemberChangeAction.approve;

class FakeAddress extends VaultAddressNotifier {
  FakeAddress(this.found);
  final AsyncValue<String?> found;

  @override
  AsyncValue<String?> build() => found;
}

List<Override> signersWith({
  List<MemberChangeInfo> changes = const [],
  List<MemberChangeInfo>? next,
  List<LateCoinsInfo> late = const [],
  List<rust.ProposalInfo> items = const [],
  MemberChangePreview? preview,
  Object? previewFails,
  Object? fails,
  List<String>? calls,
  VaultState? vault,
  SignerNames? named,
  bool isBackedUp = true,
  bool inEffect = true,
  bool seatFails = false,
  List<String> over = const [],
  List<JoinPeer> peers = joinPeers,
  String restored = '',
  Object? joinFails,
  Set<String> backups = const {me, maya, ravi},
  rust.PolicyInfo? policy,
  bool asksPassword = false,
  rust.SentBefore before = const rust.SentBefore(payments: [], unlogged: []),
  PastChangeStore? past,
  Object? relayError,
  rust.ContactInfo? contact,
  List<rust.UnapprovedSpendDetail> left = const [],
  List<rust.ReceivedInfo> received = const [],
  Object? noAddress,
  List<rust.SetAsideInfo> aside = const [],
}) {
  emptyPreferences();
  final log = calls ?? <String>[];
  return [
    ...vaultOverrides(
      items: items,
      calls: log,
      vault: vault,
      policy: policy ?? policyNow(),
      changes: false,
      clockNow: now,
      names: named,
      backups: backups,
      before: before,
      relayError: relayError,
      contact: contact,
      authenticator: asksPassword ? PasswordAuthenticator() : null,
    ),
    ...homeOverrides(
      unapproved: left,
      isBackedUp: isBackedUp,
      received: received,
    ),
    vaultAddressProvider.overrideWith(
      () => FakeAddress(
        noAddress == null
            ? const AsyncData(fullAddress)
            : AsyncError(noAddress, StackTrace.empty),
      ),
    ),
    ...changeOverrides(
      changes: changes,
      next: next,
      late: late,
      calls: log,
      failWith: fails,
      isBackedUp: isBackedUp,
      previewOf: preview == null && previewFails == null
          ? null
          : (_, _, _) => preview ?? (throw previewFails!),
      past: past ?? MemoryPastChanges(),
      isBusy: isServerBusy(relayError),
    ),
    setAsideProvider.overrideWith((ref) async => aside),
    ...seatOverrides(inEffect: inEffect, over: over, fails: seatFails),
    ...joinOverrides(
      calls: log,
      peers: peers,
      over: inEffect ? over : const [],
      restored: restored,
      failWith: joinFails,
    ),
    txChainFactsProvider.overrideWith((ref, id) async => minedFacts),
  ];
}

MemberChangeInfo nine({
  MemberChangeStage stage = stageOpen,
  MemberChangeAction action = approve,
  List<String> approvals = const [],
  List<String>? leaving,
  List<JoinerInfo>? joiners,
  int? movesAt,
  List<LateCoinsInfo> stuckAtOld = const [],
  List<MemberChangeBlocker> blockers = const [],
}) {
  final out = leaving ?? [ravi];
  final base = change(
    'c1',
    proposer: maya,
    stage: stage,
    action: action,
    joiners: joiners ?? [newcomer],
    approvals: approvals,
    movesAt: movesAt,
    waitSecs: twoDays,
    approveBy: heightAt(expires),
    stuckAtOld: stuckAtOld,
    blockers: blockers,
  );
  final staying = [
    for (final key in [me, ...eightOthers])
      if (!out.contains(key)) key,
  ];
  return MemberChangeInfo(
    id: base.id,
    proposer: base.proposer,
    createdAt: base.createdAt,
    stage: stage,
    leaving: out,
    staying: staying,
    joiners: base.joiners,
    oldThreshold: 5,
    oldMembers: 9,
    newThreshold: 5,
    newMembers: staying.length + base.joiners.length,
    everyoneMustApprove: false,
    ready: [me, maya, nina],
    readyNeeded: 5,
    approvals: approvals,
    movesAtHeight: movesAt,
    movingZat: base.movingZat,
    leftBehindZat: base.leftBehindZat,
    lateCoinsCanFollow: true,
    stuckIfApprovedZat: base.stuckIfApprovedZat,
    blockers: base.blockers,
    joining: base.joining,
    waitBlocks: base.waitBlocks,
    waitSecs: base.waitSecs,
    canFollow: false,
    isPutAway: false,
    approveByHeight: base.approveByHeight,
    stuckAtOldAddresses: base.stuckAtOldAddresses,
    stuckAtOldZat: base.stuckAtOldZat,
    canTakeBack: false,
    action: action,
  );
}

final leaverAsk = change(
  'c1',
  proposer: maya,
  leaving: [me],
  action: approve,
  joiners: [newcomer],
  ready: [maya, ravi, nina],
  approvals: [maya],
  waitSecs: twoDays,
  approveBy: heightAt(expires),
);
final leaverMoving = change(
  'c1',
  proposer: maya,
  leaving: [me],
  stage: MemberChangeStage.waiting,
  joiners: [newcomer],
  approvals: [maya, ravi],
  movesAt: heightAt(goesOut),
  waitSecs: twoDays,
);
final strandsMoving = change(
  'c1',
  proposer: maya,
  leaving: [ravi, maya],
  stage: MemberChangeStage.waiting,
  joiners: [newcomer],
  approvals: [me, maya],
  movesAt: heightAt(goesOut),
  waitSecs: twoDays,
  lateCanFollow: false,
);
final lastDayMoving = change(
  'c1',
  proposer: maya,
  stage: MemberChangeStage.waiting,
  joiners: [newcomer],
  approvals: [me, maya],
  movesAt: heightAt(DateTime(2026, 12, 23, 3)),
  waitSecs: twoDays,
);
final strands = change(
  'c1',
  action: approve,
  leaving: [ravi, maya],
  newMembers: 2,
  joiners: [newcomer],
  ready: [me, nina],
  moving: 141.8748,
  leftBehind: 0.5,
  stuck: 0.5,
  lateCanFollow: false,
  waitSecs: twoDays,
  approveBy: heightAt(expires),
);

MemberChangeInfo cutsOff(num amount) => change(
  'c1',
  proposer: maya,
  action: approve,
  ready: [me, maya, nina],
  moving: 100,
  newMembers: 2,
  waitSecs: twoDays,
  approveBy: heightAt(expires),
  stuckAtOld: [stuckAfter(amount: amount)],
);

final grew = ZafeError(
  kind: ZafeErrorKind.stuckAmountChanged,
  message: '${zat(3.5)}',
  endpoint: ZafeEndpoint.none,
);

final inTheWay = change(
  'c1',
  proposer: maya,
  action: approve,
  leaving: [ravi, maya],
  newMembers: 2,
  joiners: [newcomer],
  ready: [me, nina],
  moving: 42.3748,
  leftBehind: 100,
  stuck: 100,
  lateCanFollow: false,
  waitSecs: twoDays,
  approveBy: heightAt(expires),
  blockers: [blocker()],
);
final manyInTheWay = change(
  'c1',
  proposer: maya,
  action: approve,
  leaving: [ravi, maya],
  newMembers: 2,
  joiners: [newcomer],
  ready: [me, nina],
  lateCanFollow: false,
  waitSecs: twoDays,
  approveBy: heightAt(expires),
  blockers: [
    blocker(
      state: MemberChangeBlockerState.beingCancelled,
      clearAt: heightAt(goesOut),
    ),
    blocker(
      kind: MemberChangeBlockerKind.tooManyCoins,
      state: MemberChangeBlockerState.combineCoins,
      id: '',
      amount: 0,
    ),
  ],
);
final movedSoon = change(
  'c1',
  stage: MemberChangeStage.done,
  action: MemberChangeAction.follow,
  joiners: [newcomer],
  approvals: [me, maya],
  followsAt: tipHeight + 20,
);
final calledOff = change(
  'c1',
  proposer: maya,
  stage: MemberChangeStage.calledOff,
  action: approve,
  joiners: [newcomer],
  ready: [me, maya, nina],
  waitSecs: twoDays,
);
final takenBack = change('c1', stage: MemberChangeStage.takenBack, joining: 1);
final notApprover = change(
  'c1',
  proposer: maya,
  action: wait,
  joiners: [newcomer],
  ready: [me, maya, nina],
  approvals: [me],
  waitSecs: twoDays,
  approveBy: heightAt(expires),
);

final eightPeers = [
  for (final (i, key) in [maya, ...eightOthers.skip(1)].indexed)
    JoinPeer(
      member: key,
      isProposer: i == 0,
      words: i == 5
          ? null
          : i == 0
          ? 'regular fancy about business'
          : const [
              'ocean timber lamp verify',
              'mechanic umbrella exhibit struggle',
              'zoo arm cat owl',
              'purchase merit dinosaur cushion',
              '',
              'absorb village grape solid',
              'orchard twelve canyon mimic',
              'window basic plunge rather',
            ][i - 1],
    ),
];

const sixWords = 'regular fancy about business orchard mechanic';

final changeSixWords = change(
  'c1',
  proposer: maya,
  stage: MemberChangeStage.waitingForJoiners,
  action: MemberChangeAction.compareWords,
  joiners: [joiner(words: sixWords)],
  waitSecs: twoDays,
);

final eightPeersSix = [
  for (final (i, p) in eightPeers.indexed)
    JoinPeer(
      member: p.member,
      isProposer: p.isProposer,
      words: p.words == null
          ? null
          : i == 0
          ? sixWords
          : '${p.words} umbrella struggle',
    ),
];

const notTaken = rust.CancelResult(
  missingSignatures: 0,
  problem: rust.CancelProblem.noAnswer,
);
const refusedByNetwork = rust.CancelResult(
  missingSignatures: 0,
  problem: rust.CancelProblem.refused,
  networkSaid: 'transaction dropped because the queue is full',
);

final cancelRefused = pay(
  'w',
  approvals: [maya, me],
  stage: rust.ProposalStage.cancelling,
  cancelSigners: [me, maya],
  canceller: me,
  steps: bothApproved,
);

final countedExpired = pay(
  'w',
  amount: 20,
  author: me,
  approvals: [me, maya],
  waits: false,
  stage: rust.ProposalStage.expired,
  steps: bothApproved,
  mayGoOutUntil: tipHeight + 450,
);

final threeAside = [
  rust.SetAsideInfo(
    height: tipHeight - 3000,
    reason: rust.SetAsideReason.unreadable,
  ),
  rust.SetAsideInfo(
    height: tipHeight - 9000,
    reason: rust.SetAsideReason.unreadable,
  ),
  rust.SetAsideInfo(
    height: tipHeight - 200,
    txId: '3f9a1c7e' * 8,
    reason: rust.SetAsideReason.shownTooEarly,
  ),
];

final manyAside = [
  for (var i = 0; i < 300; i++)
    rust.SetAsideInfo(
      height: tipHeight - i * 60,
      reason: rust.SetAsideReason.unreadable,
    ),
];

final cancelAsked = pay(
  'cancel1',
  payments: const [],
  approvals: [maya],
  author: maya,
);
