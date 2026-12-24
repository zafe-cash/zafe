import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/formatting/member_label.dart';
import 'package:zafe/src/features/signers/change_model.dart';
import 'package:zafe/src/features/signers/change_screens.dart';
import 'package:zafe/src/features/signers/join_change_screen.dart';
import 'package:zafe/src/rust/api/members.dart' as rust;

import 'support/fakes.dart';
import 'support/payments.dart';

Map<String, Widget Function(GoRouterState)> _routes() => {
  '/setup': (_) => const JoinChangeScreen(),
  '/signers/change/:id': (s) => ChangeScreen(id: s.pathParameters['id']!),
};

Future<List<String>> _join(
  WidgetTester tester, {
  List<rust.JoinPeer> peers = joinPeers,
  Object? failWith,
  String confirmed = '',
}) async {
  SharedPreferences.setMockInitialValues({});
  final calls = <String>[];
  await pumpRoute(
    tester,
    location: '/setup',
    routes: _routes(),
    size: const Size(600, 2800),
    overrides: [
      ...vaultOverrides(
        items: const [],
        calls: [],
        changes: false,
        vault: JoiningVaultState(),
      ),
      ...homeOverrides(),
      ...joinOverrides(
        calls: calls,
        peers: peers,
        failWith: failWith,
        confirmed: confirmed,
      ),
    ],
  );
  await settleTaps(tester);
  return calls;
}

Future<void> _close(WidgetTester tester) =>
    tester.pumpWidget(const SizedBox.shrink());

Future<void> _change(WidgetTester tester, rust.MemberChangeInfo c) async {
  SharedPreferences.setMockInitialValues({});
  await pumpRoute(
    tester,
    location: '/signers/change/${c.id}',
    routes: _routes(),
    size: const Size(600, 2800),
    overrides: [
      ...vaultOverrides(items: const [], calls: [], changes: false),
      ...homeOverrides(),
      ...changeOverrides(changes: [c]),
    ],
  );
  await settleTaps(tester);
}

void main() {
  setUpAll(mockBridge);

  testWidgets('newcomer: waits until the signers\' phones answer', (
    tester,
  ) async {
    await _join(tester, peers: const []);
    final shown = shownText(tester);
    expect(shown, contains('Waiting for the signers\' phones'));
    expect(find.text('They match'), findsNothing);
    expect(find.text('Leave'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('newcomer: sees the inviter\'s words and confirms them once', (
    tester,
  ) async {
    final calls = await _join(tester);
    final shown = shownText(tester);
    expect(shown, contains('regular fancy about business'));
    expect(shown, contains('ocean timber lamp verify'));
    expect(shown, contains(shortKey(ravi)));
    await tester.tap(find.text('They match'));
    await settleTaps(tester);
    expect(calls, ['confirm regular fancy about business']);
    expect(shownText(tester), contains('Waiting for the vault'));
    expect(find.text('They match'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    await settleTaps(tester);
    expect(shownText(tester), contains('Waiting for the vault'));
    expect(calls, ['confirm regular fancy about business']);
    await _close(tester);
  });

  testWidgets('newcomer: a refused confirm says why and can be tried again', (
    tester,
  ) async {
    final calls = await _join(tester, failWith: offlineError);
    await tester.tap(find.text('They match'));
    await settleTaps(tester);
    expect(calls, hasLength(1));
    expect(shownText(tester), isNot(contains('Waiting for the vault')));
    expect(find.text('Leave'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('newcomer: with the vault it still shows every pair of words', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await pumpRoute(
      tester,
      location: '/join-words',
      routes: {'/join-words': (_) => const JoinChangeScreen(after: true)},
      size: const Size(600, 2800),
      overrides: [
        ...vaultOverrides(
          items: const [],
          calls: [],
          changes: false,
          vault: JoiningVaultState(),
        ),
        ...homeOverrides(),
        ...joinOverrides(),
      ],
    );
    await settleTaps(tester);
    final shown = shownText(tester);
    expect(shown, contains('Waiting for the signers to approve'));
    expect(shown, contains('regular fancy about business'));
    expect(shown, contains('ocean timber lamp verify'));
    expect(find.text('They match'), findsNothing);
    await _close(tester);
  });

  testWidgets('leaver: asked to approve like the others, told they leave', (
    tester,
  ) async {
    await _change(
      tester,
      change(
        'c1',
        proposer: maya,
        leaving: const [me],
        action: rust.MemberChangeAction.approve,
      ),
    );
    final shown = shownText(tester);
    expect(shown, contains('You leave'));
    expect(shown, contains('You would no longer be a signer.'));
    expect(find.text('Approve'), findsWidgets);
    expect(find.text('Save your new backup'), findsNothing);
  });

  testWidgets('leaver: after the move keeps the backup, can remove the vault', (
    tester,
  ) async {
    await _change(
      tester,
      change(
        'c1',
        proposer: maya,
        leaving: const [me],
        stage: rust.MemberChangeStage.done,
        action: rust.MemberChangeAction.left,
      ),
    );
    final shown = shownText(tester);
    expect(shown, contains('You left Grants'));
    expect(shown, contains('Keep your backup'));
    expect(find.text('Remove from this phone'), findsOneWidget);
    expect(find.text('Switch to the new vault'), findsNothing);
  });

  test('headline keeps sentence case after a comma', () {
    final input = ChangeInput(
      change: change('c1', leaving: const [ravi, maya], joiners: [joiner()]),
      me: me,
      names: names,
      clock: null,
      waitDays: null,
      vaultName: 'Grants',
    );
    expect(changeHeadline(input), 'Ravi and Maya leave, a new signer joins');
  });

  test('a lapsed change says nothing moved and can be approved again', () {
    final model = changePage(
      ChangeInput(
        change: change(
          'c1',
          stage: rust.MemberChangeStage.lapsed,
          action: rust.MemberChangeAction.approve,
        ),
        me: me,
        names: names,
        clock: null,
      ),
    );
    expect(model.stripTitle, 'Not finished: nothing moved');
    expect(model.stripBody, endsWith('Approve again to go ahead.'));
    expect(model.primary!.act, ChangeAct.approve);
  });

  test('once approved the steps are gone and only the cancel is left', () {
    final model = changePage(
      ChangeInput(
        change: change(
          'c1',
          stage: rust.MemberChangeStage.waiting,
          approvals: const [me, maya],
          movesAt: 1000,
        ),
        me: me,
        names: names,
        clock: null,
        waitDays: 2,
        vaultName: 'Grants',
      ),
    );
    expect(model.steps, isEmpty);
    expect(model.primary, isNull);
    expect(model.secondary!.act, ChangeAct.callOff);
  });
}
