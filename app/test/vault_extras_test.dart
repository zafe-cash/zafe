import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/widgets/app_switch.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/onboarding/create_vault_screen.dart';
import 'package:zafe/src/features/onboarding/join_vault_screen.dart';
import 'package:zafe/src/features/payments/payment_page_model.dart';
import 'package:zafe/src/features/proposals/activity_screen.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/features/settings/settings_screen.dart';
import 'package:zafe/src/notifications/actionable.dart';
import 'package:zafe/src/providers/setup_step.dart';
import 'package:zafe/src/providers/vault_address_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/vault.dart' show SpendingPolicy;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/fakes.dart';
import 'support/payments.dart';

rust.PolicyChangeInfo _change(
  String id, {
  bool mine = false,
  bool accepted = false,
  bool lapsed = false,
}) => rust.PolicyChangeInfo(
  id: id,
  author: maya,
  createdAt: secs(proposedAt),
  policy: policyOf(200),
  approvals: const [],
  approvedByMe: mine,
  accepted: accepted,
  lapsed: lapsed,
);

rust.PolicyInfo _policy(List<rust.PolicyChangeInfo> changes) => rust.PolicyInfo(
  height: tipHeight,
  now: policy50,
  countedZat: BigInt.zero,
  changes: changes,
);

void main() {
  setUpAll(mockBridge);

  test('policy asks count like payment asks; lapsed and mine do not', () {
    final count = actionableCount(
      [
        pay('a'),
        pay('w', approvals: [maya, me], stage: rust.ProposalStage.waiting),
      ],
      height: tipHeight,
      policy: _policy([
        _change('ask'),
        _change('mine', mine: true),
        _change('lapsed', lapsed: true),
        _change('done', accepted: true),
      ]),
    );
    expect(count, 2);
    expect(actionableCount([pay('a')], height: tipHeight), 1);
  });

  test('removing a vault forgets which cancels were seen', () async {
    SharedPreferences.setMockInitialValues({
      seenCancelsKey('v1'): ['p1'],
      seenCancelsKey('v2'): ['p2'],
    });
    await forgetVaultPrefs('v1');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(seenCancelsKey('v1')), isNull);
    expect(prefs.getStringList(seenCancelsKey('v2')), ['p2']);
  });

  test('a payment waits exactly when it has a send height', () {
    expect(paymentWaits(pay('a')), isTrue);
    expect(paymentWaits(pay('a', waits: false)), isFalse);
  });

  testWidgets('offline Home: says so once and stops new payments', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await pumpRoute(
      tester,
      location: '/home',
      size: const Size(600, 2600),
      routes: {
        '/home': (_) => HomeView(onRefresh: () async {}),
        '/send': (_) => const Text('COMPOSE ROUTE'),
      },
      overrides: [
        ...vaultOverrides(
          items: [
            pay('w', approvals: [maya, me], stage: rust.ProposalStage.waiting),
          ],
          calls: [],
          vault: FakeVaultState(held: 100, error: offlineError),
          relayError: offlineError,
        ),
        ...homeOverrides(),
      ],
    );
    await settleTaps(tester);
    final shown = shownText(tester);
    expect('No connection'.allMatches(shown).length, 1);
    expect(shown, contains('Nothing can be approved or cancelled.'));
    expect(shown, contains('Shown as of Dec 22, 14:05.'));
    expect(shown, contains('To stop it, ask Maya or Ravi.'));
    await tester.tap(find.text('New payment'), warnIfMissed: false);
    await settleTaps(tester);
    expect(find.text('COMPOSE ROUTE'), findsNothing);
  });

  testWidgets('a lapsed policy change is a Recent row, not an ask', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await pumpRoute(
      tester,
      location: '/home',
      size: const Size(600, 2600),
      routes: {'/home': (_) => HomeView(onRefresh: () async {})},
      overrides: [
        ...vaultOverrides(
          items: const [],
          calls: [],
          policy: _policy([_change('old', lapsed: true)]),
        ),
        ...homeOverrides(),
      ],
    );
    await settleTaps(tester);
    final shown = shownText(tester);
    expect(shown, contains('Limit change not approved'));
    expect(shown, isNot(contains('Needs you')));
  });

  testWidgets('Activity lists what needs me and what waits as live rows', (
    tester,
  ) async {
    await pumpRoute(
      tester,
      location: '/activity',
      size: const Size(600, 2600),
      routes: {
        '/activity': (_) => const ActivityScreen(),
        '/proposal/:id': (GoRouterState s) =>
            Text('PAYMENT ${s.pathParameters['id']}'),
      },
      overrides: [
        ...vaultOverrides(
          items: [
            pay('ask', amount: 12.5, memo: 'Audit', waits: false),
            pay('w', approvals: [maya, me], stage: rust.ProposalStage.waiting),
            pay(
              'x',
              approvals: [maya, me],
              stage: rust.ProposalStage.cancelled,
              canceller: ravi,
              settled: DateTime(2026, 12, 23, 14, 31),
            ),
          ],
          calls: [],
        ),
        ...homeOverrides(),
      ],
    );
    await settleTaps(tester);
    final shown = shownText(tester);
    expect(shown, contains('In progress'));
    expect(shown, contains('Maya asks to send'));
    expect(shown, contains('Cancelled by Ravi'));
    expect('Maya asks to send'.allMatches(shown).length, 1);
    await tester.tap(find.text('Maya asks to send'));
    await settleTaps(tester);
    expect(find.text('PAYMENT ask'), findsOneWidget);
  });

  testWidgets('the page cancel spins only once confirmed, fails once', (
    tester,
  ) async {
    final calls = <String>[];
    await pumpRoute(
      tester,
      location: '/proposal/w',
      size: const Size(600, 2400),
      routes: {
        '/proposal/:id': (GoRouterState s) =>
            ProposalScreen(id: s.pathParameters['id']!),
      },
      overrides: vaultOverrides(
        items: [
          pay('w', approvals: [maya, me], stage: rust.ProposalStage.waiting),
        ],
        calls: calls,
        failCancel: StateError('offline'),
      ),
    );
    await tester.tap(find.text('Cancel for everyone'));
    await settleTaps(tester);
    expect(find.text('Cancel this payment?'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Loading')), findsNothing);
    await tester.tap(find.text('Cancel for everyone').last);
    await settleTaps(tester);
    await tester.pump(const Duration(seconds: 2));
    final shown = shownText(tester);
    expect('The cancel hasn\'t gone through'.allMatches(shown).length, 1);
    expect(shown, isNot(contains('Something went wrong')));
    expect(calls, ['unlock', 'cancel w']);
  });

  testWidgets('Create: off by default; on needs a limit; passes the policy', (
    tester,
  ) async {
    final created = <SpendingPolicy?>[];
    await pumpRoute(
      tester,
      location: '/create',
      size: const Size(600, 3200),
      routes: {
        '/create': (_) => const CreateVaultScreen(),
        '/setup': (_) => const Text('SETUP ROUTE'),
      },
      overrides: vaultOverrides(items: const [], calls: [], created: created),
    );
    await settleTaps(tester);
    final shown = shownText(tester);
    expect(shown, contains('Signers'));
    expect(shown, isNot(contains('Members')));
    expect(shown, contains('Spending limit'));
    expect(shown, isNot(contains('Over the limit, goes out after')));
    await tester.enterText(find.byType(TextField).first, 'Grants');
    await tester.pump();
    await tester.tap(find.byType(AppSwitch));
    await settleTaps(tester);
    expect(shownText(tester), contains('Over the limit, goes out after'));
    expect(shownText(tester), contains('Up to 50'));
    await tester.enterText(find.byType(TextField).last, '');
    await tester.pump();
    await tester.tap(find.text('Create vault'), warnIfMissed: false);
    await settleTaps(tester);
    expect(created, isEmpty);
    await tester.enterText(find.byType(TextField).last, '75');
    await tester.pump();
    await tester.tap(find.text('Create vault'));
    await settleTaps(tester);
    expect(created.single!.limitZat, zat(75));
    expect(created.single!.delayDays, 1);
  });

  testWidgets('Join shows the vault\'s rule before joining', (tester) async {
    await pumpRoute(
      tester,
      location: '/join',
      size: const Size(600, 2600),
      routes: {
        '/join': (_) =>
            const JoinVaultScreen(initialInvite: 'zafe-invite-v4:abc'),
      },
      overrides: vaultOverrides(items: const [], calls: []),
    );
    await settleTaps(tester);
    final shown = shownText(tester);
    expect(shown, contains('Up to 50'));
    expect(shown, contains('Goes out when 2 of 3 approve.'));
  });

  testWidgets('recipient step offers addresses this vault has paid', (
    tester,
  ) async {
    await pumpRoute(
      tester,
      location: '/send',
      size: const Size(600, 2400),
      routes: {'/send': (_) => const SendScreen()},
      overrides: [
        ...vaultOverrides(
          items: [
            pay(
              's',
              approvals: [maya, me],
              stage: rust.ProposalStage.sent,
              settled: DateTime(2026, 12, 18),
            ),
            pay(
              'asked',
              payments: [
                rust.PaymentInfo(
                  address: 'u1someoneelse',
                  amountZat: zat(1),
                  memo: 'Not paid yet',
                ),
              ],
            ),
          ],
          calls: [],
        ),
        vaultAddressProvider.overrideWithBuild(
          (_, _) => const AsyncData('t3own'),
        ),
      ],
    );
    await settleTaps(tester);
    final shown = shownText(tester);
    expect(shown, contains('Paid before'));
    expect(shown, contains('Paid once, Fri, Dec 18'));
    expect(shown, isNot(contains('Not paid yet')));
    expect(find.text('"Q1 grants"'), findsOneWidget);
    await tester.tap(find.textContaining('To u1k3v8m…f6d8s0a'));
    await settleTaps(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      payee,
    );
    expect(find.text('Paid before'), findsNothing);
    expect(find.text('Continue'), findsOneWidget);
  });

  testWidgets('compose: within the limit no pill; a late quote is dropped', (
    tester,
  ) async {
    final calls = <String>[];
    await pumpRoute(
      tester,
      location: '/send',
      size: const Size(600, 2400),
      routes: {
        '/send': (_) => SendScreen(
          prefill: SendPrefill(
            payments: [
              rust.PaymentInput(
                address: payee,
                amountZat: BigInt.zero,
                memo: 'Audit',
              ),
            ],
          ),
        ),
      },
      overrides: [
        ...vaultOverrides(
          items: [
            pay('w', approvals: [maya, me], stage: rust.ProposalStage.waiting),
          ],
          calls: calls,
          vault: FakeVaultState(held: 100),
          quote: quoteOf(),
        ),
        vaultAddressProvider.overrideWithBuild(
          (_, _) => const AsyncData('t3own'),
        ),
      ],
    );
    await settleTaps(tester);
    await tester.enterText(find.byType(TextField).first, '12.5');
    await tester.pump(const Duration(milliseconds: 500));
    await settleTaps(tester);
    var shown = shownText(tester);
    expect(shown, isNot(contains('Waits until')));
    expect(shown, contains('42.3748'));
    expect(shown, contains('100 TAZ is held for a payment of 80'));
    expect(find.text('Review'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '60');
    await tester.pump(const Duration(milliseconds: 500));
    await settleTaps(tester);
    shown = shownText(tester);
    expect(shown, contains('Not enough'));
    expect(shown, isNot(contains('Waits until')));
  });

  testWidgets('Send now: a second tap during unlock opens one send', (
    tester,
  ) async {
    final calls = <String>[];
    final hold = Completer<void>();
    var pushes = 0;
    await pumpRoute(
      tester,
      location: '/proposal/s1',
      size: const Size(600, 2400),
      routes: {
        '/proposal/:id': (GoRouterState s) =>
            ProposalScreen(id: s.pathParameters['id']!),
        '/proposal/:id/send': (_) {
          pushes++;
          return const Text('SEND ROUTE');
        },
      },
      overrides: vaultOverrides(
        items: [
          pay('s1', approvals: [maya, me], stage: rust.ProposalStage.approved),
        ],
        calls: calls,
        holdUnlock: hold,
      ),
    );
    await tester.tap(find.text('Send now'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Send now'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 50));
    hold.complete();
    await settleTaps(tester);
    expect(calls, ['unlock']);
    expect(pushes, 1);
  });

  testWidgets('Settings shows the policy and opens it', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await pumpRoute(
      tester,
      location: '/settings',
      size: const Size(600, 3200),
      routes: {
        '/settings': (_) => const SettingsScreen(),
        '/spending-policy': (_) => const Text('POLICY ROUTE'),
      },
      overrides: [
        ...vaultOverrides(
          items: const [],
          calls: [],
          policy: _policy(const []),
        ),
        ...homeOverrides(),
      ],
    );
    await settleTaps(tester);
    final shown = shownText(tester);
    expect(shown, contains('Spending limit'));
    expect(shown, contains('in 7 days'));
    await tester.tap(find.text('Spending limit'));
    await settleTaps(tester);
    expect(find.text('POLICY ROUTE'), findsOneWidget);
  });
}
