import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/config/network_config.dart';
import 'package:zafe/src/core/errors/zafe_error_copy.dart';
import 'package:zafe/src/core/formatting/member_label.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/signers/change_model.dart';
import 'package:zafe/src/features/signers/change_screens.dart';
import 'package:zafe/src/providers/member_changes_provider.dart';
import 'package:zafe/src/features/signers/join_change_screen.dart'
    show kSeatUnknown;
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/members.dart' as rust;
import 'package:zafe/src/rust/api/vault_ops.dart' as ops;

import 'support/fakes.dart';
import 'support/payments.dart';

Map<String, Widget Function(GoRouterState)> _routes() => {
  '/home': (_) => HomeView(onRefresh: () async {}),
  '/signers/change': (s) => ChangePlanScreen(
    leaving: [?s.uri.queryParameters['leave']],
    joining: int.tryParse(s.uri.queryParameters['join'] ?? '') ?? 0,
  ),
  '/signers/change/:id': (s) => ChangeScreen(id: s.pathParameters['id']!),
  '/signers/change/:id/invite': (s) => Text('INVITE ${s.pathParameters['id']}'),
  '/signers/change/:id/words/:joiner': (s) => ChangeWordsScreen(
    id: s.pathParameters['id']!,
    joiner: s.pathParameters['joiner']!,
  ),
  '/proposal/:id': (s) => Text('PAYMENT ${s.pathParameters['id']}'),
  '/send': (_) => const Text('COMPOSE ROUTE'),
};

Future<List<String>> _open(
  WidgetTester tester,
  String location, {
  List<rust.MemberChangeInfo> changes = const [],
  List<rust.LateCoinsInfo> late = const [],
  List<ops.ProposalInfo> items = const [],
  Object? failWith,
  bool followed = true,
  rust.MemberChangePreview Function(List<String>, int, int)? previewOf,
  bool isBackedUp = true,
  bool inEffect = true,
  List<String> over = const [],
  PastChangeStore? past,
  List<rust.MemberChangeInfo>? next,
  bool seatFails = false,
  Map<String, Widget Function(GoRouterState)> more = const {},
}) async {
  SharedPreferences.setMockInitialValues({});
  final calls = <String>[];
  await pumpRoute(
    tester,
    location: location,
    routes: {..._routes(), ...more},
    size: const Size(600, 2800),
    overrides: [
      ...vaultOverrides(
        items: items,
        calls: calls,
        changes: false,
        vault: inEffect && !seatFails ? null : JoinedVaultState(),
      ),
      ...homeOverrides(),
      ...changeOverrides(
        changes: changes,
        late: late,
        calls: calls,
        failWith: failWith,
        followed: followed,
        previewOf: previewOf,
        isBackedUp: isBackedUp,
        past: past,
        next: next,
      ),
      ...seatOverrides(inEffect: inEffect, over: over, fails: seatFails),
    ],
  );
  await settleTaps(tester);
  return calls;
}

