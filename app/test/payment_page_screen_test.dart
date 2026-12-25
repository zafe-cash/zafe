import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/formatting/chain_day.dart';
import 'package:zafe/src/features/home/unapproved_spend.dart';
import 'package:zafe/src/features/proposals/activity_screen.dart';
import 'package:zafe/src/features/proposals/left_screen.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import '../tool/screens/ui3_kit.dart' show loadFonts;
import 'support/fakes.dart';
import 'support/payments.dart';

Map<String, Widget Function(GoRouterState)> _routes() => {
  '/proposal/:id': (s) => ProposalScreen(id: s.pathParameters['id']!),
  '/proposal/:id/send': (_) => const Text('SEND ROUTE'),
  '/home': (_) => const Text('HOME ROUTE'),
  '/send': (_) => const Text('COMPOSE ROUTE'),
};

Future<List<String>> _open(
  WidgetTester tester,
  rust.ProposalInfo p, {
  rust.ReviewInfo? review,
  Object? failCancel,
  bool allowUnlock = true,
  List<rust.ProposalInfo> others = const [],
  List<rust.ProposalInfo> Function(String call)? after,
  double textScale = 1,
  Size size = const Size(600, 2400),
  bool hide = false,
}) async {
  final calls = <String>[];
  await pumpRoute(
    tester,
    location: '/proposal/${p.id}',
    routes: _routes(),
    size: size,
    textScale: textScale,
    overrides: vaultOverrides(
      items: [p, ...others],
      calls: calls,
      review: review,
      failCancel: failCancel,
      allowUnlock: allowUnlock,
      after: after,
      hideAmounts: hide,
      policy: rust.PolicyInfo(
        height: tipHeight,
        now: policy50,
        countedZat: zat(18.5),
        changes: const [],
      ),
    ),
  );
  return calls;
}

final _waiting = pay(
  'a1',
  approvals: [maya, me],
  stage: rust.ProposalStage.waiting,
  steps: [
    step(rust.ProposalStep.approved, maya, proposedAt),
    step(rust.ProposalStep.approved, me, now),
  ],
);

final _cancelling = pay(
  'a1',
  approvals: [maya, me],
  stage: rust.ProposalStage.cancelling,
  cancelSigners: [me, maya],
  canceller: me,
  steps: [step(rust.ProposalStep.cancelAsked, me, now)],
);

