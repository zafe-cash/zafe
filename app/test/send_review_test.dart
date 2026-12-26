import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/formatting/chain_day.dart';
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/vault_address_provider.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;
import 'package:zafe/src/services/relaunch_guard.dart';

import 'support/fakes.dart';
import 'support/payments.dart';

Map<String, Widget Function(GoRouterState)> _routes(num amount) => {
  '/send': (_) => SendScreen(
    prefill: SendPrefill(
      payments: [
        rust.PaymentInput(address: payee, amountZat: zat(amount), memo: 'Q1'),
      ],
    ),
  ),
  '/proposal/:id': (s) => Text(
    'PAYMENT ${s.pathParameters['id']}'
    '${s.uri.hasQuery ? '?${s.uri.query}' : ''}',
  ),
  '/home': (_) => const Text('HOME ROUTE'),
};

Future<List<String>> _review(
  WidgetTester tester, {
  required rust.PaymentQuote quote,
  List<rust.ProposalInfo> items = const [],
  num amount = 80,
  FakeVault Function()? notifier,
  Completer<void>? holdUnlock,
}) async {
  final calls = <String>[];
  await pumpRoute(
    tester,
    location: '/send',
    routes: _routes(amount),
    size: const Size(600, 2400),
    overrides: [
      ...vaultOverrides(
        items: items,
        calls: calls,
        quote: quote,
        notifier: notifier,
        holdUnlock: holdUnlock,
        policy: rust.PolicyInfo(
          height: tipHeight,
          now: policy50,
          countedZat: zat(18.5),
          changes: const [],
        ),
      ),
      vaultAddressProvider.overrideWithBuild(
        (_, _) => const AsyncData('t3own'),
      ),
    ],
  );
  await settleTaps(tester);
  return calls;
}

