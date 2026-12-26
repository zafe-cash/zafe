import 'dart:async';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/features/home/reading_line.dart';
import 'package:zafe/src/features/signers/safety_words.dart';
import 'package:zafe/src/core/config/network_config.dart';
import 'package:zafe/src/core/errors/zafe_error_copy.dart';
import 'package:zafe/src/core/formatting/member_label.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/signers/change_model.dart';
import 'package:zafe/src/features/signers/change_screens.dart';
import 'package:zafe/src/features/signers/words_block.dart';
import 'package:zafe/src/providers/member_changes_provider.dart';
import 'package:zafe/src/providers/words_differ_provider.dart';
import 'package:zafe/src/features/signers/join_change_screen.dart'
    show kSeatUnknown;
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/members.dart' as rust;
import 'package:zafe/src/rust/api/vault_ops.dart' as ops;

import '../tool/screens/ui3_kit.dart' show loadFonts;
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
  Set<String> keptBackups = const {},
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
        keptBackups: keptBackups,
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
    expect(
      shown,
      contains(
        'Every payment will need both signers. If either loses their device and backup, the money is lost for good.',
      ),
    );
    expect(shown, isNot(contains('Nobody will be able to move 3')));
    expect(shown, contains('remove that signer alone first'));
    expect(
      shown,
      contains('The money moves about 2 days after 2 of 3 approve'),
    );
    expect(shown, contains('Approved payment: 80'));
    await tester.tap(find.text('Propose'), warnIfMissed: false);
    await settleTaps(tester);
    expect(calls, isEmpty);
    await tester.tap(find.textContaining('Approved payment'));
    await settleTaps(tester);
    expect(find.text('PAYMENT p9'), findsOneWidget);
  });

  testWidgets('plan: a clear preview says nothing extra and can be proposed', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final calls = await _open(tester, '/signers/change?leave=$ravi');
    final shown = shownText(tester);
    expect(shown, isNot(contains('Every payment will need')));
    expect(shown, contains('The money moves when 2 of 3 approve'));
    for (final label in ['Fewer approvals', 'More approvals']) {
      expect(find.semantics.byLabel(label), findsOne, reason: label);
    }
    handle.dispose();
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
    await tester.tap(find.text(kReadOutAndMatch));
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
    expect(shownText(tester), contains('under your code, ${shortKey(me)}'));
    await tester.tap(find.text(kDontMatch));
    await settleTaps(tester);
    expect(find.text('The words don\'t match?'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.tap(find.text(kDontMatch).last);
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
    await tester.tap(find.text(kDontMatch));
    await settleTaps(tester);
    expect(find.text('Don\'t approve'), findsOneWidget);
    expect(shownText(tester), contains('only they can take this change back'));
    await tester.tap(find.text('OK'));
    await settleTaps(tester);
    expect(calls, isEmpty);
  });

  testWidgets('words that differed stay an alert on the change', (
    tester,
  ) async {
    final c = change(
      'c1',
      proposer: maya,
      action: rust.MemberChangeAction.compareWords,
      joiners: [joiner()],
    );
    await _open(tester, '/signers/change/c1', changes: [c]);
    await ProviderScope.containerOf(
      tester.element(find.byType(ChangeScreen)),
    ).read(wordsDifferProvider.notifier).differ('c1', nina);
    await settleTaps(tester);
    expect(shownText(tester), contains('didn\'t match'));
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
    expect(shown, contains('can move it here later.'));
    await tester.tap(find.text('Approve the new signer').last);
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
    expect(shown, contains('Before it can be approved'));
    expect(shown, contains('Approved payment: 80'));
    expect(shown, contains('The money is in too many small amounts'));
    expect(shown, contains('remove that signer alone first'));
    expect(find.text('Approve the change'), findsNothing);
    expect(find.text('Approve the new signer'), findsNothing);
    await tester.tap(find.text('Combine the small amounts'));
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

  testWidgets('back up: a saved backup is remembered when the page reopens', (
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
      keptBackups: {'c1'},
    );
    expect(shownText(tester), contains('Backup saved'));
    expect(shownText(tester), contains('Finish tells the other signers.'));
    expect(find.text('Back up now'), findsNothing);
    await tester.tap(find.text('Finish'));
    await settleTaps(tester);
    expect(calls, ['ready']);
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
    expect(shownText(tester), contains('Ravi is still a signer'));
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
    expect(shownText(tester), contains('You\'re not a signer yet'));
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
    await tester.tap(find.text('Approve the change').last);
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
    await tester.tap(find.text('Approve the change').last);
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
    await tester.tap(find.text('Approve the change').last);
    await settleTaps(tester);
    expect(calls.last, 'approve change seeing ${zat(3)}');
    expect(shownText(tester), isNot(contains('The amount changed')));
  });

  testWidgets('a change refused while the history is read says how far', (
    tester,
  ) async {
    const said = 'Read up to block 3543000 of 3543405.';
    await _open(
      tester,
      '/signers/change/c1',
      changes: [
        change('c1', proposer: maya, action: rust.MemberChangeAction.approve),
      ],
      failWith: stillReading,
    );
    await tester.tap(find.text('Approve the change').last);
    await settleTaps(tester);
    expect(shownText(tester), contains('Zafe is still reading'));
    expect(shownText(tester), contains(said));
    await tester.pumpWidget(const SizedBox.shrink());
    await _open(
      tester,
      '/signers/change?leave=$ravi&join=1',
      previewOf: (_, _, _) => throw stillReading,
    );
    expect(shownText(tester), contains(said));
    expect(find.text(kPickZcashServer), findsOneWidget);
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
    await tester.tap(find.textContaining('leave 2'));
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
      contains('gets stuck: after this change nobody can move it in Zafe'),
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
    expect(shown, contains('A new signer replaced Ravi.'));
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

  testWidgets('going back logs nothing and Home keeps asking', (tester) async {
    final c = change(
      'c1',
      proposer: maya,
      action: rust.MemberChangeAction.saveAndBackUp,
    );
    final calls = await _open(tester, '/home', changes: [c]);
    expect(shownText(tester), contains('Needs you'));
    await tester.tap(find.text('Review'));
    await settleTaps(tester);
    expect(find.text('Not now'), findsNothing);
    await tester.binding.handlePopRoute();
    await settleTaps(tester);
    expect(calls, isEmpty);
    final shown = shownText(tester);
    expect(shown, contains('Needs you'));
    await tester.tap(find.text('Review'));
    await settleTaps(tester);
    expect(find.text('Back up now'), findsOneWidget);
  });

  testWidgets('after leaving, Home hides the balance and asks for nothing', (
    tester,
  ) async {
    await _open(
      tester,
      '/home',
      changes: [
        change(
          'c1',
          proposer: maya,
          leaving: [me],
          stage: rust.MemberChangeStage.done,
          action: rust.MemberChangeAction.left,
        ),
      ],
      items: [pay('a')],
    );
    final shown = shownText(tester);
    expect(shown, contains('You\'re no longer a signer of Grants'));
    expect(shown, isNot(contains('Vault balance')));
    expect(shown, contains('Maya asked on Tue, Dec 22, and 2 of 3 approved.'));
    expect(shown, isNot(contains('Maya asks to send')));
    expect(find.text('New payment'), findsNothing);
  });

  testWidgets('a cancel someone asked for shows first on the change', (
    tester,
  ) async {
    await _open(
      tester,
      '/signers/change/c1',
      changes: [
        change(
          'c1',
          stage: rust.MemberChangeStage.waiting,
          approvals: [me, maya],
          movesAt: tipHeight + 2000,
        ),
      ],
      items: [
        pay('stop', author: maya, approvals: [maya], payments: const []),
      ],
    );
    final shown = shownText(tester);
    expect(shown, contains(kSomeoneCancels));
    expect(shown, contains('1 of 2 approved.'));
    expect(shown, contains('Ask to cancel the change'));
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
    expect(shown, contains('at an old address in Zafe'));
    expect(shown, contains('only 1 stayed.'));
    await tester.tap(find.text('Move it here'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'move late']);
  });

  Future<(GatedChanges, Completer<void>)> openWords(
    WidgetTester tester, {
    bool confirmed = false,
  }) async {
    final waiting = change(
      'c1',
      proposer: maya,
      action: rust.MemberChangeAction.compareWords,
      joiners: [joiner(confirmed: confirmed)],
    );
    final changes = GatedChanges([waiting]);
    final gate = Completer<void>();
    await pumpRoute(
      tester,
      location: '/signers/change/c1',
      size: const Size(600, 2800),
      routes: _routes(),
      overrides: [
        ...vaultOverrides(items: const [], calls: [], changes: false),
        ...homeOverrides(),
        ...seatOverrides(),
        memberChangesProvider.overrideWith(() => changes),
        memberChangeActionsProvider.overrideWithValue(GatedWords(gate)),
      ],
    );
    await settleTaps(tester);
    unawaited(
      GoRouter.of(
        tester.element(find.byType(ChangeScreen)),
      ).push('/signers/change/c1/words/$nina'),
    );
    await settleTaps(tester);
    return (changes, gate);
  }

  testWidgets('words stay and the confirm ends when a refresh loses them', (
    tester,
  ) async {
    final (changes, gate) = await openWords(tester);
    await tester.tap(find.text(kReadOutAndMatch));
    await settleTaps(tester);
    changes.show([
      change(
        'c1',
        proposer: maya,
        action: rust.MemberChangeAction.waitForJoiners,
        joiners: [
          joiner(key: null, state: rust.JoinerState.values.first, words: null),
        ],
      ),
    ]);
    await settleTaps(tester);
    expect(find.byType(WordsBlock), findsOneWidget);
    expect(find.text('regular'), findsOneWidget);
    expect(shownText(tester), isNot(contains('Waiting for their device')));
    changes.show([
      change(
        'c1',
        proposer: maya,
        action: rust.MemberChangeAction.saveAndBackUp,
        joiners: [joiner(confirmed: true)],
      ),
    ]);
    gate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Confirmed'), findsOneWidget);
    await settleTaps(tester);
    expect(find.text('Who was that?'), findsOneWidget);
  });

  testWidgets('confirmed words are never asked again when a refresh wavers', (
    tester,
  ) async {
    final (changes, gate) = await openWords(tester);
    await tester.tap(find.text(kReadOutAndMatch));
    await settleTaps(tester);
    gate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    for (final words in [null, 'regular fancy about business']) {
      changes.show([
        change(
          'c1',
          proposer: maya,
          action: rust.MemberChangeAction.waitForJoiners,
          joiners: [joiner(words: words)],
        ),
      ]);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Confirmed'), findsOneWidget);
      expect(find.text(kReadOutAndMatch), findsNothing);
      expect(find.byType(WordsBlock), findsOneWidget);
      expect(find.text('regular'), findsOneWidget);
    }
    await settleTaps(tester);
    expect(find.text('Who was that?'), findsOneWidget);
  });

  testWidgets('words confirmed before aren\'t asked again', (tester) async {
    await openWords(tester, confirmed: true);
    expect(shownText(tester), contains('You confirmed these words'));
    expect(find.text(kReadOutAndMatch), findsNothing);
    expect(find.text(kDontMatch), findsNothing);
    await tester.tap(find.text('Done'));
    await settleTaps(tester);
    expect(find.byType(ChangeWordsScreen), findsNothing);
    expect(find.byType(ChangeScreen), findsOneWidget);
  });

  testWidgets('a saved backup shows as done while the signers are told', (
    tester,
  ) async {
    final gate = Completer<void>();
    await pumpRoute(
      tester,
      location: '/signers/change/c1',
      size: const Size(600, 2800),
      routes: {
        ..._routes(),
        '/export': (_) => Builder(
          builder: (context) => TextButton(
            onPressed: () => context.pop(),
            child: const Text('SAVE BACKUP'),
          ),
        ),
      },
      overrides: [
        ...vaultOverrides(items: const [], calls: [], changes: false),
        ...homeOverrides(),
        ...seatOverrides(),
        memberChangesProvider.overrideWith(
          () => GatedChanges([
            change(
              'c1',
              proposer: maya,
              action: rust.MemberChangeAction.saveAndBackUp,
            ),
          ]),
        ),
        memberChangeActionsProvider.overrideWithValue(GatedWords(gate)),
      ],
    );
    await settleTaps(tester);
    await tester.tap(find.text('Back up now'));
    await settleTaps(tester);
    await tester.tap(find.text('SAVE BACKUP'));
    await settleTaps(tester);
    expect(shownText(tester), contains('Backup saved'));
    expect(find.text('Back up now'), findsNothing);
    gate.complete();
    await settleTaps(tester);
  });

  testWidgets('a short key in a title stays in one piece', (tester) async {
    await tester.runAsync(loadFonts);
    const stranger =
        'f016908b1c2d3e4f5a6b7c8d9e0f1a2b3c4d5e6f7a8b9c0d1e2f3a4b5c6d301d';
    for (var width = 320.0; width <= 560; width += 20) {
      await pumpRoute(
        tester,
        location: '/signers/change/c1',
        size: Size(width, 900),
        routes: _routes(),
        overrides: [
          ...vaultOverrides(items: const [], calls: [], changes: false),
          ...homeOverrides(),
          ...seatOverrides(),
          ...changeOverrides(
            changes: [
              change(
                'c1',
                leaving: [stranger],
                joiners: [joiner(confirmed: true)],
              ),
            ],
          ),
        ],
      );
      await settleTaps(tester);
      final title = find.textContaining('replaces f01690');
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: title, matching: find.byType(RichText)),
      );
      final text = paragraph.text.toPlainText();
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(
          baseOffset: text.indexOf('f01690'),
          extentOffset: text.indexOf('301d') + 4,
        ),
      );
      expect({for (final b in boxes) b.top}, hasLength(1), reason: '$width');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('Home: old money and its move are one task', (tester) async {
    for (final known in [true, false]) {
      await _open(
        tester,
        '/home',
        items: [
          pay('p7', payments: const [], amount: 0, holds: 0.5, waits: false),
        ],
        late: [
          rust.LateCoinsInfo(
            address: 't3old',
            amountZat: zat(0.5),
            holders: 2,
            required_: 2,
            isStuck: false,
            canSign: true,
            movePayment: known ? 'p7' : null,
          ),
        ],
      );
      final shown = shownText(tester);
      expect(shown, contains('Maya asks to move funds'));
      expect(shown, isNot(contains('is at an old address')));
      await tester.pumpWidget(const SizedBox());
    }
  });
}

class GatedChanges extends MemberChangesNotifier {
  GatedChanges(this.first);
  final List<rust.MemberChangeInfo> first;

  @override
  MemberChangesState build() =>
      MemberChangesState(changes: first, loaded: true);

  void show(List<rust.MemberChangeInfo> now) =>
      state = MemberChangesState(changes: now, loaded: true);

  @override
  Future<void> refresh() async {}

  @override
  void refreshSoon() {}
}

class GatedWords extends RecordingChangeActions {
  GatedWords(this.gate) : super([]);
  final Completer<void> gate;

  @override
  Future<void> confirmWords(String id, String joiner, String words) =>
      gate.future;

  @override
  Future<void> ready(String id) => gate.future;
}
