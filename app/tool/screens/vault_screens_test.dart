import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/features/home/reading_line.dart';
import 'package:zafe/src/features/home/server_trust.dart';
import 'package:zafe/src/core/config/lightwalletd_presets.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/theme/material_theme.dart';
import 'package:zafe/src/core/widgets/action_button.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/core/widgets/app_switch.dart';
import 'package:zafe/src/features/backup/backup_prompt_screen.dart';
import 'package:zafe/src/features/backup/export_screen.dart';
import 'package:zafe/src/features/backup/no_backup_screen.dart';
import 'package:zafe/src/features/backup/restore_screen.dart';
import 'package:zafe/src/features/link/link_records.dart';
import 'package:zafe/src/features/link/link_screens.dart';
import 'package:zafe/src/features/send/payment_request_screen.dart';
import 'package:zafe/src/features/vaults/vault_actions.dart';
import 'package:zafe/src/providers/linked_computers_provider.dart';
import 'package:zafe/src/rust/api/link.dart' as rust_link;
import 'package:zafe/src/rust/api/payments.dart' show ScannedPayment;
import 'package:zafe/src/features/signers/safety_words.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/home/sync_status_screen.dart';
import 'package:zafe/src/features/home/unapproved_spend.dart';
import 'package:zafe/src/features/onboarding/create_vault_screen.dart';
import 'package:zafe/src/features/onboarding/join_vault_screen.dart';
import 'package:zafe/src/features/onboarding/setup_screen.dart';
import 'package:zafe/src/features/onboarding/welcome_screen.dart';
import 'package:zafe/src/features/settings/settings_screen.dart';
import 'package:zafe/src/features/settings/vault_protection_screen.dart';
import 'package:zafe/src/features/signers/change_screens.dart';
import 'package:zafe/src/features/receive/receive_screen.dart';
import 'package:zafe/src/features/signers/join_change_screen.dart';
import 'package:zafe/src/providers/member_changes_provider.dart';
import 'package:zafe/src/features/signers/signers_screen.dart';
import 'package:zafe/src/rust/api/members.dart' as members;
import 'package:zafe/src/features/policy/spending_policy_screen.dart';
import 'package:zafe/src/features/proposals/activity_screen.dart';
import 'package:zafe/src/features/proposals/set_aside.dart';
import 'package:zafe/src/features/proposals/left_screen.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/notifications/notification_primer.dart';
import 'package:zafe/src/providers/policy_provider.dart';
import 'package:zafe/src/providers/vault_address_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/core/storage/member_names.dart' show SignerNames;
import 'package:zafe/src/rust/api/vault.dart' show SpendingPolicy, VaultSummary;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import '../../test/support/fakes.dart';
import '../../test/support/fonts.dart';
import '../../test/support/payments.dart';
import '../../test/support/setup.dart';

class _Policy implements PolicyActions {
  @override
  Future<rust.PolicyChangeQuote> quote(SpendingPolicy? policy) async {
    final looser = policy == null || policy.limitZat > policy50.limitZat;
    return rust.PolicyChangeQuote(
      startsAtHeight: looser ? heightAt(goesOut) : null,
      approveByHeight: looser ? heightAt(approveBy) : null,
    );
  }

  @override
  Future<String> propose(SpendingPolicy? policy) async => 'new';

  @override
  Future<bool> decline(String changeId) async {
    return true;
  }

  @override
  Future<void> approve(String changeId) async {}
}

const _notTaken = rust.CancelResult(
  missingSignatures: 0,
  problem: rust.CancelProblem.noAnswer,
);
const _refusedByServer = rust.CancelResult(
  missingSignatures: 0,
  problem: rust.CancelProblem.refused,
  networkSaid: 'transaction dropped because the queue is full',
);
final _asides = [
  rust.SetAsideInfo(
    height: tipHeight - 3000,
    reason: rust.SetAsideReason.unreadable,
  ),
  rust.SetAsideInfo(
    height: tipHeight - 9000,
    reason: rust.SetAsideReason.unreadable,
  ),
  rust.SetAsideInfo(
    height: tipHeight - 5000,
    txId: 'ab' * 32,
    reason: rust.SetAsideReason.notForThisVault,
  ),
  rust.SetAsideInfo(
    height: tipHeight - 200,
    txId: '3f9a1c7e' * 8,
    reason: rust.SetAsideReason.shownTooEarly,
  ),
];

final _refusedCancel = pay(
  'a',
  approvals: [maya, me],
  stage: rust.ProposalStage.cancelling,
  cancelSigners: [me, maya],
  canceller: me,
  steps: [..._steps, step(rust.ProposalStep.cancelAsked, me, _cancelAt)],
);

Future<void> _cancelIt(WidgetTester t) async {
  await _tap(t, 'Cancel for everyone');
  await settleTaps(t);
  await _tap(t, 'Cancel for everyone');
  await settleTaps(t);
  await t.pump(const Duration(seconds: 5));
}

final _trustedAsk = change(
  'c1',
  proposer: maya,
  action: members.MemberChangeAction.approve,
  joiners: [joiner(confirmed: true, state: members.JoinerState.ready)],
  ready: const [me, maya, nina],
  approvals: const [maya],
  waitSecs: 2 * 86400,
);

final _paysTwice = reviewRefused(
  rust.RefusalReason.over,
  detail: rust.RefusalDetail.maySendTwice,
  rival: 'gone',
);

rust.ProposedAgainInfo _proposedAgain({required String by}) =>
    rust.ProposedAgainInfo(id: 'n', author: by, iApproved: false);

rust.ProposalInfo _newcomers({
  String author = maya,
  rust.ProposedAgainInfo? again,
}) => pay(
  'a',
  amount: 30,
  memo: 'Hosting',
  author: author,
  approvals: [author],
  waits: false,
  again: again,
);

final _secondTry = pay(
  'n',
  amount: 30,
  memo: 'Hosting',
  author: ravi,
  approvals: [ravi],
  waits: false,
);

class _Case {
  const _Case(
    this.name,
    this.location, {
    this.items = const [],
    this.held = 0,
    this.review,
    this.policy,
    this.quote,
    this.failCancel,
    this.clockNow,
    this.after,
    this.offline = false,
    this.relayDown = false,
    this.changes = const [],
    this.late = const [],
    this.joining = false,
    this.peers = joinPeers,
    this.joinPending = false,
    this.preview,
    this.joined = false,
    this.inEffect = true,
    this.over = const [],
    this.total = 142.3748,
    this.past = const [],
    this.unapproved = const [],
    this.vault,
    this.keyboard = false,
    this.atOldAddress = const {},
    this.next,
    this.failChange,
    this.seatFails = false,
    this.left = false,
    this.crowd = members.RoomCrowd.usual,
    this.again,
    this.serverClock,
    this.contact,
    this.backups = const {},
    this.links,
    this.drafts = const [],
    this.before = const rust.SentBefore(payments: [], unlogged: []),
    this.busy = false,
    this.isNine = false,
    this.onCall,
    this.aside = const [],
    this.sends = const {},
    this.reading,
    this.isEarlierUnread = false,
  });
  final bool isEarlierUnread;
  final StillReading? reading;
  final Map<String, SendState> sends;
  final bool busy;
  final bool isNine;
  final List<rust.ProposalInfo> Function(String call)? onCall;
  final List<rust.SetAsideInfo> aside;
  final rust.SentBefore before;
  final LinkedComputersState? links;
  final List<rust_link.LinkDraft> drafts;
  final Set<String> backups;
  final rust.ChainClockInfo? serverClock;
  final rust.ContactInfo? contact;
  final Set<String> atOldAddress;
  final List<members.MemberChangeInfo>? next;
  final Object? failChange;
  final bool seatFails;
  final bool left;
  final members.RoomCrowd crowd;
  final rust.PaymentQuote? again;
  final List<rust.UnapprovedSpendDetail> unapproved;
  final FakeVault Function()? vault;
  final bool keyboard;
  final List<PastChange> past;
  final members.MemberChangePreview? preview;
  final bool joined;
  final bool inEffect;
  final List<String> over;
  final num total;
  final bool offline;
  final bool relayDown;
  final List<members.MemberChangeInfo> changes;
  final List<members.LateCoinsInfo> late;
  final bool joining;
  final List<members.JoinPeer> peers;
  final bool joinPending;
  final String name;
  final String location;
  final List<rust.ProposalInfo> items;
  final num held;
  final rust.ReviewInfo? review;
  final rust.PolicyInfo? policy;
  final rust.PaymentQuote? quote;
  final Object? failCancel;
  final DateTime? clockNow;
  final Future<void> Function(WidgetTester tester)? after;
}

final _steps = [
  step(rust.ProposalStep.approved, maya, proposedAt),
  step(rust.ProposalStep.approved, me, now),
];
final _mine = [step(rust.ProposalStep.approved, me, proposedAt)];
final _cancelAt = DateTime(2026, 12, 23, 14, 20);
final _confirmedAt = DateTime(2026, 12, 23, 14, 31);
const _itsCancel = rust.SpenderInfo(kind: rust.SpenderKind.itsCancel, id: 'c');
const _txid =
    '9f3c2a1b0e8d7c6b5a4f3e2d1c0b9a8f7e6d5c4b3a291807f6e5d4c3b2a1f0e9';

rust.PolicyInfo _pol({
  bool off = false,
  List<rust.PolicyChangeInfo> changes = const [],
  bool scheduled = false,
}) => rust.PolicyInfo(
  height: tipHeight,
  now: off ? null : policy50,
  countedZat: zat(18.5),
  nextHeight: scheduled ? heightAt(goesOut) : null,
  next: scheduled ? policyOf(200) : null,
  changes: changes,
);

rust.PolicyChangeInfo _change(
  String id, {
  SpendingPolicy? policy,
  bool waits = true,
  bool mine = false,
  bool accepted = false,
  String author = maya,
  List<String> declined = const [],
}) => rust.PolicyChangeInfo(
  declined: [for (final d in declined) declineOf(d)],
  id: id,
  author: author,
  createdAt: secs(proposedAt),
  policy: policy,
  startsAtHeight: waits ? heightAt(goesOut) : null,
  approveByHeight: waits ? heightAt(approveBy) : null,
  approvals: [
    if (author != me)
      rust.PolicyApprovalInfo(author: author, at: secs(proposedAt)),
    if (mine) rust.PolicyApprovalInfo(author: me, at: secs(now)),
  ],
  approvedByMe: mine,
  accepted: accepted,
  lapsed: false,
);

