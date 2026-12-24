import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/errors/zafe_error_copy.dart';
import 'package:zafe/src/core/formatting/member_label.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/signers/change_screens.dart';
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
}) async {
  SharedPreferences.setMockInitialValues({});
  final calls = <String>[];
  await pumpRoute(
    tester,
    location: location,
    routes: _routes(),
    size: const Size(600, 2800),
    overrides: [
      ...vaultOverrides(items: items, calls: calls, changes: false),
      ...homeOverrides(),
      ...changeOverrides(
        changes: changes,
        late: late,
        calls: calls,
        failWith: failWith,
        followed: followed,
      ),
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

  testWidgets('remove: warns when every signer would have to approve', (
    tester,
  ) async {
    await _open(tester, '/signers/change?leave=$ravi');
    final shown = shownText(tester);
    expect(shown, contains('Remove Ravi'));
    expect(shown, contains('2 of 2 to send'));
    expect(shown, contains('Now 2 of 3'));
    expect(shown, contains('Every signer must approve every payment.'));
    expect(find.text('Propose'), findsOneWidget);
  });

  testWidgets('a payment in the way is named and linked, nothing proposed', (
    tester,
  ) async {
    final calls = await _open(
      tester,
      '/signers/change?leave=$ravi',
      items: [
        pay('p9', approvals: [maya, me], stage: ops.ProposalStage.waiting),
      ],
      failWith: const ZafeError(
        kind: ZafeErrorKind.paymentsInTheWay,
        message: 'p9',
        endpoint: ZafeEndpoint.none,
      ),
    );
    await tester.tap(find.text('Propose'));
    await settleTaps(tester);
    expect(shownText(tester), contains('payment is in the way'));
    expect(find.textContaining('INVITE'), findsNothing);
    expect(calls.where((c) => c.startsWith('propose')).length, 1);
    await tester.tap(find.textContaining('payment is in the way'));
    await settleTaps(tester);
    expect(find.text('PAYMENT p9'), findsOneWidget);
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
    expect(shownText(tester), contains('regular fancy about business'));
    await tester.tap(find.text('They match'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'words regular fancy about business']);
  });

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

  testWidgets('approve refused by a payment in the way says which', (
    tester,
  ) async {
    final c = change('c1', action: rust.MemberChangeAction.approve);
    await _open(
      tester,
      '/signers/change/c1',
      changes: [c],
      failWith: const ZafeError(
        kind: ZafeErrorKind.paymentsInTheWay,
        message: 'p9',
        endpoint: ZafeEndpoint.none,
      ),
    );
    await tester.tap(find.text('Approve').last);
    await settleTaps(tester);
    expect(shownText(tester), contains('payment is in the way'));
  });

  testWidgets('late money this phone can\'t sign for says who can', (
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
          canSign: true,
        ),
      ],
      failWith: const ZafeError(
        kind: ZafeErrorKind.tooFewOldKeys,
        message: '',
        endpoint: ZafeEndpoint.none,
      ),
    );
    await tester.tap(find.text('Move it here'));
    await settleTaps(tester);
    expect(
      shownText(tester),
      contains('Only signers who were in the vault before the change'),
    );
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

  testWidgets('after the move a tap switches; too early says so', (
    tester,
  ) async {
    final c = change(
      'c1',
      stage: rust.MemberChangeStage.done,
      action: rust.MemberChangeAction.follow,
    );
    final calls = await _open(
      tester,
      '/signers/change/c1',
      changes: [c],
      followed: false,
    );
    await tester.tap(find.text('Switch to the new vault'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'follow']);
    expect(shownText(tester), contains('Not yet. Try again in a few minutes.'));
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
    expect(shown, contains('arrived at the old address'));
    expect(shown, contains('at an old address can\'t be moved'));
    expect(shown, contains('Only 1 stayed.'));
    await tester.tap(find.text('Move it here'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'move late']);
  });
}