void main() {
  setUpAll(mockBridge);
  testWidgets('waiting page shows the date and one quiet cancel', (
    tester,
  ) async {
    await _open(tester, _waiting);
    final shown = shownText(tester);
    expect(shown, contains('Waiting'));
    expect(
      shown,
      contains('Goes out ${dayOf(goesOut)}'.replaceAll('\u00a0', ' ')),
    );
    expect(shown, contains('Any signer can cancel.'));
    expect(shown, contains('You approved'));
    expect(shown, contains('Held with it'));
    expect(find.text('Cancel for everyone'), findsOneWidget);
    expect(find.text('Approve'), findsNothing);
  });

  testWidgets('cancel asks, unlocks, then calls cancel once', (tester) async {
    final calls = await _open(tester, _waiting);
    await tester.tap(find.text('Cancel for everyone'));
    await settleTaps(tester);
    expect(find.text('Cancel this payment?'), findsOneWidget);
    expect(find.text('Keep it'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.tap(find.text('Cancel for everyone').last);
    await settleTaps(tester);
    expect(calls, ['unlock', 'cancel a1']);
  });

  testWidgets('both confirm buttons stay in view at 360x640 with 2.0 text', (
    tester,
  ) async {
    await _open(tester, _waiting, textScale: 2, size: const Size(360, 640));
    await tester.scrollUntilVisible(
      find.text('Cancel for everyone'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Cancel for everyone'));
    await tester.pump();
    await tester.tap(find.text('Cancel for everyone'));
    await settleTaps(tester);
    for (final label in ['Cancel for everyone', 'Keep it']) {
      final box = tester.getRect(find.text(label).last);
      expect(box.bottom, lessThanOrEqualTo(640), reason: label);
      expect(box.top, greaterThanOrEqualTo(0), reason: label);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Keep it cancels nothing', (tester) async {
    final calls = await _open(tester, _waiting);
    await tester.tap(find.text('Cancel for everyone'));
    await settleTaps(tester);
    await tester.tap(find.text('Keep it'));
    await settleTaps(tester);
    expect(calls, isEmpty);
  });

  testWidgets('a refused unlock cancels nothing', (tester) async {
    final calls = await _open(tester, _waiting, allowUnlock: false);
    await tester.tap(find.text('Cancel for everyone'));
    await settleTaps(tester);
    await tester.tap(find.text('Cancel for everyone').last);
    await settleTaps(tester);
    expect(calls, ['unlock']);
  });

  testWidgets(
    'a cancel that fails says so first and sending it again skips the dialog',
    (tester) async {
      final calls = await _open(
        tester,
        _waiting,
        failCancel: StateError('offline'),
      );
      await tester.tap(find.text('Cancel for everyone'));
      await settleTaps(tester);
      await tester.tap(find.text('Cancel for everyone').last);
      await settleTaps(tester);
      await tester.pump(const Duration(seconds: 4));
      expect(shownText(tester), contains('The cancel hasn\'t gone through'));
      expect(find.text('Try again'), findsOneWidget);
      calls.clear();
      await tester.tap(find.text('Try again'));
      await settleTaps(tester);
      expect(find.text('Cancel this payment?'), findsNothing);
      expect(calls, ['unlock', 'cancel a1']);
    },
  );

  for (final (answer, says) in [
    (
      const rust.CancelResult(
        missingSignatures: 0,
        problem: rust.CancelProblem.noAnswer,
      ),
      'No Zcash server has taken it yet. Zafe keeps trying while the app is open.',
    ),
    (
      const rust.CancelResult(
        missingSignatures: 0,
        problem: rust.CancelProblem.refused,
        networkSaid: 'bad-txns\nCALL <+1 555> now',
      ),
      'The Zcash server refused it. Zafe keeps trying while the app is open.',
    ),
  ]) {
    testWidgets('a cancel no server took is never called sent: $says', (
      tester,
    ) async {
      await _open(
        tester,
        _waiting,
        failCancel: answer,
        after: (_) => [_cancelling],
      );
      await tester.tap(find.text('Cancel for everyone'));
      await settleTaps(tester);
      await tester.tap(find.text('Cancel for everyone').last);
      await settleTaps(tester);
      await tester.pump(const Duration(seconds: 4));
      expect(shownText(tester), contains(says));
      expect(shownText(tester), contains('The cancel hasn\'t gone through'));
      expect(shownText(tester), contains('Cancelling'));
      expect(shownText(tester), contains('It can still go out'));
      expect(find.text('Try again'), findsOneWidget);
    });
  }

  testWidgets('a cancel that came too late only says it is checking', (
    tester,
  ) async {
    final calls = await _open(
      tester,
      _waiting,
      failCancel: const rust.CancelResult(
        missingSignatures: 0,
        problem: rust.CancelProblem.coinsMayBeSpent,
        networkSaid: 'spent <b>twice</b>',
      ),
      after: (_) => [_cancelling],
    );
    await tester.tap(find.text('Cancel for everyone'));
    await settleTaps(tester);
    await tester.tap(find.text('Cancel for everyone').last);
    await settleTaps(tester);
    await tester.pump(const Duration(seconds: 4));
    final shown = shownText(tester);
    expect(shown, contains('Checking whether it already went out'));
    expect(shown, contains('may have gone through first'));
    expect(shown, isNot(contains('has already moved')));
    expect(shown, contains('Server said'));
    expect(shown, contains('spent b twice b'));
    calls.clear();
    await tester.tap(find.text('Check now'));
    await settleTaps(tester);
    expect(calls, isEmpty);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a request within the limit: Approve and send, once', (
    tester,
  ) async {
    final p = pay('r1', amount: 12.5, memo: 'Audit', waits: false);
    final calls = await _open(tester, p);
    final shown = shownText(tester);
    expect(shown, contains('Maya asks to send'));
    expect(shown, contains('"Audit"'));
    expect(shown, contains('Checked on this phone'));
    expect(shown, isNot(contains('core says no')));
    expect(find.text('Decline'), findsOneWidget);
    await tester.tap(find.text('Approve and send'));
    await tester.tap(find.text('Approve and send'), warnIfMissed: false);
    await settleTaps(tester);
    expect(calls, ['unlock', 'approve r1']);
  });

  testWidgets(
    'Approve and Cancel stay in reach at 2.0, Decline ends the page',
    (tester) async {
      await _open(
        tester,
        pay('a1', approvals: [maya]),
        size: const Size(360, 640),
        textScale: 2,
      );
      await settleTaps(tester);
      expect(find.text('Payment request'), findsNothing);
      final cancel = find.text('Cancel for everyone');
      expect(cancel.hitTestable(), findsOneWidget);
      expect(tester.getRect(cancel).bottom, lessThanOrEqualTo(640));
      final decline = find.text('Decline');
      expect(decline.hitTestable(), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Declining won\'t stop it.'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await settleTaps(tester);
      expect(decline.hitTestable(), findsOneWidget);
      expect(cancel.hitTestable(), findsOneWidget);
    },
  );

  testWidgets('a request that waits says until when and why', (tester) async {
    final p = pay('r2');
    await _open(tester, p, review: reviewOk(waits: true));
    final shown = shownText(tester);
    expect(
      shown,
      contains('Waits until ${dayOf(goesOut)}'.replaceAll('\u00a0', ' ')),
    );
    expect(shown, contains('Over 50'));
    expect(find.text('Approve'), findsOneWidget);
    expect(find.text('Approve and send'), findsNothing);
  });

  testWidgets('first payment shows the whole address', (tester) async {
    final earlier = pay(
      'old',
      stage: rust.ProposalStage.sent,
      payments: [
        rust.PaymentInfo(address: 'u1other', amountZat: zat(1), memo: ''),
      ],
    );
    await _open(tester, pay('r3'), others: [earlier]);
    final shown = shownText(tester);
    expect(shown, contains('First payment to this address'));
    expect(shown, contains('u1k3v8m2 q9x7h5f4'));
  });

  testWidgets('don\'t approve: warning, no approve, cancel offered', (
    tester,
  ) async {
    final calls = await _open(
      tester,
      pay('r4'),
      review: reviewRefused(rust.RefusalReason.dontApprove),
    );
    final shown = shownText(tester);
    expect(shown, contains('Don\'t approve this'));
    expect(
      shown,
      contains('something this page doesn\'t show. Call Maya and Ravi.'),
    );
    expect(shown, isNot(contains('Checked on this phone')));
    expect(shown, isNot(contains('core says no')));
    expect(find.text('Cancel for everyone'), findsOneWidget);
    expect(find.textContaining('Approve'), findsNothing);
    expect(calls, isEmpty);
  });

  testWidgets('can\'t check now: reason line, approve disabled', (
    tester,
  ) async {
    final calls = await _open(
      tester,
      pay('r5'),
      review: reviewRefused(
        rust.RefusalReason.cantJudge,
        detail: rust.RefusalDetail.clock,
      ),
    );
    final shown = shownText(tester);
    expect(shown, contains('This phone can\'t check it now'));
    expect(
      shown,
      contains(
        'The Zcash server and this phone disagree on the time. Tap to see which is off.',
      ),
    );
    expect(shown, isNot(contains('core says no')));
    expect(find.text('Cancel for everyone'), findsOneWidget);
    await tester.tap(find.text('Approve'), warnIfMissed: false);
    await settleTaps(tester);
    expect(calls, isEmpty);
  });

  testWidgets('over: names the rival and who proposes again', (tester) async {
    final rival = pay(
      'rv',
      amount: 15,
      author: ravi,
      approvals: [ravi, maya],
      waits: false,
      stage: rust.ProposalStage.sending,
    );
    await _open(
      tester,
      pay('r6', amount: 30, memo: 'Hosting', waits: false),
      others: [rival],
      review: reviewRefused(
        rust.RefusalReason.over,
        detail: rust.RefusalDetail.rival,
        rival: 'rv',
      ),
    );
    final shown = shownText(tester);
    expect(shown, contains('Can\'t be approved'));
    expect(shown, contains('Ravi\'s 15'));
    expect(
      shown,
      contains(
        'was approved first. Nothing to do. Maya must propose it again.',
      ),
    );
  });

  testWidgets('an unknown refusal gets a plain line, never core\'s text', (
    tester,
  ) async {
    await _open(
      tester,
      pay('r7'),
      review: reviewRefused(
        rust.RefusalReason.cantJudge,
        detail: rust.RefusalDetail.other,
      ),
    );
    final shown = shownText(tester);
    expect(shown, contains('Try again in a few minutes.'));
    expect(shown, isNot(contains('core says no')));
  });

  testWidgets('decline lands on the page, where I can change my mind', (
    tester,
  ) async {
    final p = pay('r8');
    final calls = await _open(
      tester,
      p,
      after: (call) => call.startsWith('reject')
          ? [
              pay('r8', rejections: [me]),
            ]
          : [p],
    );
    await tester.tap(find.text('Decline'));
    await settleTaps(tester);
    await tester.pump(const Duration(seconds: 3));
    await settleTaps(tester);
    expect(calls, ['reject r8']);
    expect(find.text('HOME ROUTE'), findsNothing);
    expect(find.text('Approve instead'), findsOneWidget);
    expect(shownText(tester), contains('Ravi can still approve it'));
  });

  testWidgets('take back asks, unlocks and calls cancel', (tester) async {
    final p = pay(
      't1',
      amount: 12.5,
      memo: 'Audit',
      author: me,
      approvals: [me],
      waits: false,
    );
    final calls = await _open(tester, p);
    expect(find.text('Cancel for everyone'), findsNothing);
    await tester.tap(find.text('Take back'));
    await settleTaps(tester);
    expect(find.text('Take back this payment?'), findsOneWidget);
    await tester.tap(find.text('Take back').last);
    await settleTaps(tester);
    expect(calls, ['unlock', 't1'].map((c) => c == 't1' ? 'cancel t1' : c));
  });

  testWidgets('ready to send: Send now unlocks and opens the send route', (
    tester,
  ) async {
    final p = pay(
      's1',
      approvals: [maya, me],
      stage: rust.ProposalStage.approved,
    );
    final calls = await _open(tester, p);
    expect(shownText(tester), contains('Any signer can send it now. After '));
    await tester.tap(find.text('Send now'));
    await settleTaps(tester);
    expect(calls, ['unlock']);
    expect(find.text('SEND ROUTE'), findsOneWidget);
  });

  testWidgets('cancelling pages never offer Propose again to others', (
    tester,
  ) async {
    final p = pay(
      'c1',
      approvals: [maya, me],
      stage: rust.ProposalStage.cancelling,
      cancelSigners: [me, maya],
    );
    await _open(tester, p);
    expect(find.text('Propose again'), findsNothing);
    expect(shownText(tester), contains('Not confirmed yet'));
  });

  testWidgets('not approved in time: Propose again opens compose', (
    tester,
  ) async {
    final p = pay(
      'n1',
      author: me,
      approvals: [me],
      stage: rust.ProposalStage.notApproved,
    );
    await _open(tester, p);
    await settleTaps(tester);
    expect(shownText(tester), contains('Proposing again replaces this one.'));
    await tester.tap(find.text('Propose again'));
    await settleTaps(tester);
    expect(find.text('COMPOSE ROUTE'), findsOneWidget);
  });

  testWidgets('Approve instead approves from the page and stays on it', (
    tester,
  ) async {
    final declined = pay('d1', rejections: [me]);
    final calls = await _open(
      tester,
      declined,
      after: (call) => call.startsWith('approve')
          ? [
              pay(
                'd1',
                approvals: [maya, me],
                stage: rust.ProposalStage.waiting,
              ),
            ]
          : [declined],
    );
    await tester.tap(find.text('Approve instead'));
    await settleTaps(tester);
    await tester.pump(const Duration(seconds: 3));
    await settleTaps(tester);
    expect(calls, ['unlock', 'approve d1']);
    expect(find.text('Payment request'), findsNothing);
    expect(find.text('Decline'), findsNothing);
    expect(shownText(tester), contains('Any signer can cancel.'));
  });

  testWidgets('my own missing approval: Approve on the page, once', (
    tester,
  ) async {
    final mine = pay('m1', author: me, approvals: []);
    final calls = await _open(tester, mine);
    expect(find.text('Payment request'), findsNothing);
    await tester.tap(find.text('Approve'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'approve m1']);
    expect(find.text('Decline'), findsNothing);
  });

  testWidgets('a cancel that waits for approvals shows and opens it', (
    tester,
  ) async {
    final p = rust.ProposalInfo(
      id: 'k1',
      author: maya,
      isMine: false,
      payments: pay('x').payments,
      totalZat: zat(80),
      stage: rust.ProposalStage.approved,
      approvals: const [maya, me],
      rejections: const [],
      myVote: rust.MyVote.approved,
      threshold: 2,
      rejectionThreshold: 2,
      createdAt: secs(proposedAt),
      expiryHeight: heightAt(expires),
      holdsZat: zat(100),
      steps: const [],
      cancelSigners: const [],
      sentAnyway: false,
      oneMemberCancels: false,
      replacedBy: 'cancel9',
      competesWith: const [],
      nobodyAskedToCancel: false,
    );
    await _open(tester, p);
    final shown = shownText(tester);
    expect(shown, contains('A cancel is waiting for approvals'));
    expect(find.text('Cancel for everyone'), findsNothing);
    expect(find.text('Send now'), findsOneWidget);
  });

  testWidgets('a refused unlock never reads as Cancel asked', (tester) async {
    await _open(tester, _waiting, allowUnlock: false);
    await tester.tap(find.text('Cancel for everyone'));
    await settleTaps(tester);
    await tester.tap(find.text('Cancel for everyone').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Cancel asked'), findsNothing);
    await settleTaps(tester);
    expect(find.text('Cancel asked'), findsNothing);
    expect(find.text('Cancel for everyone'), findsOneWidget);
  });

  testWidgets('a cancel that fails on a collecting page still says so', (
    tester,
  ) async {
    final mine = pay('f1', author: me, approvals: [me]);
    await _open(tester, mine, failCancel: StateError('offline'));
    await tester.tap(find.text('Cancel for everyone'));
    await settleTaps(tester);
    await tester.tap(find.text('Cancel for everyone').last);
    await settleTaps(tester);
    expect(shownText(tester), contains('The cancel hasn\'t gone through'));
    expect(find.text('Cancel asked'), findsNothing);
  });

  testWidgets('the last decline needed asks first', (tester) async {
    final p = pay('l1', rejections: [ravi]);
    final calls = await _open(tester, p);
    await tester.tap(find.text('Decline'));
    await settleTaps(tester);
    expect(find.text('Decline this payment?'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.tap(find.text('Keep it'));
    await settleTaps(tester);
    expect(calls, isEmpty);
  });

  testWidgets('the amount on a request shows even with Hide amounts on', (
    tester,
  ) async {
    await _open(tester, pay('h1'), hide: true);
    expect(shownText(tester), contains('80.00'));
  });

  testWidgets('a payment that is gone offers a way on', (tester) async {
    await pumpRoute(
      tester,
      location: '/proposal/gone',
      routes: {..._routes(), '/activity': (_) => const Text('ACTIVITY ROUTE')},
      size: const Size(600, 2400),
      overrides: vaultOverrides(items: [_waiting], calls: []),
    );
    expect(shownText(tester), contains('This payment isn\'t here any more'));
    expect(find.text('Check again'), findsOneWidget);
    await tester.tap(find.text('See activity'));
    await settleTaps(tester);
    expect(find.text('ACTIVITY ROUTE'), findsOneWidget);
  });

  testWidgets('Tell them: the text can be edited and names no payment', (
    tester,
  ) async {
    await _open(tester, pay('t', author: me, approvals: [me]));
    await tester.tap(find.text('Tell them'));
    await settleTaps(tester);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(
      field.controller!.text,
      endsWith(
        ': a payment is waiting for your approval. Open Zafe to see it.',
      ),
    );
    expect(field.controller!.text, isNot(contains('80')));
    expect(find.text('Share'), findsOneWidget);
  });

  testWidgets('a long fact on a payment is shown whole on a phone', (
    tester,
  ) async {
    await tester.runAsync(loadFonts);
    await _open(
      tester,
      pay(
        'a1',
        approvals: [maya, me],
        stage: rust.ProposalStage.cancelling,
        canceller: me,
        holds: 80.99958,
      ),
      review: reviewOk(),
      size: const Size(360, 2400),
    );
    await settleTaps(tester);
    final value = find.textContaining('back when the cancel is through');
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: value, matching: find.byType(RichText)),
    );
    expect(paragraph.didExceedMaxLines, isFalse);
  });

  Future<void> openPast(WidgetTester tester, String at) => pumpRoute(
    tester,
    location: at,
    size: const Size(600, 2400),
    routes: {
      ..._routes(),
      '/left/:txid': (s) => LeftScreen(txid: s.pathParameters['txid']!),
    },
    overrides: vaultOverrides(
      items: const [],
      calls: [],
      before: rust.SentBefore(
        payments: [
          for (final (kind, p) in [
            (
              rust.PastKind.paid,
              pay(
                'paid',
                stage: rust.ProposalStage.sent,
                approvals: [maya, ravi],
                settled: proposedAt,
                txid: 'paid',
              ),
            ),
            (
              rust.PastKind.movedToNewSigners,
              pay(
                'move',
                stage: rust.ProposalStage.sent,
                payments: const [],
                settled: proposedAt,
                txid: 'move',
              ),
            ),
          ])
            rust.PastPayment(kind: kind, proposal: p, feeZat: zat(0.0002)),
        ],
        unlogged: [
          rust.UnloggedSpend(
            txid: 'gone',
            leftZat: zat(3),
            minedHeight: tipHeight - 8,
            blockTimeSecs: 0,
            confirmations: 9,
            isUnapproved: false,
          ),
        ],
      ),
    ),
  );

  testWidgets('a payment from before a change of signers opens whole', (
    tester,
  ) async {
    await openPast(tester, '/proposal/paid');
    await settleTaps(tester);
    final shown = shownText(tester);
    expect(shown, contains('80'));
    expect(shown, contains('Q1 grants'));
    expect(shown, contains('Maya'));
    expect(shown, contains('Ravi'));
    expect(shown, contains('0.0002'));
    expect(shown, contains('Tx ID'));
    expect(find.text('Share receipt'), findsOneWidget);
    expect(find.text('Cancel payment'), findsNothing);
  });

  testWidgets('the vault\'s own move says the money stayed', (tester) async {
    await openPast(tester, '/proposal/move');
    await settleTaps(tester);
    final shown = shownText(tester);
    expect(shown, contains('Moved to a new address'));
    expect(shown, contains('Only the network fee left.'));
    expect(shown, contains('0.0002'));
    expect(shown, isNot(contains('cancelled payment')));
    expect(find.text('Share receipt'), findsNothing);
  });

  testWidgets('money that left without a record says what is known', (
    tester,
  ) async {
    await openPast(tester, '/left/gone');
    await settleTaps(tester);
    final shown = shownText(tester);
    expect(shown, contains('Before a signer change'));
    expect(shown, contains('aren\'t on this phone'));
    expect(shown, contains('${tipHeight - 8}'));
  });

  for (final (row, page, facts) in [
    ('Audit', 'Sent', ['11', 'Audit', '0.0002', 'Share receipt']),
    ('Venue deposit', 'Cancelled', ['7', 'Venue deposit', 'It can\'t go out']),
    ('Moved to a new address', 'Moved to a new address', ['0.0002', 'Tx ID']),
    ('Before a signer change', 'Sent', ['3', 'Confirmations']),
    ('Sent without approval', 'Unapproved payment', ['5', 'fee included']),
  ]) {
    testWidgets('a tap in Activity opens what left before: $row', (
      tester,
    ) async {
      await pumpRoute(
        tester,
        location: '/activity',
        size: const Size(600, 2400),
        overrides: [
          ...vaultOverrides(
            items: const [],
            calls: [],
            before: sentBeforeTheChange,
          ),
          ...homeOverrides(unapproved: [spent('theft', left: 5)]),
        ],
        routes: {
          '/activity': (_) => const ActivityScreen(),
          '/proposal/:id': (s) => ProposalScreen(id: s.pathParameters['id']!),
          '/left/:txid': (s) => LeftScreen(txid: s.pathParameters['txid']!),
          '/unapproved': (_) => const UnapprovedScreen(),
        },
      );
      await settleTaps(tester);
      expect(find.text('Money left'), findsNothing);
      await tester.tap(find.textContaining(row).first);
      await settleTaps(tester);
      expect(find.byType(ActivityScreen), findsNothing);
      final shown = shownText(tester);
      for (final fact in [page, ...facts]) {
        expect(shown, contains(fact));
      }
    });
  }

  for (final (left, text) in [(31, '13 minutes'), (1, '1 minute'), (0, null)]) {
    testWidgets('after a cancel, held money says when it is back: $left', (
      tester,
    ) async {
      await _open(
        tester,
        withHeld(
          pay('a1', stage: rust.ProposalStage.cancelled, canceller: me),
          rust.StillHeld(amountZat: zat(5), untilHeight: tipHeight + left),
        ),
      );
      final shown = shownText(tester);
      if (text == null) {
        expect(shown, isNot(contains('Held with it')));
      } else {
        expect(shown, contains('Held with it'));
        expect(shown, matches(RegExp('5(\\.00)? \\w+, back in about $text')));
      }
    });
  }
}
