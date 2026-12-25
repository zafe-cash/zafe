import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/features/signers/safety_words.dart';
import 'package:zafe/src/core/formatting/member_label.dart';
import 'package:zafe/src/features/signers/change_screens.dart';
import 'package:zafe/src/features/signers/join_change_screen.dart';
import 'package:zafe/src/features/signers/words_block.dart';
import 'package:zafe/src/rust/api/error.dart';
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
  String restored = '',
  rust.RoomCrowd crowd = rust.RoomCrowd.usual,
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
        restored: restored,
        crowd: crowd,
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

  testWidgets('newcomer: waits until the signers answer', (tester) async {
    await _join(tester, peers: const []);
    final shown = shownText(tester);
    expect(shown, contains('Waiting for the signers'));
    expect(find.text(kReadOutAndMatch), findsNothing);
    expect(find.text('Leave'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('newcomer: sees the inviter\'s words and confirms them once', (
    tester,
  ) async {
    final calls = await _join(tester);
    final shown = shownText(tester);
    expect(
      pairWords('regular fancy about business orange trap'),
      findsOneWidget,
    );
    expect(shown, contains('ocean timber lamp verify window copper'));
    expect(shown, contains(shortKey(ravi)));
    expect(
      shown,
      contains(
        'Call the person who sent you the invite. They read their code, ${shortKey(maya)}, then you read these words.',
      ),
    );
    expect(shown, contains('ask for the code on their screen'));
    await tester.tap(find.text(kReadOutAndMatch));
    await settleTaps(tester);
    expect(calls, ['confirm regular fancy about business orange trap']);
    expect(shownText(tester), contains('Waiting for the vault'));
    expect(find.text(kReadOutAndMatch), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    await settleTaps(tester);
    expect(shownText(tester), contains('Waiting for the vault'));
    expect(calls, ['confirm regular fancy about business orange trap']);
    await _close(tester);
  });

  testWidgets('newcomer: a pair that started isn\'t called closed', (
    tester,
  ) async {
    await _join(
      tester,
      peers: const [
        rust.JoinPeer(member: maya, isProposer: true, hasStarted: true),
        rust.JoinPeer(member: ravi, isProposer: false, hasStarted: true),
        rust.JoinPeer(member: nina, isProposer: false),
      ],
    );
    final shown = shownText(tester);
    expect(shown, contains(wordsShow(hasStarted: true)));
    expect(shown, isNot(contains(kWordsShowOnce)));
    expect(shown, contains(noWordsYet(hasStarted: true)));
    expect(shown, contains(kTheirsClosed));
    expect(shown, isNot(contains('opened this invite')));
    await _close(tester);
  });

  testWidgets('newcomer: an invite many people use says so', (tester) async {
    await _join(tester, crowd: rust.RoomCrowd.unusual);
    expect(shownText(tester), contains('Many people opened this invite'));
    expect(find.text(kReadOutAndMatch), findsOneWidget);
    await _close(tester);
    await _join(tester, crowd: rust.RoomCrowd.full);
    expect(shownText(tester), contains('Too many people opened this invite'));
    await _close(tester);
  });

  testWidgets('newcomer: a refused confirm says why and can be tried again', (
    tester,
  ) async {
    final calls = await _join(tester, failWith: offlineError);
    await tester.tap(find.text(kReadOutAndMatch));
    await settleTaps(tester);
    expect(calls, hasLength(1));
    expect(shownText(tester), isNot(contains('Waiting for the vault')));
    expect(find.text(kDontMatch), findsOneWidget);
    await _close(tester);
  });

  testWidgets('newcomer: words confirmed before a restart stay confirmed', (
    tester,
  ) async {
    const words = 'regular fancy about business orange trap';
    await _join(tester, restored: words, confirmed: words);
    expect(shownText(tester), contains('Waiting for the vault'));
    expect(find.text(kReadOutAndMatch), findsNothing);
    await _close(tester);
  });

  testWidgets('newcomer: words that changed since are compared again', (
    tester,
  ) async {
    final calls = await _join(
      tester,
      restored: 'four other words here',
      failWith: const ZafeError(
        kind: ZafeErrorKind.verification,
        message: 'words differ',
        endpoint: ZafeEndpoint.none,
      ),
    );
    expect(calls, ['confirm four other words here', 'forget words']);
    await tester.pump(const Duration(seconds: 4));
    await settleTaps(tester);
    expect(find.text(kReadOutAndMatch), findsOneWidget);
    expect(
      pairWords('regular fancy about business orange trap'),
      findsOneWidget,
    );
    await _close(tester);
  });

  testWidgets(
    'newcomer: one key saying the change is over is shown as its claim',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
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
          ...joinOverrides(over: const [maya]),
        ],
      );
      await settleTaps(tester);
      expect(shownText(tester), contains('A signer says the change is over.'));
      expect(find.text(kReadOutAndMatch), findsOneWidget);
      expect(find.text('Leave'), findsOneWidget);
      await _close(tester);
    },
  );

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
    expect(shown, contains('regular fancy about business orange trap'));
    expect(shown, contains('ocean timber lamp verify window copper'));
    expect(find.text(kReadOutAndMatch), findsNothing);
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
    expect(shown, contains('You stop being a signer'));
    expect(shown, contains('You would no longer be a signer.'));
    expect(find.text('Approve'), findsWidgets);
    expect(find.text('Save your new backup'), findsNothing);
  });

  testWidgets('leaver: after the move learns who asked, can remove the vault', (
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
    expect(shown, contains('You\'re no longer a signer of Grants'));
    expect(shown, contains('Maya asked on Tue, Dec 22, and 2 of 3 approved.'));
    expect(find.text('Remove from this phone'), findsOneWidget);
    expect(find.text('Switch to the new address'), findsNothing);
  });
}