void main() {
  setUpAll(mockBridge);

  testWidgets(
    'replace: says what happens, proposes after unlock, shows invite',
    (tester) async {
      final calls = await _open(tester, '/signers/change?leave=$ravi&join=1');
      final shown = shownText(tester);
      expect(shown, contains('Replace Ravi'));
      expect(shown, contains('2 of 3 to send'));
      expect(shown, contains('The vault gets a new address'));
      expect(shown, contains('Safety words, then new backups'));
      await tester.tap(find.text('Propose and invite'));
      await settleTaps(tester);
      await tester.pump(const Duration(seconds: 2));
      await settleTaps(tester);
      expect(calls, ['unlock', 'propose leave=1 join=1 k=2']);
      expect(find.text('INVITE new'), findsOneWidget);
    },
  );

  testWidgets('plan: warnings, wait and blockers come from the preview', (
    tester,
  ) async {
    final asked = <String>[];
    final calls = await _open(
      tester,
      '/signers/change?leave=$ravi',
      items: [
        pay('p9', approvals: [maya, me], stage: ops.ProposalStage.waiting),
      ],
      previewOf: (leaving, joining, k) {
        asked.add('${leaving.length} $joining $k');
        return previewWith(
          everyone: true,
          lateCanFollow: false,
          stuck: 3,
          waitSecs: 172800,
          blockers: [blocker(id: 'p9')],
        );
      },
    );
    final shown = shownText(tester);
    expect(asked, contains('1 0 2'));
    expect(shown, contains('Remove Ravi'));
    expect(shown, contains('2 of 2 to send'));
    expect(shown, contains('Was 2 of 3.'));
    expect(shown, contains('Every signer must approve every payment.'));
    expect(shown, isNot(contains('can\'t be moved by the signers who stay.')));
    expect(shown, contains('remove that signer alone first'));
    expect(
      shown,
      contains('The money moves about 2 days after 2 of 3 approve'),
    );
    expect(shown, contains('An approved 80'));
    await tester.tap(find.text('Propose'), warnIfMissed: false);
    await settleTaps(tester);
    expect(calls, isEmpty);
    await tester.tap(find.textContaining('payment is in the way'));
    await settleTaps(tester);
    expect(find.text('PAYMENT p9'), findsOneWidget);
  });

  testWidgets('plan: a clear preview says nothing extra and can be proposed', (
    tester,
  ) async {
    final calls = await _open(tester, '/signers/change?leave=$ravi');
    final shown = shownText(tester);
    expect(shown, isNot(contains('Every signer must approve')));
    expect(shown, contains('The money moves when 2 of 3 approve'));
    await tester.tap(find.text('Propose'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'propose leave=1 join=0 k=2']);
  });

  testWidgets('change page: words first, opens the words screen', (
    tester,
  ) async {
    final c = change(
      'c1',
      proposer: maya,
      action: rust.MemberChangeAction.compareWords,
      joiners: [joiner()],
    );
    final calls = await _open(tester, '/signers/change/c1', changes: [c]);
    final shown = shownText(tester);
    expect(shown, contains('Maya asks to change signers'));
    expect(shown, contains('A new signer replaces Ravi'));
    expect(shown, contains('Not compared'));
    await tester.tap(find.text('Compare safety words').last);
    await settleTaps(tester);
    expect(
      pairWords('regular fancy about business orange trap'),
      findsOneWidget,
    );
    await tester.tap(find.text('They match'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'words regular fancy about business orange trap']);
  });

  testWidgets('change page: an invite too many people use says the way out', (
    tester,
  ) async {
    Future<String> shown(String proposer, rust.RoomCrowd crowd) async {
      final c = change(
        'c1',
        proposer: proposer,
        stage: rust.MemberChangeStage.waitingForJoiners,
        action: rust.MemberChangeAction.waitForJoiners,
        crowd: crowd,
        joiners: [
          joiner(words: null, state: rust.JoinerState.joined, hasStarted: true),
        ],
      );
      await _open(tester, '/signers/change/c1', changes: [c]);
      final text = shownText(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      return text;
    }

    final usual = await shown(me, rust.RoomCrowd.usual);
    expect(usual, contains('It started on the safety words.'));
    expect(usual, isNot(contains('opened this invite')));
    expect(
      await shown(me, rust.RoomCrowd.full),
      contains('Take this change back and propose it again.'),
    );
    expect(
      await shown(maya, rust.RoomCrowd.unusual),
      contains('ask Maya to take this change back'),
    );
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('six words fit a small phone whole, in order, at $scale', (
      tester,
    ) async {
      const words = 'mushroom abstract language category disagree mountain';
      SharedPreferences.setMockInitialValues({});
      await pumpRoute(
        tester,
        location: '/words',
        routes: {'/words': (_) => ChangeWordsScreen(id: 'c1', joiner: nina)},
        size: const Size(360, 640),
        textScale: scale,
        overrides: [
          ...vaultOverrides(items: const [], calls: [], changes: false),
          ...homeOverrides(),
          ...changeOverrides(
            changes: [
              change('c1', joiners: [joiner(words: words)]),
            ],
          ),
        ],
      );
      await settleTaps(tester);
      expect(tester.takeException(), isNull);
      Rect? before;
      for (final word in words.split(' ')) {
        final box = tester.getRect(find.text(word));
        expect(box.left, greaterThanOrEqualTo(0));
        expect(box.right, lessThanOrEqualTo(360));
        if (before case final last?) {
          final isAfter =
              box.top >= last.bottom - 1 ||
              (box.top == last.top && box.left >= last.right);
          expect(isAfter, isTrue, reason: '$word comes after the last');
        }
        before = box;
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('words that differ remove the stranger after a confirm', (
    tester,
  ) async {
    final c = change(
      'c1',
      stage: rust.MemberChangeStage.waitingForJoiners,
      action: rust.MemberChangeAction.compareWords,
      joiners: [joiner()],
    );
    final calls = await _open(
      tester,
      '/signers/change/c1/words/$nina',
      changes: [c],
    );
    expect(shownText(tester), contains('beside ${shortKey(me)}'));
    await tester.tap(find.text('They differ'));
    await settleTaps(tester);
    expect(find.text('The words differ?'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.tap(find.text('They differ').last);
    await settleTaps(tester);
    expect(calls, ['dismiss']);
  });

  testWidgets('words that differ: another signer is told not to approve', (
    tester,
  ) async {
    final c = change(
      'c1',
      proposer: maya,
      action: rust.MemberChangeAction.compareWords,
      joiners: [joiner()],
    );
    final calls = await _open(
      tester,
      '/signers/change/c1/words/$nina',
      changes: [c],
    );
    await tester.tap(find.text('They differ'));
    await settleTaps(tester);
    expect(find.text('Don\'t approve'), findsOneWidget);
    expect(shownText(tester), contains('only they can take this change back'));
    await tester.tap(find.text('OK'));
    await settleTaps(tester);
    expect(calls, isEmpty);
  });

  testWidgets('a refused take-back says why', (tester) async {
    final c = change(
      'c1',
      stage: rust.MemberChangeStage.waitingForJoiners,
      action: rust.MemberChangeAction.waitForJoiners,
      joiners: [
        joiner(key: null, state: rust.JoinerState.invited, words: null),
      ],
      canTakeBack: true,
    );
    await _open(
      tester,
      '/signers/change/c1',
      changes: [c],
      failWith: offlineError,
    );
    await tester.tap(find.text('Take back'));
    await settleTaps(tester);
    await tester.tap(find.text('Take back').last);
    await settleTaps(tester);
    expect(find.text('Take back'), findsOneWidget);
    expect(
      shownText(tester),
      contains(zafeErrorMessage(offlineError, fallback: '')),
    );
  });

  testWidgets('approve: amounts shown, unlock first, once', (tester) async {
    final c = change(
      'c1',
      proposer: maya,
      action: rust.MemberChangeAction.approve,
      joiners: [joiner(words: null, confirmed: true)],
      ready: [me, maya, nina],
      moving: 42.3748,
      leftBehind: 100,
    );
    final calls = await _open(tester, '/signers/change/c1', changes: [c]);
    final shown = shownText(tester);
    expect(shown, contains('42.3748'));
    expect(shown, contains('approvals to move.'));
    await tester.tap(find.text('Approve').last);
    await settleTaps(tester);
    expect(calls, ['unlock', 'approve change']);
  });

  testWidgets('in the way: shown before any tap, each with its way out', (
    tester,
  ) async {
    final c = change(
      'c1',
      action: rust.MemberChangeAction.approve,
      leaving: [ravi, maya],
      joining: 1,
      lateCanFollow: false,
      blockers: [
        blocker(id: 'p9'),
        blocker(
          kind: rust.MemberChangeBlockerKind.tooManyCoins,
          state: rust.MemberChangeBlockerState.combineCoins,
          id: '',
          amount: 0,
        ),
      ],
    );
    final calls = await _open(tester, '/signers/change/c1', changes: [c]);
    final shown = shownText(tester);
    expect(shown, contains('Can\'t be approved yet'));
    expect(shown, contains('An approved 80'));
    expect(shown, contains('Too many coins to move at once'));
    expect(shown, contains('remove that signer alone first'));
    expect(find.text('Approve'), findsOneWidget);
    await tester.tap(find.text('Combine coins'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'combine']);
    expect(find.text('PAYMENT c1'), findsOneWidget);
  });

  testWidgets('back up: saves the new vault, exports, then signs ready', (
    tester,
  ) async {
    final c = change(
      'c1',
      proposer: maya,
      action: rust.MemberChangeAction.saveAndBackUp,
      joiners: [joiner(confirmed: true)],
    );
    final calls = await _open(
      tester,
      '/signers/change/c1',
      changes: [c],
      more: {
        '/export': (_) => Builder(
          builder: (context) => TextButton(
            onPressed: () => context.pop(),
            child: const Text('SAVE BACKUP'),
          ),
        ),
      },
    );
    await tester.tap(find.text('Back up now'));
    await settleTaps(tester);
    expect(calls, ['save next']);
    await tester.tap(find.text('SAVE BACKUP'));
    await settleTaps(tester);
    expect(calls, ['save next', 'ready']);
  });

  testWidgets('back up: leaving the export without a backup signs nothing', (
    tester,
  ) async {
    final c = change(
      'c1',
      proposer: maya,
      action: rust.MemberChangeAction.saveAndBackUp,
    );
    final calls = await _open(
      tester,
      '/signers/change/c1',
      changes: [c],
      isBackedUp: false,
      more: {
        '/export': (_) => Builder(
          builder: (context) => TextButton(
            onPressed: () => context.pop(),
            child: const Text('LEAVE'),
          ),
        ),
      },
    );
    await tester.tap(find.text('Back up now'));
    await settleTaps(tester);
    await tester.tap(find.text('LEAVE'));
    await settleTaps(tester);
    expect(calls, ['save next']);
    expect(find.text('Back up now'), findsOneWidget);
  });

  testWidgets('an ended change can be hidden', (tester) async {
    final c = change(
      'c1',
      stage: rust.MemberChangeStage.calledOff,
      action: rust.MemberChangeAction.waitForOthers,
    );
    final calls = await _open(tester, '/signers/change/c1', changes: [c]);
    expect(shownText(tester), contains('Cancelled: nothing moved'));
    await tester.tap(find.text('Hide'));
    await settleTaps(tester);
    expect(calls, ['put away']);
  });

  testWidgets('late money already asked for opens its payment', (tester) async {
    await _open(
      tester,
      '/home',
      late: [
        rust.LateCoinsInfo(
          address: 't3old',
          amountZat: zat(0.5),
          holders: 2,
          required_: 2,
          isStuck: false,
          canSign: true,
          movePayment: 'p7',
        ),
      ],
    );
    expect(shownText(tester), contains('Its move is waiting for approvals.'));
    expect(find.text('Move it here'), findsNothing);
    await tester.tap(find.text('Review'));
    await settleTaps(tester);
    expect(find.text('PAYMENT p7'), findsOneWidget);
  });

  testWidgets('late money this phone holds no key for has no button', (
    tester,
  ) async {
    await _open(
      tester,
      '/home',
      late: [
        rust.LateCoinsInfo(
          address: 't3old',
          amountZat: zat(0.5),
          holders: 2,
          required_: 2,
          isStuck: false,
          canSign: false,
        ),
      ],
    );
    expect(
      shownText(tester),
      contains('Signers who were in the vault before the change can move it'),
    );
    expect(find.text('Move it here'), findsNothing);
  });

  testWidgets('Home: a newcomer is told the change isn\'t done yet', (
    tester,
  ) async {
    await _open(tester, '/home', inEffect: false);
    expect(
      shownText(tester),
      contains('The change of signers isn\'t done yet'),
    );
  });

  rust.MemberChangeInfo cutting(num amount) => change(
    'c1',
    proposer: maya,
    action: rust.MemberChangeAction.approve,
    stuckAtOld: [stuckAfter(amount: amount)],
  );

  testWidgets('money cut off is shown first and approved with that amount', (
    tester,
  ) async {
    final calls = await _open(
      tester,
      '/signers/change/c1',
      changes: [cutting(2)],
    );
    final shown = shownText(tester);
    expect(
      shown,
      contains('2 $kZcashDefaultCurrencyTicker at an old address gets stuck'),
    );
    expect(shown, contains(compactAddress(oldAddress)));
    expect(find.text('Move it first'), findsNothing);
    await tester.tap(find.text('Approve').last);
    await settleTaps(tester);
    expect(calls, ['unlock', 'approve change seeing ${zat(2)}']);
  });

  testWidgets('more gets stuck meanwhile: the new amount, then a new tap', (
    tester,
  ) async {
    final calls = await _open(
      tester,
      '/signers/change/c1',
      changes: [cutting(2)],
      next: [cutting(3)],
      failWith: ZafeError(
        kind: ZafeErrorKind.stuckAmountChanged,
        message: '${zat(3)}',
        endpoint: ZafeEndpoint.none,
      ),
    );
    await tester.tap(find.text('Approve').last);
    await settleTaps(tester);
    expect(calls, ['unlock', 'approve change seeing ${zat(2)}']);
    final shown = shownText(tester);
    expect(
      shown,
      contains('3 $kZcashDefaultCurrencyTicker at an old address gets stuck'),
    );
    expect(
      shown,
      contains(
        'The amount changed: 3 $kZcashDefaultCurrencyTicker gets stuck.',
      ),
    );
    await tester.tap(find.text('Approve').last);
    await settleTaps(tester);
    expect(calls.last, 'approve change seeing ${zat(3)}');
    expect(shownText(tester), isNot(contains('The amount changed')));
  });

  testWidgets('money that can still move is offered before approving', (
    tester,
  ) async {
    final calls = await _open(
      tester,
      '/signers/change/c1',
      changes: [cutting(2)],
      late: [lateAt()],
    );
    await tester.tap(find.text('Move it first'));
    await settleTaps(tester);
    expect(calls.first, 'unlock');
    expect(calls.last, 'move late');
  });

  testWidgets('the plan says what a removal cuts off and lets it go ahead', (
    tester,
  ) async {
    final calls = await _open(
      tester,
      '/signers/change?leave=$ravi',
      previewOf: (_, _, _) => previewWith(stuckAtOld: [stuckAfter()]),
      late: [lateAt(move: 'p7')],
    );
    expect(
      shownText(tester),
      contains('2 $kZcashDefaultCurrencyTicker at an old address gets stuck'),
    );
    expect(find.text('Open its move'), findsOneWidget);
    await tester.tap(find.text('Propose'));
    await settleTaps(tester);
    expect(calls, contains('propose leave=1 join=0 k=2'));
  });

  testWidgets('Home: a seat that couldn\'t be checked isn\'t called undone', (
    tester,
  ) async {
    await _open(tester, '/home', seatFails: true);
    final shown = shownText(tester);
    expect(shown, contains(kSeatUnknown));
    expect(shown, isNot(contains('isn\'t done yet')));
    expect(find.text('Receive'), findsNothing);
  });

  testWidgets('stuck money is an alert on the request', (tester) async {
    final c = change(
      'c1',
      action: rust.MemberChangeAction.approve,
      stuck: 20,
      lateCanFollow: false,
    );
    await _open(tester, '/signers/change/c1', changes: [c]);
    expect(
      shownText(tester),
      contains('can\'t be moved by the signers who stay.'),
    );
  });

  testWidgets('after the move: no switch until the bridge allows it', (
    tester,
  ) async {
    final c = change(
      'c1',
      stage: rust.MemberChangeStage.done,
      action: rust.MemberChangeAction.follow,
      joining: 1,
    );
    await _open(tester, '/signers/change/c1', changes: [c]);
    expect(find.text(kSwitchLabel), findsNothing);
    expect(shownText(tester), contains('You can pay again'));
  });

  testWidgets('the switch ends on Home, which says what changed', (
    tester,
  ) async {
    final c = change(
      'c1',
      stage: rust.MemberChangeStage.done,
      action: rust.MemberChangeAction.follow,
      joining: 1,
      canFollow: true,
    );
    final past = MemoryPastChanges();
    final calls = await _open(
      tester,
      '/signers/change/c1',
      changes: [c],
      past: past,
    );
    await tester.tap(find.text(kSwitchLabel));
    await settleTaps(tester);
    expect(calls, ['unlock', 'follow']);
    final shown = shownText(tester);
    expect(shown, contains('Signers changed'));
    expect(shown, contains('A new signer replaces Ravi.'));
    expect(shown, contains('The vault has a new address.'));
    await tester.tap(find.text('Got it'));
    await settleTaps(tester);
    expect(find.text('Show the new address'), findsNothing);
    expect((await past.read(vaultId)).single.seen, isTrue);
  });

  testWidgets('Home between the move and the switch says where the money is', (
    tester,
  ) async {
    await _open(
      tester,
      '/home',
      changes: [
        change(
          'c1',
          stage: rust.MemberChangeStage.done,
          action: rust.MemberChangeAction.follow,
          joining: 1,
          followsAt: heightAt(goesOut),
        ),
      ],
    );
    final shown = shownText(tester);
    expect(shown, contains('At the new address'));
    expect(shown, isNot(contains('Vault balance')));
    expect(shown, contains(kMovedTitle));
    expect(shown, contains('You can pay again'));
  });

  testWidgets('Not now logs nothing and Home keeps the request in reach', (
    tester,
  ) async {
    final c = change(
      'c1',
      proposer: maya,
      action: rust.MemberChangeAction.saveAndBackUp,
    );
    final calls = await _open(tester, '/home', changes: [c]);
    expect(shownText(tester), contains('Needs you'));
    await tester.tap(find.text('Review'));
    await settleTaps(tester);
    await tester.tap(find.text('Not now'));
    await settleTaps(tester);
    expect(calls, isEmpty);
    final shown = shownText(tester);
    expect(shown, isNot(contains('Needs you')));
    expect(shown, contains('In progress'));
    await tester.tap(find.text('Save your new backup'));
    await settleTaps(tester);
    expect(find.text('Back up now'), findsOneWidget);
  });

  testWidgets('after leaving, Home hides the balance but none of my tasks', (
    tester,
  ) async {
    await _open(
      tester,
      '/home',
      changes: [
        change(
          'c1',
          leaving: [me],
          stage: rust.MemberChangeStage.done,
          action: rust.MemberChangeAction.left,
        ),
      ],
      items: [pay('a')],
    );
    final shown = shownText(tester);
    expect(shown, contains('You left Grants'));
    expect(shown, isNot(contains('Vault balance')));
    expect(shown, contains('Maya asks to send'));
    expect(find.text('New payment'), findsNothing);
  });

  testWidgets('Activity keeps one row for a switch this phone made', (
    tester,
  ) async {
    await _open(
      tester,
      '/home',
      past: MemoryPastChanges([
        PastChange(
          at: proposedAt,
          text: 'A new signer replaces Ravi',
          seen: true,
        ),
      ]),
    );
    final shown = shownText(tester);
    expect(shown, contains('Signers changed'));
    expect(shown, contains('A new signer replaces Ravi ·'));
    expect(find.text('Show the new address'), findsNothing);
  });

  testWidgets('Home: a step that needs me is a card; moving stops payments', (
    tester,
  ) async {
    await _open(
      tester,
      '/home',
      changes: [
        change('c1', proposer: maya, action: rust.MemberChangeAction.approve),
      ],
    );
    final shown = shownText(tester);
    expect(shown, contains('Needs you'));
    expect(shown, contains('Ravi leaves'));
    await tester.tap(find.text('Review'));
    await settleTaps(tester);
    expect(shownText(tester), contains('Signer change'));
  });

  testWidgets('Home: while the vault moves, no new payments', (tester) async {
    await _open(
      tester,
      '/home',
      changes: [
        change(
          'c2',
          stage: rust.MemberChangeStage.waiting,
          approvals: [me, maya],
          movesAt: heightAt(goesOut),
        ),
      ],
    );
    final shown = shownText(tester);
    expect(shown, contains('No new payments until the vault has moved'));
    expect(shown, contains('In progress'));
    await tester.tap(find.text('New payment'), warnIfMissed: false);
    await settleTaps(tester);
    expect(find.text('COMPOSE ROUTE'), findsNothing);
  });

  testWidgets('Home: late money, movable or stuck', (tester) async {
    final calls = await _open(
      tester,
      '/home',
      late: [
        rust.LateCoinsInfo(
          address: 't3old',
          amountZat: zat(0.5),
          holders: 2,
          required_: 2,
          isStuck: false,
          canSign: true,
        ),
        rust.LateCoinsInfo(
          address: 't3older',
          amountZat: zat(2),
          holders: 1,
          required_: 2,
          isStuck: true,
          canSign: true,
        ),
      ],
    );
    final shown = shownText(tester);
    expect(shown, contains('is at an old address'));
    expect(shown, contains('at an old address can\'t be moved'));
    expect(shown, contains('Only 1 stayed.'));
    await tester.tap(find.text('Move it here'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'move late']);
  });
}