const _twoDays = 172800;
final _newcomer = joiner(confirmed: true, state: members.JoinerState.ready);
final _wordsAsk = change(
  'c1',
  proposer: maya,
  stage: members.MemberChangeStage.waitingForJoiners,
  action: members.MemberChangeAction.compareWords,
  joiners: [joiner()],
  joining: 1,
  waitSecs: _twoDays,
);
final _approveAsk = change(
  'c1',
  proposer: maya,
  action: members.MemberChangeAction.approve,
  joiners: [_newcomer],
  ready: [me, maya, nina],
  approvals: [maya],
  waitSecs: _twoDays,
  approveBy: heightAt(expires),
);
final _fewerNeeded = change(
  'c1',
  proposer: maya,
  action: members.MemberChangeAction.approve,
  leaving: const [],
  joiners: [_newcomer],
  ready: [me, maya, nina],
  approvals: [maya],
  waitSecs: _twoDays,
  approveBy: heightAt(expires),
  oldThreshold: 3,
  oldMembers: 5,
  newMembers: 6,
);
final _moving = change(
  'c1',
  stage: members.MemberChangeStage.waiting,
  joiners: [_newcomer],
  ready: [me, maya, nina],
  approvals: [me, maya],
  movesAt: heightAt(goesOut),
  waitSecs: _twoDays,
);
String _nineKey(int i) => i == 0 ? me : '$i${'7c4e9a1b' * 7}$i${'0d' * 3}';
final _nine = [for (var i = 0; i < 9; i++) _nineKey(i)];
final _nineNames = SignerNames(
  local: {
    _nineKey(1): 'Bartholomew Featherstonehaugh',
    _nineKey(2): 'Alexandria from Treasury',
    _nineKey(3): 'Maximiliana Oberhuber',
    _nineKey(4): 'Christopher-James',
    _nineKey(5): 'Oluwaseun Adebayo-Williams',
  },
  shared: const {},
);

class _NineState extends FakeVaultState {
  @override
  VaultSummary? get summary => VaultSummary(
    vaultId: vaultId,
    name: 'Zcash Community Grants Committee',
    network: 'main',
    threshold: 5,
    members: _nine,
  );
}

const _sixWords = 'mountain umbrella question business envelope verify';
members.MemberChangeInfo _removed({required bool canFollow}) => change(
  'c1',
  proposer: maya,
  leaving: [me],
  stage: members.MemberChangeStage.done,
  action: members.MemberChangeAction.left,
  approvals: [maya, ravi],
  joiners: [_newcomer],
  lateCanFollow: canFollow,
);
final _removedMe = _removed(canFollow: true);
final _removedCutOff = _removed(canFollow: false);
final _strands = change(
  'c1',
  action: members.MemberChangeAction.approve,
  leaving: [ravi, maya],
  newThreshold: 2,
  newMembers: 2,
  joiners: [_newcomer],
  ready: [me, nina],
  moving: 141.8748,
  leftBehind: 0.5,
  stuck: 0.5,
  lateCanFollow: false,
  waitSecs: _twoDays,
);

members.MemberChangeInfo _cutsOff(num amount) => change(
  'c1',
  proposer: maya,
  action: members.MemberChangeAction.approve,
  ready: [me, maya, nina],
  moving: 100,
  newMembers: 2,
  waitSecs: _twoDays,
  approveBy: heightAt(expires),
  stuckAtOld: [stuckAfter(amount: amount)],
);

final _waiting = pay(
  'w',
  approvals: [maya, me],
  stage: rust.ProposalStage.waiting,
  steps: _steps,
);
final _sent1 = pay(
  's1',
  amount: 15.5,
  memo: '',
  waits: false,
  approvals: [maya, me],
  stage: rust.ProposalStage.sent,
  settled: DateTime(2026, 12, 19, 17, 3),
  holds: 0,
);
final _sent2 = pay(
  's2',
  amount: 3,
  memo: '',
  waits: false,
  approvals: [maya, me],
  stage: rust.ProposalStage.sent,
  settled: DateTime(2026, 12, 17, 15, 3),
  holds: 0,
);
final _rival = pay(
  'rv',
  amount: 15,
  author: ravi,
  approvals: [ravi],
  waits: false,
);
final _otherSent = pay(
  'other',
  stage: rust.ProposalStage.sent,
  approvals: [maya, me],
  holds: 0,
  settled: DateTime(2026, 11, 27, 9),
  payments: [rust.PaymentInfo(address: 'u1other', amountZat: zat(1), memo: '')],
);

final _paid = [
  for (final (i, memo) in ['Payroll', 'Payroll', 'Office rent'].indexed)
    pay(
      'paid$i',
      stage: rust.ProposalStage.sent,
      approvals: [maya, me],
      holds: 0,
      settled: DateTime(2026, 12, 18 - 7 * i, 9),
      payments: [
        rust.PaymentInfo(
          address: i < 2 ? payee : payee.replaceFirst('u1k3', 'u1q7'),
          amountZat: zat(12),
          memo: memo,
        ),
      ],
    ),
  _otherSent,
];

rust.ProposalInfo _audit({
  String author = me,
  List<String>? approvals,
  rust.ProposalStage stage = rust.ProposalStage.open,
  List<String> rejections = const [],
  List<rust.ProposalStepInfo>? steps,
}) => pay(
  'a',
  amount: 12.5,
  memo: 'Audit',
  author: author,
  approvals: approvals ?? [author],
  rejections: rejections,
  waits: false,
  stage: stage,
  holds: 0,
  steps: steps ?? (author == me ? _mine : [_steps.first]),
);

Future<void> _makeBackup(WidgetTester tester) async {
  await _tap(tester, 'I saved them');
  await settleTaps(tester);
  final words = FakeApi.backupWords.split(' ');
  final asked = RegExp(r'^Word (\d+)$');
  final typed = <String>{};
  for (var step = 0; step < 20 && typed.length < 3; step++) {
    final next = find.byWidgetPredicate(
      (widget) =>
          widget is Text &&
          asked.hasMatch(widget.data ?? '') &&
          !typed.contains(widget.data),
    );
    if (next.evaluate().isEmpty) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -80));
      await tester.pump();
      continue;
    }
    final label = tester.widget<Text>(next.first).data!;
    await Scrollable.ensureVisible(next.evaluate().first);
    await tester.pump();
    final top = tester.getTopLeft(find.text(label)).dy;
    final field = find
        .byType(EditableText)
        .evaluate()
        .firstWhere(
          (one) =>
              (one.renderObject! as RenderBox).localToGlobal(Offset.zero).dy >
              top,
        );
    await tester.enterText(
      find.byWidget(field.widget),
      words[int.parse(asked.firstMatch(label)!.group(1)!) - 1],
    );
    typed.add(label);
  }
  expect(typed, hasLength(3));
  await settleTaps(tester);
  await _tap(tester, 'Create backup');
  await _settleDisk(tester);
}

