import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/config/network_config.dart';
import 'package:zafe/src/core/formatting/chain_day.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/signers/join_change_screen.dart';
import 'package:zafe/src/providers/member_changes_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/members.dart' as members_api;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/fakes.dart';
import 'support/payments.dart';

List<Override> _changing(members_api.MemberChangeStage stage) => [
  memberChangesProvider.overrideWith(
    () => FakeChanges([
      change(
        'c1',
        stage: stage,
        joiners: [joiner(confirmed: true)],
        newThreshold: 3,
        moving: 11.0476,
        movesAt: tipHeight + 500,
        doneAt: tipHeight - 4,
      ),
    ], const []),
  ),
];

Map<String, Widget Function(GoRouterState)> _routes() => {
  '/home': (_) => HomeView(onRefresh: () async {}),
  '/proposal/:id': (s) => Text('PAYMENT ${s.pathParameters['id']}'),
  '/spending-policy': (_) => const Text('POLICY ROUTE'),
  '/spending-policy/change/:id': (s) =>
      Text('CHANGE ${s.pathParameters['id']}'),
  '/send': (_) => const Text('COMPOSE ROUTE'),
  '/receive': (_) => const Text('RECEIVE ROUTE'),
  '/activity': (_) => const Text('ACTIVITY ROUTE'),
  '/unapproved': (_) => const Text('UNAPPROVED'),
};