void main() {
  setUpAll(mockBridge);

  testWidgets('within the limit: no wait, propose after unlock', (
    tester,
  ) async {
    final calls = await _review(tester, quote: quoteOf(), amount: 12.5);
    final shown = shownText(tester);
    expect(shown, isNot(contains('Waits until')));
    expect(shown, isNot(contains('Approve by')));
    expect(shown, contains('Approvals'));
    await tester.tap(find.text('Propose and approve'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'propose 1']);
    expect(find.text('PAYMENT new'), findsOneWidget);
  });

  testWidgets('a payment page counts as writing only once it holds something', (
    tester,
  ) async {
    await pumpRoute(
      tester,
      location: '/send',
      routes: {'/send': (_) => const SendScreen()},
      overrides: [
        ...vaultOverrides(items: const [], calls: []),
        vaultAddressProvider.overrideWithBuild(
          (_, _) => const AsyncData('t3own'),
        ),
      ],
    );
    await settleTaps(tester);
    final guard = ProviderScope.containerOf(
      tester.element(find.byType(SendScreen)),
    ).read(relaunchGuardProvider);
    expect(guard.isWriting, isFalse);
    await tester.enterText(find.byType(EditableText).first, 't3');
    await tester.pump();
    expect(guard.isWriting, isTrue);
    await tester.enterText(find.byType(EditableText).first, '');
    await tester.pump();
    expect(guard.isWriting, isFalse);
  });

  testWidgets('with several vaults the review says which one pays', (
    tester,
  ) async {
    await _review(
      tester,
      quote: quoteOf(),
      amount: 12.5,
      notifier: SwitchingVault.new,
    );
    expect(find.text('From'), findsOneWidget);
  });

  testWidgets('a vault switched during the unlock sends nothing', (
    tester,
  ) async {
    final hold = Completer<void>();
    final vault = SwitchingVault();
    final calls = await _review(
      tester,
      quote: quoteOf(),
      amount: 12.5,
      notifier: () => vault,
      holdUnlock: hold,
    );
    await tester.tap(find.text('Propose and approve'));
    await tester.pump();
    vault.show(TwoVaultsState(open: 'other'));
    hold.complete();
    await settleTaps(tester);
    expect(calls, ['unlock']);
  });

  testWidgets('over the limit: the day it waits until and approve by', (
    tester,
  ) async {
    await _review(
      tester,
      quote: quoteOf(
        sendsAt: heightAt(goesOut),
        approveBy: heightAt(approveBy),
      ),
    );
    final shown = shownText(tester);
    expect(
      shown,
      contains('Waits until ${dayOf(goesOut)}'.replaceAll('\u00a0', ' ')),
    );
    expect(shown, contains('Any signer can cancel.'));
    expect(shown, contains('Approve by'));
  });

  testWidgets('a pair says only one can go out, naming the other', (
    tester,
  ) async {
    await _review(
      tester,
      amount: 30,
      quote: quoteOf(competesWith: ['rv']),
      items: [pay('rv', amount: 15, author: ravi, waits: false)],
    );
    final shown = shownText(tester);
    expect(shown, contains('Only one can go out: this or Ravi\'s 15'));
    expect(
      shown,
      contains(
        'Whichever goes out first wins, and the other must be proposed again.',
      ),
    );
  });

  testWidgets('refused while the last payment is cancelling', (tester) async {
    final calls = await _review(
      tester,
      quote: quoteOf(cancelFirst: 'c1'),
      items: [
        pay(
          'c1',
          approvals: [maya, me],
          stage: rust.ProposalStage.cancelling,
          cancelSigners: [me, maya],
        ),
      ],
    );
    final shown = shownText(tester);
    expect(shown, contains('Waiting for a cancel to confirm'));
    expect(shown, contains('pays the same address'));
    expect(shown, contains('You can propose this right after.'));
    await tester.tap(find.text('Propose and approve'), warnIfMissed: false);
    await settleTaps(tester);
    expect(calls, isEmpty);
    await tester.tap(find.text('Waiting for a cancel to confirm'));
    await settleTaps(tester);
    expect(find.text('PAYMENT c1'), findsOneWidget);
  });

  testWidgets('it can be proposed by itself once the cancel confirms', (
    tester,
  ) async {
    final calls = await _review(
      tester,
      quote: quoteOf(cancelFirst: 'c1'),
      items: const [],
    );
    await tester.tap(find.text('Propose and approve'), warnIfMissed: false);
    await settleTaps(tester);
    expect(calls, isEmpty);
    final container = ProviderScope.containerOf(
      tester.element(find.text('Propose and approve')),
    );
    (container.read(proposalsProvider.notifier) as RecordingProposals)
            .nextQuote =
        quoteOf();
    await tester.pump(const Duration(seconds: 11));
    await settleTaps(tester);
    expect(find.text('Waiting for a cancel to confirm'), findsNothing);
    await tester.tap(find.text('Propose and approve'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'propose 1']);
  });

  testWidgets('a second tap while proposing proposes nothing more', (
    tester,
  ) async {
    final hold = Completer<void>();
    final calls = <String>[];
    await pumpRoute(
      tester,
      location: '/send',
      routes: _routes(12.5),
      size: const Size(600, 2400),
      overrides: [
        ...vaultOverrides(
          items: const [],
          calls: calls,
          quote: quoteOf(),
          holdPropose: hold,
        ),
        vaultAddressProvider.overrideWithBuild(
          (_, _) => const AsyncData('t3own'),
        ),
      ],
    );
    await settleTaps(tester);
    await tester.tap(find.text('Propose and approve'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.textContaining('Building'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 50));
    expect(calls, ['unlock', 'propose 1']);
    hold.complete();
    await settleTaps(tester);
    expect(calls, ['unlock', 'propose 1']);
    expect(find.text('PAYMENT new'), findsOneWidget);
  });

  final twin = pay(
    'twin',
    author: me,
    approvals: [me],
    amount: 12.5,
    memo: 'Q1',
    asked: now.subtract(const Duration(hours: 5)),
  );

  testWidgets('the same payment made lately is named, and never in the way', (
    tester,
  ) async {
    final calls = await _review(
      tester,
      quote: quoteOf(),
      amount: 12.5,
      items: [twin],
    );
    final line = find.textContaining('You proposed this same payment');
    expect(line, findsOneWidget);
    await tester.tap(find.text('Propose and approve'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'propose 1']);
  });

  testWidgets('its line opens it', (tester) async {
    await _review(tester, quote: quoteOf(), amount: 12.5, items: [twin]);
    await tester.tap(find.textContaining('You proposed this same payment'));
    await settleTaps(tester);
    expect(find.text('PAYMENT twin'), findsOneWidget);
  });

  test('only my own, equal, recent and not over counts as the same', () {
    final asked = [
      rust.PaymentInput(address: payee, amountZat: zat(12.5), memo: 'Q1'),
    ];
    rust.ProposalInfo? seen(rust.ProposalInfo p) =>
        recentTwin([p], asked, now: now);
    expect(seen(twin)?.id, 'twin');
    rust.ProposalInfo like({
      String author = me,
      num amount = 12.5,
      String memo = 'Q1',
      Duration ago = const Duration(hours: 5),
      rust.ProposalStage stage = rust.ProposalStage.open,
    }) => pay(
      'p',
      author: author,
      approvals: [author],
      amount: amount,
      memo: memo,
      asked: now.subtract(ago),
      stage: stage,
    );
    expect(seen(like(stage: rust.ProposalStage.sent)), isNotNull);
    expect(seen(like(author: maya)), isNull);
    expect(seen(like(amount: 12.6)), isNull);
    expect(seen(like(memo: 'Q2')), isNull);
    expect(seen(like(ago: const Duration(days: 4))), isNull);
    for (final over in [
      rust.ProposalStage.cancelling,
      rust.ProposalStage.cancelled,
      rust.ProposalStage.rejected,
      rust.ProposalStage.expired,
    ]) {
      expect(seen(like(stage: over)), isNull, reason: over.name);
    }
  });

  testWidgets('an earlier payment opened instead says so', (tester) async {
    await _review(tester, quote: quoteOf(), amount: 12.5);
    final proposals =
        ProviderScope.containerOf(
              tester.element(find.byType(SendScreen)),
            ).read(proposalsProvider.notifier)
            as RecordingProposals;
    proposals.landedBefore = 'first';
    await tester.tap(find.text('Propose and approve'));
    await settleTaps(tester);
    expect(find.text('PAYMENT first?again=1'), findsOneWidget);
  });
}