Future<void> _settleDisk(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _copyBackup(WidgetTester tester) async {
  await _makeBackup(tester);
  await _tap(tester, 'Copy as text');
  await _settleDisk(tester);
}

Future<void> _leaveBackup(WidgetTester tester) async {
  await _copyBackup(tester);
  await settleTaps(tester);
  await tester.tapAt(const Offset(36, 36));
}

Future<void> _tap(WidgetTester tester, String label) async {
  final finder = find.text(label);
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(finder.last);
  await tester.pump();
  await tester.tap(finder.last, warnIfMissed: false);
}

Future<void> _focusOn(WidgetTester tester, String hint) async {
  final field = find.widgetWithText(TextField, hint);
  if (field.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      field,
      120,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.showKeyboard(field);
}

Future<void> _type(WidgetTester tester, String text) async {
  final field = find.byType(TextField);
  if (field.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      field,
      60,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.enterText(field.first, text);
  await tester.pump(const Duration(milliseconds: 500));
}

List<_Case> _cases() => [
  _Case(
    'pay-collecting',
    '/proposal/a',
    held: 100,
    items: [
      pay('a', author: me, approvals: [me], steps: _mine),
    ],
  ),
  _Case('pay-collecting-within', '/proposal/a', items: [_audit()]),
  _Case(
    'pay-unapproved',
    '/proposal/a',
    items: [pay('a', author: me, approvals: [])],
  ),
  _Case(
    'pay-declined-by-me',
    '/proposal/a',
    items: [
      pay(
        'a',
        rejections: [me],
        steps: [_steps.first, step(rust.ProposalStep.declined, me, now)],
      ),
    ],
  ),
  _Case(
    'pay-approve-instead',
    '/proposal/a?approve=1',
    items: [
      pay('a', rejections: [me]),
    ],
  ),
  _Case(
    'pay-declined',
    '/proposal/a',
    items: [
      _audit(
        author: maya,
        stage: rust.ProposalStage.rejected,
        rejections: [ravi, me],
        steps: [
          _steps.first,
          step(
            rust.ProposalStep.declined,
            ravi,
            DateTime(2026, 12, 22, 12, 30),
          ),
          step(rust.ProposalStep.declined, me, now),
        ],
      ),
    ],
  ),
  _Case(
    'pay-not-approved',
    '/proposal/a',
    items: [
      pay(
        'a',
        author: me,
        approvals: [me],
        stage: rust.ProposalStage.notApproved,
        steps: _mine,
      ),
    ],
  ),
  _Case(
    'pay-taken-back',
    '/proposal/a',
    items: [
      _audit(
        stage: rust.ProposalStage.stopped,
        steps: [
          ..._mine,
          step(rust.ProposalStep.takenBack, me, DateTime(2026, 12, 22, 11, 40)),
        ],
      ),
    ],
  ),
  _Case('pay-waiting', '/proposal/w', held: 100, items: [_waiting]),
  _Case(
    'pay-cancel-confirm',
    '/proposal/w',
    held: 100,
    items: [_waiting],
    after: (t) => _tap(t, 'Cancel for everyone'),
  ),
  _Case(
    'pay-cancel-failed',
    '/proposal/w',
    held: 100,
    items: [_waiting],
    failCancel: StateError('offline'),
    after: (t) async {
      await _tap(t, 'Cancel for everyone');
      await settleTaps(t);
      await _tap(t, 'Cancel for everyone');
      await settleTaps(t);
      await t.pump(const Duration(seconds: 5));
    },
  ),
  _Case(
    'pay-cancelling-needs-phone',
    '/proposal/a',
    held: 100,
    items: [
      pay(
        'a',
        author: me,
        approvals: [me],
        stage: rust.ProposalStage.cancelling,
        cancelSigners: [me],
        steps: [
          ..._mine,
          step(
            rust.ProposalStep.cancelAsked,
            me,
            DateTime(2026, 12, 22, 11, 40),
          ),
        ],
      ),
    ],
  ),
  _Case(
    'pay-cancelling',
    '/proposal/a',
    held: 100,
    items: [
      pay(
        'a',
        approvals: [maya, me],
        stage: rust.ProposalStage.cancelling,
        cancelSigners: [me, maya],
        steps: [..._steps, step(rust.ProposalStep.cancelAsked, me, _cancelAt)],
      ),
    ],
  ),
  _Case(
    'pay-cancelled-by-me',
    '/proposal/a',
    items: [
      pay(
        'a',
        approvals: [maya, me],
        stage: rust.ProposalStage.cancelled,
        canceller: me,
        settled: _confirmedAt,
        spender: _itsCancel,
        steps: [..._steps, step(rust.ProposalStep.cancelAsked, me, _cancelAt)],
      ),
    ],
  ),
  _Case(
    'pay-cancelled-by-other',
    '/proposal/a',
    items: [
      pay(
        'a',
        author: me,
        approvals: [me, maya],
        stage: rust.ProposalStage.cancelled,
        canceller: ravi,
        settled: _confirmedAt,
        spender: _itsCancel,
        steps: [
          ..._mine,
          step(rust.ProposalStep.approved, maya, now),
          step(rust.ProposalStep.cancelAsked, ravi, _cancelAt),
        ],
      ),
    ],
  ),
  _Case(
    'pay-cancelled-no-name',
    '/proposal/a',
    items: [
      pay(
        'a',
        approvals: [maya, me],
        stage: rust.ProposalStage.cancelled,
        settled: _confirmedAt,
        spender: _itsCancel,
        nobodyAsked: true,
        steps: _steps,
      ),
    ],
  ),
  _Case(
    'pay-expired-counted',
    '/proposal/a',
    items: [
      pay(
        'a',
        amount: 20,
        author: me,
        approvals: [me, maya],
        waits: false,
        stage: rust.ProposalStage.expired,
        steps: _mine,
        mayGoOutUntil: tipHeight + 450,
      ),
    ],
  ),
  for (final (name, answer) in [
    ('not-taken', _notTaken),
    ('refused', _refusedByServer),
  ])
    _Case(
      'pay-cancel-$name',
      '/proposal/a',
      held: 100,
      failCancel: answer,
      items: [
        pay(
          'a',
          approvals: [maya, me],
          stage: rust.ProposalStage.waiting,
          steps: _steps,
        ),
      ],
      after: _cancelIt,
      onCall: (_) => [_refusedCancel],
    ),
  _Case('home-busy', '/home', busy: true, items: [_waiting, _sent1]),
  const _Case('status-busy', '/status', busy: true),
  _Case(
    'change-busy',
    '/signers/change/c1',
    busy: true,
    changes: [_approveAsk],
  ),
  _Case('activity-aside', '/activity', items: [_sent1, _sent2], aside: _asides),
  _Case(
    'activity-aside-open',
    '/activity',
    items: [_sent1, _sent2],
    aside: _asides,
    after: (t) => _tap(t, '3 transactions aren\'t shown'),
  ),
  _Case(
    'activity-aside-many',
    '/activity',
    aside: [
      for (var i = 0; i < 300; i++)
        rust.SetAsideInfo(
          height: tipHeight - i * 60,
          reason: rust.SetAsideReason.unreadable,
        ),
    ],
    after: (t) => _tap(t, '300 transactions aren\'t shown'),
  ),
  _Case(
    'pay-expired',
    '/proposal/a',
    items: [
      pay(
        'a',
        author: me,
        approvals: [me],
        stage: rust.ProposalStage.expired,
        steps: _mine,
      ),
    ],
  ),
  _Case(
    'pay-pair-lost',
    '/proposal/a',
    items: [
      pay(
        'a',
        amount: 30,
        memo: 'Hosting',
        author: me,
        approvals: [me],
        waits: false,
        stage: rust.ProposalStage.lost,
        settled: DateTime(2026, 12, 22, 16, 5),
        spender: const rust.SpenderInfo(
          kind: rust.SpenderKind.payment,
          id: 'rv',
        ),
        steps: _mine,
      ),
      _rival,
    ],
  ),
  _Case(
    'pay-money-gone',
    '/proposal/a',
    unapproved: [spent('x', left: 100.0001)],
    items: [
      pay(
        'a',
        approvals: [maya, me],
        stage: rust.ProposalStage.lost,
        settled: _confirmedAt,
        spender: const rust.SpenderInfo(
          kind: rust.SpenderKind.unknown,
          id: 'x',
        ),
        steps: _steps,
      ),
    ],
  ),
  _Case(
    'pay-ready',
    '/proposal/a',
    held: 100,
    clockNow: goesOut.add(const Duration(hours: 1)),
    items: [
      pay(
        'a',
        approvals: [maya, me],
        stage: rust.ProposalStage.approved,
        steps: _steps,
      ),
    ],
  ),
  _Case(
    'pay-sending',
    '/proposal/a',
    items: [
      pay(
        'a',
        approvals: [maya, me],
        stage: rust.ProposalStage.sending,
        txid: _txid,
        steps: [
          ..._steps,
          step(rust.ProposalStep.sent, me, DateTime(2026, 12, 24, 10, 2)),
        ],
      ),
    ],
  ),
  _Case(
    'pay-sent-anyway',
    '/proposal/a',
    items: [
      pay(
        'a',
        approvals: [maya, me],
        stage: rust.ProposalStage.sent,
        sentAnyway: true,
        txid: _txid,
        settled: DateTime(2026, 12, 24, 10, 2),
        steps: [
          ..._steps,
          step(
            rust.ProposalStep.cancelAsked,
            me,
            DateTime(2026, 12, 24, 9, 40),
          ),
          step(rust.ProposalStep.sent, maya, DateTime(2026, 12, 24, 10, 2)),
        ],
      ),
    ],
  ),
  _Case(
    'pay-pair',
    '/proposal/a',
    items: [
      pay(
        'a',
        amount: 30,
        memo: 'Hosting',
        author: me,
        approvals: [me],
        waits: false,
        competesWith: ['rv'],
        steps: _mine,
      ),
      _rival,
    ],
  ),
  _Case(
    'request-within',
    '/proposal/a',
    items: [
      _audit(author: maya),
      pay(
        'old',
        stage: rust.ProposalStage.sent,
        approvals: [maya, me],
        settled: DateTime(2026, 12, 18, 9),
        holds: 0,
      ),
    ],
  ),
  _Case(
    'request-waits',
    '/proposal/a',
    held: 100,
    review: reviewOk(waits: true),
    items: [
      pay('a', steps: [_steps.first]),
      _otherSent,
    ],
  ),
  _Case(
    'request-batch',
    '/proposal/a',
    held: 100,
    review: reviewOk(waits: true),
    items: [
      pay(
        'a',
        steps: [_steps.first],
        payments: [
          rust.PaymentInfo(address: payee, amountZat: zat(50), memo: 'Q1'),
          rust.PaymentInfo(address: payee, amountZat: zat(30), memo: 'Q2'),
        ],
      ),
    ],
  ),
  _Case(
    'request-dont',
    '/proposal/a',
    held: 100,
    review: reviewRefused(rust.RefusalReason.dontApprove),
    items: [
      pay('a', steps: [_steps.first]),
      _otherSent,
    ],
  ),
  _Case(
    'request-cant-check',
    '/proposal/a',
    review: reviewRefused(
      rust.RefusalReason.cantJudge,
      detail: rust.RefusalDetail.clock,
    ),
    items: [
      _audit(author: maya),
      pay(
        'old',
        stage: rust.ProposalStage.sent,
        approvals: [maya, me],
        holds: 0,
      ),
    ],
  ),
  _Case(
    'request-over',
    '/proposal/a',
    review: reviewRefused(
      rust.RefusalReason.over,
      detail: rust.RefusalDetail.rival,
      rival: 'rv',
    ),
    items: [
      pay(
        'a',
        amount: 30,
        memo: 'Hosting',
        waits: false,
        steps: [_steps.first],
      ),
      pay(
        'rv',
        amount: 15,
        author: ravi,
        approvals: [ravi, maya],
        waits: false,
        stage: rust.ProposalStage.sending,
      ),
      pay(
        'old',
        stage: rust.ProposalStage.sent,
        approvals: [maya, me],
        holds: 0,
      ),
    ],
  ),
  _Case(
    'request-same-payee',
    '/proposal/a',
    review: _paysTwice,
    again: quoteOf(),
    items: [_newcomers()],
  ),
  _Case(
    'request-same-payee-until',
    '/proposal/a',
    review: _paysTwice,
    again: quoteOf(maySendTwiceUntil: heightAt(goesOut)),
    items: [_newcomers()],
  ),
  _Case(
    'request-proposed-again',
    '/proposal/a',
    review: _paysTwice,
    items: [
      _newcomers(again: _proposedAgain(by: ravi)),
      _secondTry,
    ],
  ),
  _Case(
    'proposed-again-by-another',
    '/proposal/a',
    items: [
      _newcomers(
        author: me,
        again: _proposedAgain(by: ravi),
      ),
      _secondTry,
    ],
  ),
  _Case(
    'nobody-answered',
    '/proposal/a',
    clockNow: proposedAt.add(const Duration(hours: 5)),
    items: [_newcomers(author: me)],
  ),
  _Case('review-within', '/send?amount=12.5&memo=Audit', quote: quoteOf()),
  _Case(
    'review-waits',
    '/send?amount=80&memo=Q1 grants',
    quote: quoteOf(sendsAt: heightAt(goesOut), approveBy: heightAt(approveBy)),
  ),
  _Case(
    'review-changed',
    '/send?amount=80&memo=Q1 grants',
    quote: quoteOf(),
    after: (t) async {
      final proposals =
          ProviderScope.containerOf(
                t.element(find.byType(SendScreen)),
              ).read(proposalsProvider.notifier)
              as RecordingProposals;
      proposals
        ..nextQuote = quoteOf(
          sendsAt: heightAt(goesOut),
          approveBy: heightAt(approveBy),
        )
        ..refusePropose = const ZafeError(
          kind: ZafeErrorKind.quoteChanged,
          message: '',
          endpoint: ZafeEndpoint.none,
        );
      final button = find.text('Propose and approve');
      await t.scrollUntilVisible(
        button,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.tap(button);
    },
  ),
  _Case(
    'review-pair',
    '/send?amount=30&memo=Hosting',
    quote: quoteOf(competesWith: ['rv']),
    items: [_rival],
  ),
  _Case(
    'review-cancelling-first',
    '/send?amount=80&memo=Q1 grants',
    quote: quoteOf(cancelFirst: 'c1'),
    items: [
      pay(
        'c1',
        approvals: [maya, me],
        stage: rust.ProposalStage.cancelling,
        cancelSigners: [me, maya],
      ),
    ],
  ),
  _Case(
    'compose-waits',
    '/send?amount=0&memo=Q1 grants',
    quote: quoteOf(sendsAt: heightAt(goesOut), approveBy: heightAt(approveBy)),
    after: (t) => _type(t, '80'),
  ),
  _Case('home-idle', '/home', items: [_sent1, _sent2]),
  _Case(
    'home-digits',
    '/home',
    items: [
      pay(
        's1',
        amount: 0.03489,
        memo: '',
        waits: false,
        approvals: [maya, me],
        stage: rust.ProposalStage.sent,
        settled: DateTime(2026, 12, 19, 17, 3),
        holds: 0,
      ),
      pay(
        's2',
        amount: 12345.12345678,
        memo: '',
        waits: false,
        approvals: [maya, me],
        stage: rust.ProposalStage.sent,
        settled: DateTime(2026, 12, 17, 15, 3),
        holds: 0,
      ),
    ],
  ),
  _Case(
    'pay-not-through',
    '/proposal/a',
    items: [
      pay(
        'a',
        approvals: [maya, me],
        waits: false,
        stage: rust.ProposalStage.approved,
        steps: _steps,
      ),
    ],
    sends: {
      'a': SendState.failed(
        const ZafeError(
          kind: ZafeErrorKind.network,
          message: 'dropped',
          endpoint: ZafeEndpoint.lightwalletd,
        ),
      ),
    },
  ),
  _Case(
    'home-server-ahead',
    '/home',
    held: 100,
    items: [_waiting, _sent1],
    serverClock: serverClock(rust.HeightCheck.ahead),
  ),
  _Case(
    'home-server-hides',
    '/home',
    items: [_sent1, _sent2],
    contact: contactWith(knowMore: [maya]),
  ),
  _Case(
    'home-quiet',
    '/home',
    items: [_sent1, _sent2],
    contact: contactWith(
      heard: {maya: DateTime(2026, 12, 18), ravi: DateTime(2026, 12, 17)},
      quietSince: DateTime(2026, 12, 18),
    ),
  ),
  _Case(
    'home-quiet-waiting',
    '/home',
    items: [_waiting, _sent1, _sent2],
    contact: contactWith(
      heard: {maya: DateTime(2026, 12, 18), ravi: DateTime(2026, 12, 17)},
      quietSince: DateTime(2026, 12, 18),
    ),
  ),
  _Case('pay-not-here', '/proposal/nope'),
  _Case(
    'signers-quiet',
    '/signers',
    contact: contactWith(
      heard: {maya: DateTime(2026, 12, 18), ravi: DateTime(2026, 12, 17)},
      quietSince: DateTime(2026, 12, 18),
    ),
  ),
  _Case(
    'status-ahead',
    '/status',
    serverClock: serverClock(rust.HeightCheck.ahead),
  ),
  _Case(
    'status-behind-time',
    '/status',
    clockNow: now.add(const Duration(hours: 3)),
    serverClock: serverClock(rust.HeightCheck.wrongTime),
  ),
  _Case(
    'request-server-hides',
    '/proposal/a',
    held: 100,
    review: reviewOk(waits: true),
    contact: contactWith(knowMore: [ravi]),
    items: [
      pay('a', steps: [_steps.first]),
      _otherSent,
    ],
  ),
  _Case('review-many-payees', '/send?amount=1&many=1', quote: quoteOf()),
  _Case(
    'request-server-hides-seen',
    '/proposal/a',
    held: 100,
    review: reviewOk(waits: true),
    contact: contactWith(knowMore: [ravi]),
    items: [
      pay('a', steps: [_steps.first]),
      _otherSent,
    ],
    after: (t) async {
      final rest = find.widgetWithText(AppButton, ActionButton.seeRest);
      for (var i = 0; i < 20 && rest.hitTestable().evaluate().isNotEmpty; i++) {
        await t.tap(rest);
        await settleTaps(t);
      }
    },
  ),
  _Case(
    'request-many-payees',
    '/proposal/a',
    held: 100,
    review: reviewOk(waits: true),
    items: [
      pay('a', steps: [_steps.first], payments: manyPayments),
    ],
  ),
  _Case(
    'request-many-first',
    '/proposal/a',
    held: 100,
    review: reviewOk(waits: true),
    items: [
      pay('a', steps: [_steps.first], payments: manyPayments),
      pay(
        'b',
        stage: rust.ProposalStage.sent,
        payments: manyPayments.sublist(3),
      ),
    ],
  ),
  _Case(
    'request-long-message',
    '/proposal/a',
    held: 100,
    review: reviewOk(waits: true),
    contact: contactWith(knowMore: [ravi]),
    items: [
      pay('a', memo: longMessage, steps: [_steps.first]),
    ],
  ),
  _Case(
    'request-full-ua',
    '/proposal/a',
    held: 100,
    review: reviewOk(waits: true),
    items: [
      pay('a', steps: [_steps.first], payments: [toFullAddress]),
    ],
  ),
  _Case('home-earlier-unread', '/home', items: [_sent1], isEarlierUnread: true),
  const _Case('status-earlier-unread', '/status', isEarlierUnread: true),
  _Case('status-hides', '/status', contact: contactWith(knowMore: [maya])),
  _Case(
    'pay-cancelling-slow',
    '/proposal/a',
    items: [
      pay(
        'a',
        author: maya,
        asked: DateTime(2026, 12, 19),
        approvals: [maya],
        stage: rust.ProposalStage.cancelling,
        cancelSigners: [maya],
        canceller: maya,
        steps: [
          step(rust.ProposalStep.approved, maya, DateTime(2026, 12, 19)),
          step(rust.ProposalStep.cancelAsked, maya, DateTime(2026, 12, 20)),
        ],
      ),
    ],
  ),
  _Case(
    'pay-cancelling-server-down',
    '/proposal/a',
    relayDown: true,
    items: [
      pay(
        'a',
        approvals: [maya, me],
        stage: rust.ProposalStage.cancelling,
        cancelSigners: [me, maya],
        canceller: me,
        steps: [..._steps, step(rust.ProposalStep.cancelAsked, me, _cancelAt)],
      ),
    ],
  ),
  _Case(
    'home-offline',
    '/home',
    held: 100,
    offline: true,
    items: [_waiting, _sent1, _sent2],
  ),
  _Case(
    'compose-within',
    '/send?amount=0&memo=Audit',
    quote: quoteOf(),
    after: (t) => _type(t, '12.5'),
  ),
  _Case(
    'compose-held-open',
    '/send?amount=0&memo=Q1 grants',
    held: 100,
    quote: quoteOf(),
    items: [
      pay('a', author: me, approvals: [me]),
    ],
  ),
  _Case(
    'compose-held-cancelling',
    '/send?amount=0&memo=Q1 grants',
    held: 100,
    quote: quoteOf(),
    items: [
      pay('a', approvals: [maya, me], stage: rust.ProposalStage.cancelling),
    ],
  ),
  _Case(
    'pay-tell-them',
    '/proposal/a',
    items: [
      pay('a', author: me, approvals: [me]),
    ],
    keyboard: true,
    after: (t) => _tap(t, 'Tell them'),
  ),
  _Case(
    'compose-held',
    '/send?amount=0&memo=Q1 grants',
    held: 100,
    quote: quoteOf(),
    items: [_waiting],
    after: (t) => _type(t, '60'),
  ),
  const _Case('create-off', '/create'),
  _Case(
    'create-more',
    '/create',
    after: (t) async {
      await t.scrollUntilVisible(
        find.text('More options'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.ensureVisible(find.text('More options'));
      await t.pump();
      await t.tap(find.text('More options'));
      await t.pump();
      await t.drag(find.byType(Scrollable).first, const Offset(0, -900));
    },
  ),
  _Case(
    'create-on',
    '/create',
    after: (t) async {
      await t.scrollUntilVisible(
        find.byType(AppSwitch),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.ensureVisible(find.byType(AppSwitch));
      await t.pump();
      await t.tap(find.byType(AppSwitch));
    },
  ),
  const _Case('join', '/join'),
  _Case('settings-off', '/settings', policy: _pol(off: true)),
  const _Case('settings-on', '/settings'),
  const _Case('signers', '/signers'),
  const _Case('signers-one-backup', '/signers', backups: {me}),
  _Case('signers-changing', '/signers', changes: [_approveAsk]),
  _Case(
    'plan-replace',
    '/signers/change?leave=$ravi&join=1',
    preview: previewWith(waitSecs: _twoDays),
  ),
  _Case(
    'plan-add',
    '/signers/change?join=1',
    preview: previewWith(waitSecs: _twoDays),
  ),
  _Case(
    'plan-remove',
    '/signers/change?leave=$ravi',
    preview: previewWith(everyone: true, waitSecs: _twoDays),
  ),
  _Case(
    'plan-fewer',
    '/signers/change?leave=$ravi',
    preview: previewWith(waitSecs: _twoDays),
    vault: () => FakeVault(ThreeOfFiveState()),
    after: (t) => t.tap(
      find
          .descendant(
            of: find.byType(ChangePlanScreen),
            matching: find.byType(AppButton),
          )
          .first,
    ),
  ),
  const _Case('change-invite', '/signers/change/c1/invite'),
  _Case(
    'change-waiting-join',
    '/signers/change/c1',
    changes: [
      change(
        'c1',
        stage: members.MemberChangeStage.waitingForJoiners,
        action: members.MemberChangeAction.waitForJoiners,
        joiners: [
          joiner(key: null, state: members.JoinerState.invited, words: null),
        ],
        canTakeBack: true,
        waitSecs: _twoDays,
      ),
    ],
  ),
  _Case('change-words-step', '/signers/change/c1', changes: [_wordsAsk]),
  _Case(
    'change-crowd',
    '/signers/change/c1',
    changes: [
      change(
        'c1',
        stage: members.MemberChangeStage.waitingForJoiners,
        action: members.MemberChangeAction.waitForJoiners,
        crowd: members.RoomCrowd.full,
        joiners: [
          joiner(
            words: null,
            state: members.JoinerState.joined,
            hasStarted: true,
          ),
        ],
      ),
    ],
  ),
  _Case('change-words', '/signers/change/c1/words/$nina', changes: [_wordsAsk]),
  _Case(
    'change-backup',
    '/signers/change/c1',
    changes: [
      change(
        'c1',
        proposer: maya,
        action: members.MemberChangeAction.saveAndBackUp,
        joiners: [joiner(confirmed: true, state: members.JoinerState.named)],
        waitSecs: _twoDays,
      ),
    ],
  ),
  _Case(
    'declined-by-other',
    '/signers/change/c1',
    changes: [
      change(
        'c1',
        proposer: maya,
        action: members.MemberChangeAction.approve,
        joiners: [_newcomer],
        ready: [me, maya, nina],
        waitSecs: _twoDays,
        declined: [ravi],
        approvals: [maya],
      ),
    ],
  ),
  _Case(
    'declined-by-me',
    '/signers/change/c1',
    changes: [
      change(
        'c1',
        proposer: maya,
        action: members.MemberChangeAction.approve,
        joiners: [_newcomer],
        ready: [me, maya, nina],
        waitSecs: _twoDays,
        declined: [me],
        approvals: [maya],
      ),
    ],
  ),
  _Case(
    'declined-both',
    '/signers/change/c1',
    changes: [
      change(
        'c1',
        proposer: maya,
        action: members.MemberChangeAction.approve,
        joiners: [_newcomer],
        ready: [me, maya, nina],
        waitSecs: _twoDays,
        declined: [me, ravi],
        approvals: [maya],
      ),
    ],
  ),
  _Case(
    'change-reading',
    '/signers/change/c1',
    changes: [
      change(
        'c1',
        proposer: maya,
        action: members.MemberChangeAction.approve,
        joiners: [_newcomer],
        ready: [me, maya, nina],
        waitSecs: _twoDays,
        approvals: [maya],
      ),
    ],
    reading: (readTo: 3543000, height: 3543405),
  ),
  _Case(
    'limit-declined',
    '/spending-policy/change/c1',
    policy: _pol(
      changes: [
        _change('c1', policy: policyOf(200), declined: [ravi]),
      ],
    ),
  ),
  _Case(
    'limit-edit-hides',
    '/spending-policy/edit',
    contact: contactWith(knowMore: [maya]),
  ),
  _Case('home-reading', '/home', reading: (readTo: 3543000, height: 3543405)),
  _Case(
    'status-reading',
    '/status',
    reading: (readTo: 3543000, height: 3543405),
  ),
  for (final (name, path) in [('home', '/home'), ('status', '/status')])
    _Case(
      '$name-unchecked',
      path,
      serverClock: readUntil(
        3543405,
        3543405,
        lastFullCheck: DateTime(2026, 12, 18, 9, 5),
      ),
    ),
  _Case(
    'pay-cant-tell',
    '/proposal/a',
    items: [
      pay(
        'a',
        amount: 20,
        author: me,
        approvals: [me, maya],
        waits: false,
        stage: rust.ProposalStage.cantTellYet,
        steps: _mine,
      ),
    ],
    reading: (readTo: 3543000, height: 3543405),
  ),
  _Case(
    'left-unread',
    '/unapproved',
    offline: true,
    unapproved: [spent(_txid, minedHeight: tipHeight - 3)],
  ),
  _Case(
    'left-unread-receive',
    '/receive-real',
    offline: true,
    unapproved: [spent(_txid, minedHeight: tipHeight - 3)],
  ),
  _Case('change-approve', '/signers/change/c1', changes: [_approveAsk]),
  _Case(
    'change-approve-with-payment',
    '/signers/change/c1',
    changes: [
      change(
        'c1',
        proposer: maya,
        action: members.MemberChangeAction.approve,
        joiners: [_newcomer],
        ready: [me, maya, nina],
        moving: 42.3748,
        leftBehind: 100,
        waitSecs: _twoDays,
      ),
    ],
  ),
  _Case('change-fewer', '/signers/change/c1', changes: [_fewerNeeded]),
  _Case('home-change-fewer', '/home', changes: [_fewerNeeded], items: [_sent1]),
  _Case('change-approve-stuck', '/signers/change/c1', changes: [_strands]),
  _Case('change-old-stuck', '/signers/change/c1', changes: [_cutsOff(2)]),
  _Case(
    'change-old-movable',
    '/signers/change/c1',
    changes: [_cutsOff(2)],
    late: [lateAt()],
  ),
  _Case(
    'change-old-moving',
    '/signers/change/c1',
    changes: [_cutsOff(2)],
    late: [lateAt(move: 'p7')],
  ),
  _Case(
    'change-old-grew',
    '/signers/change/c1',
    changes: [_cutsOff(2)],
    next: [_cutsOff(3.5)],
    failChange: ZafeError(
      kind: ZafeErrorKind.stuckAmountChanged,
      message: '${zat(3.5)}',
      endpoint: ZafeEndpoint.none,
    ),
    after: (t) async {
      final button = find.widgetWithText(AppButton, 'Approve the change');
      if (button.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          button,
          200,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await t.ensureVisible(button);
      await t.tap(button);
    },
  ),
  _Case(
    'plan-old-stuck',
    '/signers/change?leave=$ravi',
    preview: previewWith(stuckAtOld: [stuckAfter()], waitSecs: _twoDays),
    late: [lateAt()],
  ),
  _Case(
    'home-old-payments',
    '/home',
    items: [
      _waiting,
      pay('o', amount: 15, memo: 'Hosting'),
      _sent1,
    ],
    atOldAddress: {'w', 'o'},
  ),
  _Case(
    'pay-old-waiting',
    '/proposal/w',
    items: [_waiting],
    atOldAddress: {'w'},
  ),
  _Case('pay-old-open', '/proposal/a', items: [pay('a')], atOldAddress: {'a'}),
  _Case(
    'pay-old-cancelling',
    '/proposal/a',
    items: [
      pay(
        'a',
        approvals: [maya, me],
        stage: rust.ProposalStage.cancelling,
        cancelSigners: [me],
        steps: [..._steps, step(rust.ProposalStep.cancelAsked, me, _cancelAt)],
      ),
    ],
    atOldAddress: {'a'},
  ),
  _Case(
    'pay-again-waits',
    '/proposal/a',
    items: [
      pay(
        'a',
        author: me,
        approvals: [me],
        waits: false,
        stage: rust.ProposalStage.stopped,
        steps: [..._mine, step(rust.ProposalStep.takenBack, me, _cancelAt)],
      ),
      pay(
        'c1',
        amount: 15,
        author: ravi,
        approvals: [maya, me],
        stage: rust.ProposalStage.cancelling,
        cancelSigners: [me, maya],
      ),
    ],
    again: quoteOf(cancelFirst: 'c1'),
  ),
  _Case('request-moving', '/proposal/a', items: [pay('a')], changes: [_moving]),
  const _Case(
    'home-seat-unknown',
    '/home',
    joined: true,
    seatFails: true,
    total: 0,
  ),
  const _Case(
    'receive-seat-unknown',
    '/receive-real',
    joined: true,
    seatFails: true,
    total: 0,
  ),
  const _Case(
    'receive-seat-over',
    '/receive-real',
    joined: true,
    inEffect: false,
    over: [maya],
    total: 0,
  ),
  const _Case('home-just-became-signer', '/home', joined: true),
  _Case(
    'change-in-the-way',
    '/signers/change/c1',
    items: [_waiting],
    changes: [
      change(
        'c1',
        action: members.MemberChangeAction.approve,
        leaving: [ravi, maya],
        newThreshold: 2,
        newMembers: 2,
        joiners: [_newcomer],
        ready: [me, nina],
        moving: 42.3748,
        leftBehind: 100,
        stuck: 100,
        lateCanFollow: false,
        waitSecs: _twoDays,
        blockers: [blocker()],
      ),
    ],
  ),
  _Case(
    'change-blockers',
    '/signers/change/c1',
    changes: [
      change(
        'c1',
        action: members.MemberChangeAction.approve,
        leaving: [ravi, maya],
        newThreshold: 2,
        newMembers: 2,
        joiners: [_newcomer],
        ready: [me, nina],
        lateCanFollow: false,
        waitSecs: _twoDays,
        blockers: [
          blocker(
            state: members.MemberChangeBlockerState.beingCancelled,
            clearAt: heightAt(goesOut),
          ),
          blocker(
            kind: members.MemberChangeBlockerKind.tooManyCoins,
            state: members.MemberChangeBlockerState.combineCoins,
            id: '',
            amount: 0,
          ),
        ],
      ),
    ],
  ),
  _Case(
    'change-wait-others',
    '/signers/change/c1',
    changes: [
      change(
        'c1',
        proposer: maya,
        action: members.MemberChangeAction.waitForOthers,
        joiners: [_newcomer],
        ready: [me, maya, nina],
        approvals: [me],
        waitSecs: _twoDays,
        approveBy: heightAt(expires),
      ),
    ],
  ),
  _Case(
    'change-lapsed',
    '/signers/change/c1',
    changes: [
      change(
        'c1',
        proposer: maya,
        stage: members.MemberChangeStage.lapsed,
        action: members.MemberChangeAction.approve,
        joiners: [_newcomer],
        ready: [me, maya, nina],
        waitSecs: _twoDays,
      ),
    ],
  ),
  _Case(
    'change-called-off',
    '/signers/change/c1',
    changes: [
      change(
        'c1',
        proposer: maya,
        stage: members.MemberChangeStage.calledOff,
        action: members.MemberChangeAction.approve,
        joiners: [_newcomer],
        ready: [me, maya, nina],
        waitSecs: _twoDays,
      ),
    ],
  ),
  _Case(
    'change-no-policy',
    '/signers/change/c1',
    policy: _pol(off: true),
    changes: [
      change(
        'c1',
        proposer: maya,
        action: members.MemberChangeAction.approve,
        joiners: [_newcomer],
        ready: [me, maya, nina],
      ),
    ],
  ),
  _Case(
    'change-leaver-ask',
    '/signers/change/c1',
    changes: [
      change(
        'c1',
        proposer: maya,
        leaving: [me],
        action: members.MemberChangeAction.approve,
        joiners: [_newcomer],
        ready: [maya, ravi, nina],
        waitSecs: _twoDays,
      ),
    ],
  ),
  _Case('change-moving', '/signers/change/c1', changes: [_moving]),
  _Case(
    'change-done-wait',
    '/signers/change/c1',
    changes: [
      change(
        'c1',
        stage: members.MemberChangeStage.done,
        action: members.MemberChangeAction.follow,
        joiners: [_newcomer],
        approvals: [me, maya],
        followsAt: tipHeight + 20,
      ),
    ],
  ),
  _Case(
    'change-done',
    '/signers/change/c1',
    changes: [
      change(
        'c1',
        stage: members.MemberChangeStage.done,
        action: members.MemberChangeAction.follow,
        joiners: [_newcomer],
        approvals: [me, maya],
        canFollow: true,
      ),
    ],
  ),
  _Case(
    'change-leaving',
    '/signers/change/c1',
    changes: [
      change(
        'c1',
        proposer: maya,
        leaving: [me],
        stage: members.MemberChangeStage.waiting,
        joiners: [_newcomer],
        approvals: [maya, ravi],
        movesAt: heightAt(goesOut),
        waitSecs: _twoDays,
      ),
    ],
  ),
  _Case(
    'change-left',
    '/signers/change/c1',
    total: 0,
    changes: [
      change(
        'c1',
        proposer: maya,
        leaving: [me],
        stage: members.MemberChangeStage.done,
        action: members.MemberChangeAction.left,
        joiners: [_newcomer],
      ),
    ],
  ),
  _Case(
    'change-taken-back',
    '/signers/change/c1',
    changes: [
      change('c1', stage: members.MemberChangeStage.takenBack, joining: 1),
    ],
  ),
  _Case('home-change-ask', '/home', changes: [_approveAsk], items: [_sent1]),
  _Case('home-change-moving', '/home', changes: [_moving], items: [_sent1]),
  _Case(
    'home-change-moving-due',
    '/home',
    items: [_sent1],
    changes: [
      change(
        'c1',
        stage: members.MemberChangeStage.waiting,
        joiners: [_newcomer],
        ready: [me, maya, nina],
        approvals: [me, maya],
        movesAt: tipHeight - 2,
        waitSecs: _twoDays,
      ),
    ],
  ),
  _Case(
    'home-moved',
    '/home',
    total: 0,
    items: [_sent1],
    changes: [
      change(
        'c1',
        stage: members.MemberChangeStage.done,
        action: members.MemberChangeAction.follow,
        joiners: [_newcomer],
        approvals: [me, maya],
        followsAt: tipHeight + 20,
      ),
    ],
  ),
  _Case(
    'home-switched',
    '/home',
    items: [_sent1],
    past: [PastChange(at: now, text: 'A new signer replaces Ravi')],
  ),
  _Case(
    'home-change-ended',
    '/home',
    items: [_sent1],
    changes: [
      change('c1', stage: members.MemberChangeStage.takenBack, joining: 1),
    ],
  ),
  _Case(
    'home-left',
    '/home',
    total: 0,
    items: [_sent1],
    changes: [
      change(
        'c1',
        proposer: maya,
        leaving: [me],
        stage: members.MemberChangeStage.done,
        action: members.MemberChangeAction.left,
        joiners: [_newcomer],
      ),
    ],
  ),
  const _Case(
    'home-join-backup',
    '/home',
    joined: true,
    inEffect: false,
    total: 0,
    joinPending: true,
  ),
  const _Case(
    'home-not-signer',
    '/home',
    joined: true,
    inEffect: false,
    total: 0,
  ),
  const _Case(
    'home-join-over',
    '/home',
    joined: true,
    inEffect: false,
    total: 0,
    over: [maya],
  ),
  const _Case(
    'receive-not-signer',
    '/receive-real',
    joined: true,
    inEffect: false,
    total: 0,
  ),
  _Case('receive-moving', '/receive-real', changes: [_moving]),
  const _Case('join-change-invite', '/join-change'),
  _Case(
    'home-late',
    '/home',
    items: [_sent1],
    late: [
      members.LateCoinsInfo(
        address: 't3old',
        amountZat: zat(0.5),
        holders: 2,
        required_: 2,
        isStuck: false,
        canSign: true,
      ),
      members.LateCoinsInfo(
        address: 't3older',
        amountZat: zat(2),
        holders: 1,
        required_: 2,
        isStuck: true,
        canSign: true,
      ),
    ],
  ),
  const _Case('joining-wait', '/setup', joining: true, peers: []),
  const _Case('joining-words', '/setup', joining: true),
  const _Case(
    'joining-crowd',
    '/setup',
    joining: true,
    crowd: members.RoomCrowd.unusual,
    peers: [
      members.JoinPeer(member: maya, isProposer: true, hasStarted: true),
      members.JoinPeer(member: ravi, isProposer: false, hasStarted: true),
    ],
  ),
  _Case(
    'joining-confirmed',
    '/setup',
    joining: true,
    after: (t) => _tap(t, kReadOutAndMatch),
  ),
  const _Case('joined', '/joined', joined: true, inEffect: false, total: 0),
  const _Case(
    'joining-after',
    '/join-words',
    joined: true,
    inEffect: false,
    total: 0,
  ),
  _Case(
    'home-collecting',
    '/home',
    held: 100,
    items: [
      pay('a', author: me, approvals: [me]),
      _sent1,
      _sent2,
    ],
  ),
  _Case('home-asked', '/home', held: 100, items: [pay('a'), _sent1, _sent2]),
  _Case('home-waiting', '/home', held: 100, items: [_waiting, _sent1, _sent2]),
  _Case(
    'home-both',
    '/home',
    held: 100,
    items: [
      _audit(author: maya),
      _waiting,
      _sent1,
      _sent2,
    ],
  ),
  _Case(
    'home-cancelling',
    '/home',
    held: 100,
    items: [
      pay(
        'a',
        approvals: [maya, me],
        stage: rust.ProposalStage.cancelling,
        cancelSigners: [me, maya],
      ),
      _sent1,
      _sent2,
    ],
  ),
  _Case(
    'home-cancelled-mine',
    '/home',
    items: [
      pay(
        'a',
        author: me,
        approvals: [me, maya],
        stage: rust.ProposalStage.cancelled,
        canceller: ravi,
        settled: _confirmedAt,
      ),
      _sent1,
      _sent2,
    ],
  ),
  _Case(
    'home-ready',
    '/home',
    held: 100,
    clockNow: goesOut.add(const Duration(hours: 1)),
    items: [
      pay('a', approvals: [maya, me], stage: rust.ProposalStage.approved),
      _sent1,
      _sent2,
    ],
  ),
  _Case(
    'home-policy-scheduled',
    '/home',
    policy: _pol(scheduled: true),
    items: [_sent1, _sent2],
  ),
  _Case(
    'home-policy-ask',
    '/home',
    policy: _pol(changes: [_change('c1', policy: policyOf(200))]),
    items: [_sent1, _sent2],
  ),
  _Case(
    'home-server-behind',
    '/home',
    held: 100,
    clockNow: now.add(const Duration(hours: 2)),
    items: [_waiting, _sent1, _sent2],
  ),
  _Case('activity', '/activity', held: 100, items: [_waiting, _sent1, _sent2]),
  _Case('policy-off', '/spending-policy', policy: _pol(off: true)),
  const _Case('policy-on', '/spending-policy'),
  _Case(
    'policy-enforced',
    '/spending-policy',
    after: (t) => _tap(t, 'How it\'s enforced'),
  ),
  _Case(
    'policy-set',
    '/spending-policy/edit',
    policy: _pol(off: true),
    after: (t) => _type(t, '50'),
  ),
  _Case(
    'policy-change-looser',
    '/spending-policy/edit',
    after: (t) => _type(t, '200'),
  ),
  _Case(
    'policy-change-stricter',
    '/spending-policy/edit',
    after: (t) => _type(t, '20'),
  ),
  const _Case('policy-turn-off', '/spending-policy/edit?off=1'),
  _Case(
    'policy-pending',
    '/spending-policy',
    policy: _pol(
      changes: [_change('c5', policy: policyOf(200), mine: true, author: me)],
    ),
  ),
  _Case(
    'policy-scheduled',
    '/spending-policy',
    policy: _pol(
      scheduled: true,
      changes: [
        _change('c6', policy: policyOf(200), mine: true, accepted: true),
      ],
    ),
  ),
  _Case(
    'policy-ask-looser',
    '/spending-policy/change/c1',
    policy: _pol(changes: [_change('c1', policy: policyOf(200))]),
  ),
  _Case(
    'policy-ask-stricter',
    '/spending-policy/change/c1',
    policy: _pol(changes: [_change('c1', policy: policyOf(20), waits: false)]),
  ),
  _Case(
    'policy-ask-off',
    '/spending-policy/change/c1',
    policy: _pol(changes: [_change('c1')]),
  ),
  _Case(
    'policy-ask-paused',
    '/spending-policy/change/c1',
    policy: _pol(changes: [_change('c1', policy: policyOf(200))]),
    serverClock: serverClock(rust.HeightCheck.ahead),
  ),
  _Case(
    'policy-ask-hides',
    '/spending-policy/change/c1',
    policy: _pol(changes: [_change('c1', policy: policyOf(200))]),
    contact: contactWith(knowMore: [maya]),
  ),
  _Case(
    'change-approve-paused',
    '/signers/change/c1',
    changes: [_trustedAsk],
    serverClock: serverClock(rust.HeightCheck.wrongTime),
  ),
  _Case(
    'change-approve-hides',
    '/signers/change/c1',
    changes: [_trustedAsk],
    contact: contactWith(knowMore: [maya]),
  ),
  _Case('welcome', '/welcome', vault: () => FakeVault(const VaultState())),
  const _Case('restore', '/restore'),
  _Case(
    'restore-typing',
    '/restore',
    keyboard: true,
    after: (t) => _focusOn(t, 'The 12 words from your backup'),
  ),
  _Case(
    'activity-before-change',
    '/activity',
    items: [_sent1],
    before: sentBeforeTheChange,
  ),
  _Case(
    'home-before-change',
    '/home',
    items: [_sent1],
    before: sentBeforeTheChange,
  ),
  for (final id in ['paid', 'move', 'stopped', 'home'])
    _Case('past-$id', '/proposal/$id', before: sentBeforeTheChange),
  _Case('past-unlogged', '/left/gone', before: sentBeforeTheChange),
  _Case(
    'pay-cancelled-held',
    '/proposal/a',
    items: [
      withHeld(
        pay(
          'a',
          stage: rust.ProposalStage.cancelled,
          canceller: me,
          settled: now,
        ),
        rust.StillHeld(amountZat: zat(5), untilHeight: tipHeight + 30),
      ),
    ],
  ),
  _Case(
    'receive-old',
    '/receive-real',
    changes: [
      change('c1', stage: members.MemberChangeStage.done, canFollow: true),
    ],
  ),
  _Case(
    'receive-old-not-yet',
    '/receive-real',
    changes: [change('c1', stage: members.MemberChangeStage.done)],
  ),
  _Case(
    'change-words-confirmed',
    '/signers/change/c1/words/$nina',
    changes: [
      change(
        'c1',
        proposer: maya,
        action: members.MemberChangeAction.saveAndBackUp,
        joiners: [joiner(confirmed: true)],
      ),
    ],
  ),
  const _Case('no-backup', '/no-backup'),
  const _Case('backup-prompt', '/backup-prompt'),
  const _Case('export', '/export'),
  _Case('export-check', '/export', after: (t) => _tap(t, 'I saved them')),
  _Case(
    'export-copied',
    '/export',
    vault: () => FakeVault(JoinedVaultState()),
    after: _copyBackup,
  ),
  _Case(
    'export-leave',
    '/export',
    vault: () => FakeVault(JoinedVaultState()),
    after: _leaveBackup,
  ),
  _Case(
    'setup-invite',
    '/create-setup',
    vault: () => SetupVault(setupProgress()),
  ),
  _Case(
    'setup-invite-joined',
    '/create-setup',
    vault: () => SetupVault(setupProgress(members: [me, maya])),
  ),
  _Case(
    'setup-joiner',
    '/create-setup',
    vault: () =>
        SetupVault(setupProgress(isCreator: false, members: [maya, me])),
  ),
  _Case(
    'setup-words-wait',
    '/create-setup',
    vault: () => SetupVault(
      setupProgress(members: members3, sealed: true, waitingFor: [ravi]),
    ),
  ),
  _Case(
    'setup-words',
    '/create-setup',
    vault: () => SetupVault(
      setupProgress(
        members: members3,
        sealed: true,
        words: 'regular fancy about business',
      ),
    ),
  ),
  _Case('send-recipient', '/send', items: _paid),
  _Case('send-recipient-typing', '/send', items: _paid, keyboard: true),
  _Case(
    'compose-typing',
    '/send?amount=0&memo=Q1 grants',
    keyboard: true,
    quote: quoteOf(sendsAt: heightAt(goesOut), approveBy: heightAt(approveBy)),
    after: (t) => _type(t, '80'),
  ),
  const _Case('create-typing', '/create', keyboard: true),
  const _Case('join-typing', '/join', keyboard: true),
  _Case(
    'policy-set-typing',
    '/spending-policy/edit',
    keyboard: true,
    after: (t) => _type(t, '50'),
  ),
  _Case('signer-menu', '/signers', after: (t) => _tap(t, 'Ravi')),
  const _Case('protection', '/protection'),
  const _Case('status', '/status'),
  const _Case('primer', '/primer'),
  const _Case('receive', '/receive-real'),
  const _Case('receive-left', '/receive-real', left: true),
  _Case(
    'home-unapproved',
    '/home',
    items: [_sent1],
    unapproved: [spent(_txid, minedHeight: tipHeight - 3)],
  ),
  _Case(
    'unapproved',
    '/unapproved',
    unapproved: [
      spent(
        _txid,
        blockTimeSecs: secs(DateTime(2026, 12, 23, 8, 40)).toInt(),
        payees: [rust.SpendPayee(address: payee, amountZat: zat(4))],
        hidden: true,
      ),
    ],
  ),
  const _Case('home-empty', '/home', total: 0),
  _Case(
    'receive-unsafe',
    '/receive-real',
    unapproved: [spent(_txid, minedHeight: tipHeight - 3)],
  ),
  _Case(
    'nine-request',
    '/proposal/a',
    isNine: true,
    items: [
      pay(
        'a',
        author: _nineKey(1),
        threshold: 5,
        approvals: [for (var i = 1; i < 4; i++) _nineKey(i)],
      ),
    ],
  ),
  _Case(
    'nine-cancelling',
    '/proposal/a',
    isNine: true,
    items: [
      pay(
        'a',
        author: _nineKey(1),
        threshold: 5,
        approvals: [_nineKey(1), _nineKey(2)],
        stage: rust.ProposalStage.cancelling,
        cancelSigners: [me],
        canceller: me,
        steps: [step(rust.ProposalStep.cancelAsked, me, _cancelAt)],
      ),
    ],
  ),
  _Case(
    'nine-home',
    '/home',
    isNine: true,
    items: [
      pay('a', author: _nineKey(1), threshold: 5, approvals: [_nineKey(1)]),
    ],
  ),
  _Case(
    'nine-unapproved',
    '/unapproved',
    isNine: true,
    unapproved: [spent(_txid, minedHeight: tipHeight - 3)],
  ),
  _Case(
    'unapproved-old-keys',
    '/unapproved',
    past: [PastChange(at: now, text: 'A new signer replaces Ravi')],
    unapproved: [
      spent(
        _txid,
        minedHeight: tipHeight - 900,
        blockTimeSecs: secs(proposedAt).toInt(),
      ),
    ],
  ),
  _Case(
    'home-recalled',
    '/home',
    items: [
      pay(
        's2',
        memo: '',
        stage: rust.ProposalStage.sent,
        settled: DateTime(2026, 12, 20, 17),
      ),
      pay(
        's1',
        stage: rust.ProposalStage.sent,
        settled: DateTime(2026, 12, 12, 17),
      ),
    ],
  ),
  _Case('receive-left', '/receive-real', changes: [_removedMe]),
  _Case(
    'plan-phone',
    '/signers/change?leave=$ravi&join=1&phone=1',
    preview: previewWith(waitSecs: _twoDays),
  ),
  _Case(
    'invite-phone',
    '/signers/change/c1/invite?phone=1',
    changes: [_moving],
  ),
  _Case(
    'change-cancel-asked',
    '/signers/change/c1',
    changes: [_moving],
    items: [
      pay('stop', author: maya, approvals: [maya], payments: const []),
    ],
  ),
  _Case('left-keep-key', '/signers/change/c1', changes: [_removedCutOff]),
  _Case(
    'six-words-change',
    '/signers/change/c1/words/$nina',
    changes: [
      change(
        'c1',
        proposer: maya,
        stage: members.MemberChangeStage.waitingForJoiners,
        action: members.MemberChangeAction.compareWords,
        joiners: [joiner(words: _sixWords)],
        joining: 1,
      ),
    ],
  ),
  const _Case(
    'six-words-joining',
    '/setup',
    joining: true,
    peers: [
      members.JoinPeer(member: maya, isProposer: true, words: _sixWords),
      members.JoinPeer(member: ravi, isProposer: false, words: _sixWords),
    ],
  ),
  _Case(
    'setup-words-differ',
    '/create-setup',
    vault: () => SetupVault(
      setupProgress(
        members: members3,
        sealed: true,
        words: 'regular fancy about business',
      ),
    ),
    after: (t) => _tap(t, kDontMatch),
  ),
  _Case('join-nameless', '/join', after: (t) => _tap(t, 'Join vault')),
  _Case(
    'home-moved-ready',
    '/home',
    items: [_sent1],
    changes: [
      change(
        'c1',
        stage: members.MemberChangeStage.done,
        action: members.MemberChangeAction.follow,
        joiners: [_newcomer],
        approvals: [me, maya],
        canFollow: true,
      ),
    ],
  ),
  _Case(
    'home-left-busy',
    '/home',
    held: 100,
    items: [pay('a'), _waiting, _sent1],
    late: [
      members.LateCoinsInfo(
        address: 't3old',
        amountZat: zat(0.5),
        holders: 2,
        required_: 2,
        isStuck: false,
        canSign: true,
      ),
    ],
    changes: [
      change(
        'c1',
        proposer: maya,
        leaving: [me],
        stage: members.MemberChangeStage.done,
        action: members.MemberChangeAction.left,
        joiners: [_newcomer],
      ),
    ],
  ),
];

class _Links extends LinkedComputersNotifier {
  _Links(this.fake);
  final LinkedComputersState fake;
  @override
  LinkedComputersState build() => fake;
  @override
  Future<void> refresh({bool force = true}) async {}
  @override
  Future<void> unlink(String reader) async => throw relayDownError;
}

class _Drafts extends LinkDraftsNotifier {
  _Drafts(this.fake);
  final List<rust_link.LinkDraft> fake;
  @override
  List<rust_link.LinkDraft> build() => fake;
  @override
  Future<void> refresh() async {}
}

class _StillLinkedVault extends FakeVault {
  _StillLinkedVault(this.unlinked) : super(FakeVaultState());
  final Future<UnlinkedAll> unlinked;
  @override
  Future<UnlinkedAll> unlinkEveryComputer(
    String id, {
    Duration limit = const Duration(seconds: 20),
  }) => unlinked;
}

class _RemoveVault extends ConsumerWidget {
  const _RemoveVault();
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: Center(
      child: AppButton(
        onPressed: () => confirmRemoveVault(
          context,
          ref,
          vaultId: vaultId,
          name: 'Grants',
          threshold: 2,
        ),
        child: const Text('Remove'),
      ),
    ),
  );
}

Future<void> _askRemove(WidgetTester tester) async {
  await tester.runAsync(() => LinkRecords.put(vaultId, _record(_reader)));
  await tester.tap(find.text('Remove'));
  await settleTaps(tester);
}

const _reader = 'aa01';
const _reader2 = 'bb02';
final _linkedAt = DateTime(2026, 12, 6, 10);

LinkRecord _record(
  String reader, {
  rust_link.LinkDevice device = rust_link.LinkDevice.linux,
}) => LinkRecord(
  reader: reader,
  device: device,
  at: _linkedAt,
  state: LinkState.linked,
);

ComputerRow _computer(
  String reader,
  String name, {
  bool unknown = false,
  bool revoked = false,
}) => ComputerRow(
  reader: reader,
  name: name,
  linkedDay: _linkedAt,
  lastSeenDay: relayToday(DateTime.now()),
  unknown: unknown,
  revoked: revoked,
);

LinkedComputersState _computers(
  List<ComputerRow> rows, {
  Object? error,
  bool loaded = true,
}) => LinkedComputersState(
  rows: rows,
  records: [_record(_reader)],
  loaded: loaded,
  error: error,
);

final _mineOnly = _computers([_computer(_reader, 'Linux computer')]);

rust_link.LinkDraft _draftOf(String uri) {
  final at = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  return rust_link.LinkDraft(
    id: 'request',
    readerHex: _reader,
    cursor: BigInt.one,
    uri: uri,
    createdAt: BigInt.from(at - 90),
    expiresAt: BigInt.from(at + 510),
  );
}

Widget _linkView(String view) => switch (view) {
  'intro' => LinkIntroView(onScan: () {}, onBack: () {}),
  'waiting' || 'words' => LinkCheckView(
    vaultId: vaultId,
    vaultName: 'Grants',
    rule: '2 of 3 to send',
    words: view == 'words' ? 'lamp river onion quiz' : null,
    onMatch: () async {},
    onMismatch: () {},
    onBack: () {},
  ),
  'expired-code' => LinkFailedView(
    title: 'Not linked',
    body: 'That code expired. Scan the new one on your computer.',
    onScanAgain: () {},
  ),
  _ => PaymentRequestView(
    from: 'From your computer',
    expired: view == 'draft-expired',
    problem: view == 'draft-bad' ? 'The address isn\'t valid' : '',
    payments: [
      ScannedPayment(
        address: payee,
        amountZat: zat(12.5),
        memo: 'December design work',
        label: '',
        message: '',
      ),
    ],
    vaults: [
      PayFromVault(
        id: vaultId,
        name: 'Grants',
        threshold: 2,
        members: 3,
        balanceZat: zat(142.3748),
        spendableZat: zat(142.3748),
      ),
    ],
    selectedId: vaultId,
    onSelect: (_) {},
    confirmed: view == 'draft-checked',
    onConfirm: () {},
    onContinue: () {},
    onDecline: () {},
  ),
};

List<_Case> _linkCases() => [
  for (final v in [
    'intro',
    'waiting',
    'words',
    'expired-code',
    'draft',
    'draft-checked',
    'draft-expired',
    'draft-bad',
  ])
    _Case('link-$v', '/lk/$v'),
  _Case('link-list-one', '/linked-computers', links: _mineOnly),
  _Case(
    'link-list-two',
    '/linked-computers',
    links: _computers([
      _computer(_reader, 'Linux computer'),
      _computer(_reader2, 'Mac'),
    ]),
  ),
  _Case(
    'link-list-unknown',
    '/linked-computers',
    links: _computers([
      _computer(_reader2, 'Computer', unknown: true),
      _computer(_reader, 'Linux computer'),
    ]),
  ),
  _Case(
    'link-list-gone',
    '/linked-computers',
    links: _computers([
      _computer(_reader2, 'Computer', unknown: true, revoked: true),
      ComputerRow.recorded(_record(_reader), beingTold: true),
    ]),
  ),
  _Case(
    'link-list-offline',
    '/linked-computers',
    links: _computers(const [], loaded: false, error: relayDownError),
  ),
  _Case(
    'link-list-unloaded',
    '/linked-computers',
    links: const LinkedComputersState(error: relayDownError),
  ),
  _Case(
    'link-unlink-ask',
    '/linked-computers',
    links: _mineOnly,
    after: (tester) async => tester.tap(find.text('Unlink')),
  ),
  _Case(
    'link-unlink-failed',
    '/linked-computers',
    links: _mineOnly,
    after: (tester) async {
      await tester.tap(find.text('Unlink'));
      await settleTaps(tester);
      await tester.tap(find.text('Unlink').last);
    },
  ),
  _Case(
    'link-home-draft',
    '/home',
    items: [_sent1],
    links: _mineOnly,
    drafts: [_draftOf('zcash:$payee?amount=12.5')],
  ),
  _Case(
    'link-home-draft-bad',
    '/home',
    items: [_sent1],
    links: _mineOnly,
    drafts: [_draftOf('zcash:nothing')],
  ),
  _Case(
    'link-home-unknown',
    '/home',
    items: [_sent1],
    links: _computers([_computer(_reader2, 'Computer', unknown: true)]),
  ),
  _Case('link-signers', '/signers', links: _mineOnly),
  const _Case('link-remove-ask', '/remove-vault', after: _askRemove),
  for (final (name, unlinked) in [
    ('offline', Future.value((left: 1, isListed: false))),
    ('unchecked', Future.value((left: 0, isListed: false))),
    ('waiting', Completer<UnlinkedAll>().future),
  ])
    _Case(
      'link-remove-$name',
      '/remove-vault',
      vault: () => _StillLinkedVault(unlinked),
      after: (tester) async {
        await _askRemove(tester);
        final rest = find.text(ActionButton.seeRest);
        for (var i = 0; i < 12 && rest.evaluate().isNotEmpty; i++) {
          await tester.tap(rest);
          await tester.pump(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));
        }
        await tester.tap(find.textContaining('Remove from'));
      },
    ),
];

Map<String, Widget Function(GoRouterState)> _routes() => {
  '/home': (_) => HomeView(onRefresh: () async {}),
  '/activity': (_) => const ActivityScreen(),
  '/proposal/:id': (s) => ProposalScreen(
    id: s.pathParameters['id']!,
    reconsiders: s.uri.queryParameters['approve'] == '1',
  ),
  '/proposal/:id/send': (_) => const SizedBox.shrink(),
  '/send': (s) {
    final amount = num.tryParse(s.uri.queryParameters['amount'] ?? '');
    return SendScreen(
      prefill: amount == null
          ? null
          : SendPrefill(
              payments: [
                if (s.uri.queryParameters.containsKey('many'))
                  for (final p in manyPayments)
                    rust.PaymentInput(
                      address: p.address,
                      amountZat: p.amountZat,
                      memo: p.memo,
                    )
                else
                  rust.PaymentInput(
                    address: payee,
                    amountZat: zat(amount),
                    memo: s.uri.queryParameters['memo'] ?? '',
                  ),
              ],
            ),
    );
  },
  '/receive': (_) => const SizedBox.shrink(),
  '/create': (_) => const CreateVaultScreen(),
  '/join': (_) => const JoinVaultScreen(initialInvite: 'zafe-invite-v4:abc'),
  '/join-change': (_) =>
      const JoinVaultScreen(initialInvite: 'zafe-join-v2:abc'),
  '/linked-computers': (_) => const LinkedComputersScreen(),
  '/lk/:view': (s) => _linkView(s.pathParameters['view']!),
  '/remove-vault': (_) => const _RemoveVault(),
  '/receive-real': (_) => const ReceiveScreen(),
  '/settings': (_) => const SettingsScreen(),
  '/signers': (_) => const Scaffold(body: SignersScreen()),
  '/signers/change': (s) => ChangePlanScreen(
    leaving: [?s.uri.queryParameters['leave']],
    joining: int.tryParse(s.uri.queryParameters['join'] ?? '') ?? 0,
    samePerson: s.uri.queryParameters['phone'] == '1',
  ),
  '/signers/change/:id': (s) => ChangeScreen(id: s.pathParameters['id']!),
  '/signers/change/:id/invite': (s) => ChangeInviteScreen(
    id: s.pathParameters['id']!,
    samePerson: s.uri.queryParameters['phone'] == '1',
  ),
  '/signers/change/:id/words/:joiner': (s) => ChangeWordsScreen(
    id: s.pathParameters['id']!,
    joiner: s.pathParameters['joiner']!,
  ),
  '/welcome': (_) => const WelcomeScreen(),
  '/restore': (_) => const RestoreScreen(),
  '/no-backup': (_) => const NoBackupScreen(),
  '/backup-prompt': (_) => const BackupPromptScreen(),
  '/export': (_) => const ExportScreen(),
  '/create-setup': (_) => const SetupScreen(),
  '/protection': (_) => const VaultProtectionScreen(),
  '/left/:txid': (s) => LeftScreen(txid: s.pathParameters['txid']!),
  '/unapproved': (_) => const UnapprovedScreen(),
  '/status': (_) => const SyncStatusScreen(),
  '/primer': (_) => const Scaffold(
    body: Align(
      alignment: Alignment.bottomCenter,
      child: NotificationPrimerSheet(),
    ),
  ),
  '/setup': (_) => const JoinChangeScreen(),
  '/joined': (_) => const JoinedScreen(),
  '/join-words': (_) => const JoinChangeScreen(after: true),
  '/spending-policy': (_) => const SpendingPolicyScreen(),
  '/spending-policy/edit': (s) =>
      PolicyEditorScreen(turnOff: s.uri.queryParameters['off'] == '1'),
  '/spending-policy/change/:id': (s) =>
      PolicyChangeScreen(id: s.pathParameters['id']!),
};

void main() {
  testWidgets('vault screens render without overflow', (tester) async {
    mockBridge();
    emptyPreferences();
    await tester.runAsync(loadAppFonts);
    final out = Directory(
      Platform.environment['VAULT_SHOTS_OUT'] ?? 'build/vault_shots',
    )..createSync(recursive: true);
    final only = Platform.environment['VAULT_SHOTS_ONLY'];
    final tags = Platform.environment['VAULT_SHOTS_TAGS']?.split(',');
    final problems = <String>[];
    addTearDown(tester.view.reset);
    final variants = <(String, Size, double, double, AppThemeData)>[
      ('390', const Size(390, 844), 1, 3, AppThemeData.dark),
      ('390_light', const Size(390, 844), 1, 3, AppThemeData.light),
      ('360_1x', const Size(360, 640), 1, 2, AppThemeData.dark),
      ('360_2x', const Size(360, 640), 2, 2, AppThemeData.dark),
      ('360_2x_light', const Size(360, 640), 2, 2, AppThemeData.light),
      ('360_1x_light', const Size(360, 640), 1, 2, AppThemeData.light),
      ('390_2x', const Size(390, 844), 2, 2, AppThemeData.dark),
      ('390_2x_light', const Size(390, 844), 2, 2, AppThemeData.light),
      ('411', const Size(411, 891), 1, 2, AppThemeData.dark),
      ('320_2x', const Size(320, 568), 2, 1, AppThemeData.dark),
      ('344_2x', const Size(344, 882), 2, 1, AppThemeData.dark),
      ('640x360', const Size(640, 360), 1, 1, AppThemeData.dark),
      ('640x360_2x', const Size(640, 360), 2, 1, AppThemeData.dark),
      ('800x1280', const Size(800, 1280), 1, 1, AppThemeData.dark),
    ];
    for (final c in [..._cases(), ..._linkCases()]) {
      if (only != null && !only.split(',').any(c.name.contains)) continue;
      for (final (tag, size, scale, ratio, theme) in variants) {
        if (tags != null && !tags.contains(tag)) continue;
        tester.view.devicePixelRatio = ratio;
        tester.view.physicalSize = size * ratio;
        final keyboard = !c.keyboard
            ? 0.0
            : size.height < 400
            ? 160.0
            : 260.0;
        final boundary = GlobalKey();
        final errors = <FlutterErrorDetails>[];
        final previous = FlutterError.onError;
        FlutterError.onError = errors.add;
        final router = GoRouter(
          initialLocation: c.location,
          routes: [
            for (final MapEntry(key: path, value: build) in _routes().entries)
              GoRoute(path: path, builder: (_, state) => build(state)),
          ],
        );
        FakeApi.addressLeft = c.left ? _txid : null;
        final overrides = <Override>[
          ...vaultOverrides(
            notifier: c.vault,
            items: [
              for (final p in c.items)
                c.atOldAddress.contains(p.id) ? atOld(p) : p,
            ],
            calls: [],
            sends: c.sends,
            changes: false,
            vault: c.isNine
                ? _NineState()
                : c.joining
                ? JoiningVaultState()
                : c.joined
                ? JoinedVaultState(total: c.total)
                : FakeVaultState(
                    total: c.total,
                    held: c.held,
                    at: c.name.contains('behind') ? null : c.clockNow,
                    error: c.offline ? offlineError : null,
                  ),

            relayError: c.offline
                ? offlineError
                : c.relayDown
                ? relayDownError
                : c.busy
                ? relayBusyError
                : null,
            review: c.review,
            policy: c.policy ?? _pol(),
            quote: c.quote,
            failCancel: c.failCancel,
            after: c.onCall,
            again: c.again,
            serverClock: switch (c.reading) {
              final r? => readUntil(r.readTo, r.height),
              null => c.serverClock,
            },
            contact: c.contact,
            isEarlierUnread: c.isEarlierUnread,
            backups: c.backups,
            names: c.isNine ? _nineNames : null,
            before: c.before,
            clockNow: c.clockNow,
          ),
          ...homeOverrides(unapproved: c.unapproved),
          serverToCheckWithProvider.overrideWithValue(
            kMainnetLightwalletdPresets.firstWhere(
              (p) => p.operator == 'Fastz',
            ),
          ),
          ...changeOverrides(
            changes: c.changes,
            late: c.late,
            next: c.next,
            isBusy: c.busy,
            failWith: c.failChange,
            previewOf: c.preview == null ? null : (_, _, _) => c.preview!,
            past: MemoryPastChanges(c.past),
          ),
          ...seatOverrides(
            inEffect: c.inEffect,
            over: c.over,
            fails: c.seatFails,
          ),
          setAsideProvider.overrideWith((ref) async => c.aside),
          if (c.joinPending)
            joinPendingProvider.overrideWith((ref) async => true),
          ...joinOverrides(peers: c.peers, crowd: c.crowd),
          vaultAddressProvider.overrideWithBuild(
            (_, _) => const AsyncData('t3XyVaultAddr9QmZkLw4TnB7cRf2HsD8pEu'),
          ),
          policyActionsProvider.overrideWith((Ref ref) => _Policy()),
          if (c.links case final links?)
            linkedComputersProvider.overrideWith(() => _Links(links)),
          if (c.drafts.isNotEmpty)
            linkDraftsProvider.overrideWith(() => _Drafts(c.drafts)),
        ];
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey('${c.name} $tag'),
            overrides: overrides,
            child: RepaintBoundary(
              key: boundary,
              child: MaterialApp.router(
                debugShowCheckedModeBanner: false,
                theme: theme == AppThemeData.dark
                    ? buildMaterialDarkTheme()
                    : buildMaterialLightTheme(),
                routerConfig: router,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(scale),
                    viewInsets: EdgeInsets.only(bottom: keyboard),
                  ),
                  child: AppTheme(data: theme, child: child!),
                ),
              ),
            ),
          ),
        );
        await settleTaps(tester);
        if (c.after case final after?) {
          try {
            await after(tester);
          } catch (e) {
            problems.add('${c.name} $tag: $e'.split('\n').first);
          }
          await settleTaps(tester);
        }
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final png = await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: ratio);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          return data!.buffer.asUint8List();
        });
        File('${out.path}/${c.name}_$tag.png').writeAsBytesSync(png!);
        final window = Offset.zero & Size(size.width, size.height - keyboard);
        for (final button in find.byType(AppButton).evaluate().toList()) {
          if (!button.mounted) continue;
          await Scrollable.ensureVisible(button);
          await tester.pump();
          if (!button.mounted) continue;
          final box = button.renderObject! as RenderBox;
          final r = (box.localToGlobal(Offset.zero) & box.size).deflate(1);
          if (!window.contains(r.topLeft) || !window.contains(r.bottomRight)) {
            problems.add(
              '${c.name} $tag: a button can\'t be scrolled into view',
            );
          }
        }
        FlutterError.onError = previous;
        for (final e in errors) {
          problems.add(
            '${c.name} $tag: ${e.exceptionAsString().split('\n').first}',
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }
    expect(problems, isEmpty, reason: problems.join('\n'));
  }, timeout: const Timeout(Duration(minutes: 30)));
}