Future<void> _home(
  WidgetTester tester, {
  List<rust.ProposalInfo> items = const [],
  num held = 0,
  rust.PolicyInfo? policy,
  VaultState? vault,
  DateTime? clockNow,
  List<rust.UnapprovedSpendDetail> unapproved = const [],
  List<Override> extra = const [],
  rust.SentBefore before = const rust.SentBefore(payments: [], unlogged: []),
  bool changes = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  await pumpRoute(
    tester,
    location: '/home',
    routes: _routes(),
    size: const Size(600, 2600),
    overrides: [
      ...vaultOverrides(
        items: items,
        calls: [],
        vault: vault ?? FakeVaultState(held: held),
        policy: policy,
        clockNow: clockNow,
        before: before,
        changes: changes,
      ),
      ...homeOverrides(unapproved: unapproved),
      ...extra,
    ],
  );
  await settleTaps(tester);
}

void main() {
  setUpAll(mockBridge);
  final out = dayOf(goesOut).replaceAll('\u00a0', ' ');

  testWidgets('idle Home: balance, actions, no empty sections', (tester) async {
    await _home(tester);
    final shown = shownText(tester);
    expect(shown, contains('142.3748'));
    expect(shown, contains('2 of 3 signers to send'));
    expect(shown, isNot(contains('Needs you')));
    expect(shown, isNot(contains('In progress')));
    expect(shown, isNot(contains('free ·')));
    expect(find.text('New payment'), findsOneWidget);
  });

  testWidgets('a request needs me: one card with Review and the wait', (
    tester,
  ) async {
    await _home(tester, items: [pay('a')], held: 100);
    final shown = shownText(tester);
    expect(shown, contains('Needs you'));
    expect(shown, contains('Maya asks to send'));
    expect(shown, contains('"Q1 grants"'));
    expect(shown, contains('Waits until $out'));
    expect(find.text('Decline'), findsNothing);
    await tester.tap(find.text('Review'));
    await settleTaps(tester);
    expect(find.text('PAYMENT a'), findsOneWidget);
  });

  testWidgets('while the vault moves, a request waits and asks nothing', (
    tester,
  ) async {
    await _home(
      tester,
      items: [pay('a')],
      held: 142.3748,
      changes: false,
      extra: _changing(members_api.MemberChangeStage.waiting),
    );
    final shown = shownText(tester);
    expect(shown, isNot(contains('Needs you')));
    expect(shown, contains('Can\'t be approved now'));
    expect(shown, isNot(contains('Payments tie up')));
    expect(shown, isNot(contains('comes back')));
    expect(shown, contains('142.3748 moves to the new address.'));
  });

  testWidgets('money on its way to the new address never shows as nothing', (
    tester,
  ) async {
    await _home(
      tester,
      vault: FakeVaultState(total: 0),
      changes: false,
      extra: _changing(members_api.MemberChangeStage.waiting),
    );
    final shown = shownText(tester);
    expect(shown, contains('Moving to the new address'));
    expect(shown, contains('11.0476'));
    expect(shown, contains('3 of 3 signers to send'));
  });

  testWidgets('money at the new address shows who sends from there', (
    tester,
  ) async {
    await _home(
      tester,
      changes: false,
      extra: _changing(members_api.MemberChangeStage.done),
    );
    final shown = shownText(tester);
    expect(shown, contains('At the new address'));
    expect(shown, contains('3 of 3 signers to send'));
    expect(
      shown,
      contains(momentOf(clockAt().at(tipHeight - 4)).replaceAll('\u00a0', ' ')),
    );
  });

  testWidgets('a move in many pieces is one row on Home', (tester) async {
    await _home(
      tester,
      before: rust.SentBefore(
        unlogged: const [],
        payments: [
          for (var i = 0; i < 14; i++)
            rust.PastPayment(
              kind: rust.PastKind.movedToNewSigners,
              proposal: pay(
                'm$i',
                stage: rust.ProposalStage.sent,
                payments: const [],
                settled: DateTime(2026, 12, 21, 9),
              ),
              feeZat: zat(0.0001),
            ),
          rust.PastPayment(
            kind: rust.PastKind.paid,
            proposal: pay(
              'paid',
              amount: 11,
              stage: rust.ProposalStage.sent,
              settled: DateTime(2026, 12, 18, 9),
            ),
            feeZat: zat(0.0001),
          ),
        ],
      ),
    );
    expect(find.text('Moved to a new address'), findsOneWidget);
    expect(shownText(tester), contains('11.00'));
  });

  testWidgets('a waiting payment is In progress with its date, and held', (
    tester,
  ) async {
    await _home(
      tester,
      held: 100,
      items: [
        pay('w', approvals: [maya, me], stage: rust.ProposalStage.waiting),
      ],
    );
    final shown = shownText(tester);
    expect(shown, contains('In progress'));
    expect(shown, contains('Goes out $out'));
    expect(shown, contains('42.3748 to spend now'));
    expect(shown, isNot(contains('Needs you')));
    await tester.tap(find.text('Goes out ${dayOf(goesOut)}'));
    await settleTaps(tester);
    expect(find.text('PAYMENT w'), findsOneWidget);
  });

  testWidgets('money gone without approval comes first and opens its page', (
    tester,
  ) async {
    await _home(
      tester,
      items: [pay('a')],
      unapproved: [spent('f' * 64, minedHeight: tipHeight - 40, left: 4.2)],
    );
    final shown = shownText(tester);
    expect(shown, contains('4.20 $kZcashDefaultCurrencyTicker was sent'));
    expect(
      shown.indexOf(
        '4.20 $kZcashDefaultCurrencyTicker was sent without approval in Zafe',
      ),
      lessThan(shown.indexOf('Vault balance')),
    );
    expect(shown, contains('Call Maya and Ravi now.'));
    await tester.tap(
      find.text(
        '4.20 $kZcashDefaultCurrencyTicker was sent without approval in Zafe',
      ),
    );
    await settleTaps(tester);
    expect(find.text('UNAPPROVED'), findsOneWidget);
  });

  testWidgets('someone who is not a signer yet sees no empty balance', (
    tester,
  ) async {
    await _home(
      tester,
      vault: JoinedVaultState(total: 0),
      extra: [
        ...joinOverrides(),
        seatProvider.overrideWith(
          (_) async => const SeatState(inEffect: false),
        ),
      ],
    );
    final shown = shownText(tester);
    expect(shown, contains('You\'re not a signer yet'));
    expect(shown, isNot(contains('0.00')));
    expect(shown, isNot(contains('Vault balance')));
    expect(shown, isNot(contains('Synced')));
    expect(shown, isNot(contains('Recent activity')));
  });

  testWidgets('both sections at once, and finished ones in Recent activity', (
    tester,
  ) async {
    await _home(
      tester,
      held: 100,
      items: [
        pay('n', amount: 12.5, memo: 'Audit', waits: false),
        pay('w', approvals: [maya, me], stage: rust.ProposalStage.waiting),
        pay(
          's',
          amount: 15.5,
          memo: '',
          approvals: [maya, me],
          stage: rust.ProposalStage.sent,
          settled: DateTime(2026, 12, 19, 17, 3),
        ),
      ],
    );
    final shown = shownText(tester);
    expect(shown.indexOf('Needs you'), lessThan(shown.indexOf('In progress')));
    expect(
      shown.indexOf('In progress'),
      lessThan(shown.indexOf('Recent activity')),
    );
    expect(shown, contains('Sent'));
    expect(shown, contains('Dec 19, 17:03'));
  });

  testWidgets('ready to send keeps Send now on the card', (tester) async {
    await _home(
      tester,
      held: 100,
      items: [
        pay('r', approvals: [maya, me], stage: rust.ProposalStage.approved),
      ],
    );
    final shown = shownText(tester);
    expect(shown, contains('Approved, not sent yet'));
    expect(shown, contains('Any signer can send it now. After '));
    expect(find.text('Send now'), findsOneWidget);
  });

  testWidgets('a cancel by someone else is a notice that opens the payment', (
    tester,
  ) async {
    await _home(
      tester,
      items: [
        pay(
          'x',
          author: me,
          approvals: [me, maya],
          stage: rust.ProposalStage.cancelled,
          canceller: ravi,
          settled: DateTime(2026, 12, 23, 14, 31),
        ),
      ],
    );
    expect(shownText(tester), contains('Ravi cancelled your payment'));
    await tester.tap(find.text('Ravi cancelled your payment'));
    await settleTaps(tester);
    expect(find.text('PAYMENT x'), findsOneWidget);
  });

  testWidgets('a policy change asked of me is a Review card', (tester) async {
    await _home(
      tester,
      policy: rust.PolicyInfo(
        height: tipHeight,
        now: policy50,
        countedZat: zat(18.5),
        changes: [
          rust.PolicyChangeInfo(
            id: 'c1',
            author: maya,
            createdAt: secs(proposedAt),
            policy: policyOf(200),
            startsAtHeight: heightAt(goesOut),
            approveByHeight: heightAt(approveBy),
            approvals: [
              rust.PolicyApprovalInfo(author: maya, at: secs(proposedAt)),
            ],
            approvedByMe: false,
            accepted: false,
            lapsed: false,
          ),
          rust.PolicyChangeInfo(
            id: 'old',
            author: ravi,
            createdAt: secs(proposedAt),
            policy: policyOf(500),
            approvals: const [],
            approvedByMe: false,
            accepted: false,
            lapsed: true,
          ),
        ],
      ),
    );
    final shown = shownText(tester);
    expect(shown, contains('Maya asks to change the limit'));
    expect(shown, contains('Limit 50 → 200'));
    expect(shown, isNot(contains('Limit 500')));
    await tester.tap(find.text('Review'));
    await settleTaps(tester);
    expect(find.text('CHANGE c1'), findsOneWidget);
  });

  testWidgets('a scheduled policy change shows on Home with its day', (
    tester,
  ) async {
    await _home(
      tester,
      policy: rust.PolicyInfo(
        height: tipHeight,
        now: policy50,
        countedZat: zat(18.5),
        nextHeight: heightAt(goesOut),
        next: policyOf(200),
        changes: const [],
      ),
    );
    final shown = shownText(tester);
    expect(shown, contains('Limit changes $out'));
    await tester.tap(find.text('Limit changes ${dayOf(goesOut)}'));
    await settleTaps(tester);
    expect(find.text('POLICY ROUTE'), findsOneWidget);
  });

  testWidgets('server behind: says so and dates read about', (tester) async {
    await _home(
      tester,
      held: 100,
      items: [
        pay('w', approvals: [maya, me], stage: rust.ProposalStage.waiting),
      ],
      clockNow: now.add(const Duration(hours: 2)),
    );
    final shown = shownText(tester);
    expect(shown, contains('A bit behind'));
    expect(shown, contains('Goes out about $out'));
  });
}
