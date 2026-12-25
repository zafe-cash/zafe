import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/formatting/chain_day.dart';
import 'package:zafe/src/features/policy/spending_policy_screen.dart';
import 'package:zafe/src/providers/policy_provider.dart';
import 'package:zafe/src/rust/api/vault.dart' show SpendingPolicy;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/fakes.dart';
import 'support/payments.dart';

class _Actions implements PolicyActions {
  _Actions(this.calls);
  final List<String> calls;

  static String _name(SpendingPolicy? p) => p == null
      ? 'off'
      : '${p.limitZat ~/ BigInt.from(100000000)}/${p.periodDays}/${p.delayDays}';

  @override
  Future<rust.PolicyChangeQuote> quote(SpendingPolicy? policy) async {
    final looser =
        policy == null ||
        policy.limitZat > policy50.limitZat ||
        policy.periodDays < policy50.periodDays ||
        policy.delayDays < policy50.delayDays;
    return rust.PolicyChangeQuote(
      startsAtHeight: looser ? heightAt(goesOut) : null,
      approveByHeight: looser ? heightAt(approveBy) : null,
    );
  }

  @override
  Future<String> propose(SpendingPolicy? policy) async {
    calls.add('propose ${_name(policy)}');
    return 'new';
  }

  @override
  Future<bool> decline(String changeId) async {
    calls.add('decline limit $changeId');
    return true;
  }

  @override
  Future<void> approve(String changeId) async => calls.add('approve $changeId');
}

rust.PolicyChangeInfo _change(
  String id, {
  SpendingPolicy? policy,
  bool waits = true,
  bool mine = false,
  bool accepted = false,
  bool lapsed = false,
}) => rust.PolicyChangeInfo(
  id: id,
  author: maya,
  createdAt: secs(proposedAt),
  policy: policy,
  startsAtHeight: waits ? heightAt(goesOut) : null,
  approveByHeight: waits ? heightAt(approveBy) : null,
  approvals: [
    rust.PolicyApprovalInfo(author: maya, at: secs(proposedAt)),
    if (mine) rust.PolicyApprovalInfo(author: me, at: secs(now)),
  ],
  approvedByMe: mine,
  accepted: accepted,
  lapsed: lapsed,
);

rust.PolicyInfo _info({
  SpendingPolicy? policyNow,
  bool off = false,
  List<rust.PolicyChangeInfo> changes = const [],
  SpendingPolicy? next,
  bool scheduled = false,
}) => rust.PolicyInfo(
  height: tipHeight,
  now: off ? null : policyNow ?? policy50,
  countedZat: zat(18.5),
  nextHeight: scheduled ? heightAt(goesOut) : null,
  next: next,
  changes: changes,
);

Future<List<String>> _open(
  WidgetTester tester,
  String location,
  rust.PolicyInfo info,
) async {
  final calls = <String>[];
  await pumpRoute(
    tester,
    location: location,
    size: const Size(600, 2600),
    routes: {
      '/home': (_) => const Text('HOME ROUTE'),
      '/spending-policy': (_) => const SpendingPolicyScreen(),
      '/spending-policy/edit': (GoRouterState s) =>
          PolicyEditorScreen(turnOff: s.uri.queryParameters['off'] == '1'),
      '/spending-policy/change/:id': (GoRouterState s) =>
          PolicyChangeScreen(id: s.pathParameters['id']!),
    },
    overrides: [
      ...vaultOverrides(items: const [], calls: calls, policy: info),
      policyActionsProvider.overrideWith((Ref ref) => _Actions(calls)),
    ],
  );
  await settleTaps(tester);
  return calls;
}

void main() {
  setUpAll(mockBridge);
  final out = dayOf(goesOut).replaceAll('\u00a0', ' ');

  testWidgets('off: says what a policy does and offers to set one', (
    tester,
  ) async {
    await _open(tester, '/spending-policy', _info(off: true));
    final shown = shownText(tester);
    expect(shown, contains('Every payment goes out when 2 of 3 approve.'));
    expect(find.text('Set a limit'), findsOneWidget);
    expect(find.text('Turn off'), findsNothing);
  });

  testWidgets('on: the rule, what counts, how it is enforced', (tester) async {
    await _open(tester, '/spending-policy', _info());
    final shown = shownText(tester);
    expect(shown, contains('Up to 50'));
    expect(shown, contains('Goes out when 2 of 3 approve.'));
    expect(
      shown,
      contains(
        'Goes out 2 days after it\'s proposed. Day 1: signers approve. Day 2: any signer can still cancel.',
      ),
    );
    expect(shown, contains('Counted in the last 7 days'));
    expect(shown, contains('18.5 of 50'));
    await tester.tap(find.text('How it\'s enforced'));
    await settleTaps(tester);
    expect(shownText(tester), contains('The network holds the wait'));
  });

  testWidgets('looser change: waits, says by when, proposes after unlock', (
    tester,
  ) async {
    final calls = await _open(tester, '/spending-policy/edit', _info());
    await tester.enterText(find.byType(TextField), '200');
    await tester.pump(const Duration(milliseconds: 500));
    await settleTaps(tester);
    final shown = shownText(tester);
    expect(shown, contains('Now 50'));
    expect(shown, contains('Up to 200'));
    expect(shown, contains('Starts $out'));
    expect(shown, contains('This raises the limit, so it waits.'));
    await tester.tap(find.text('Propose and approve'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'propose 200/7/1']);
  });

  testWidgets('stricter change: applies when approved', (tester) async {
    final calls = await _open(tester, '/spending-policy/edit', _info());
    await tester.enterText(find.byType(TextField), '20');
    await tester.pump(const Duration(milliseconds: 500));
    await settleTaps(tester);
    final shown = shownText(tester);
    expect(shown, contains('Starts when 2 of 3 approve'));
    expect(shown, contains('This lowers the limit, so it doesn\'t wait.'));
    await tester.tap(find.text('Propose and approve'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'propose 20/7/1']);
  });

  testWidgets('an unchanged policy can\'t be proposed', (tester) async {
    final calls = await _open(tester, '/spending-policy/edit', _info());
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Propose and approve'), warnIfMissed: false);
    await settleTaps(tester);
    expect(calls, isEmpty);
  });

  testWidgets('turning it off shows what ends and proposes none', (
    tester,
  ) async {
    final calls = await _open(tester, '/spending-policy/edit?off=1', _info());
    await tester.pump(const Duration(milliseconds: 500));
    await settleTaps(tester);
    final shown = shownText(tester);
    expect(shown, contains('Turn off the limit?'));
    expect(shown, contains('Turns off $out'));
    expect(shown, contains('one signer can\'t cancel alone'));
    await tester.tap(find.text('Ask to turn it off'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'propose off']);
  });

  testWidgets('a looser request leads with the change and names it', (
    tester,
  ) async {
    final calls = await _open(
      tester,
      '/spending-policy/change/c1',
      _info(changes: [_change('c1', policy: policyOf(200))]),
    );
    final shown = shownText(tester);
    expect(shown, contains('Maya asks to change the spending limit'));
    expect(shown, contains('Limit 50 \u2192 200'));
    expect(
      shown,
      contains('Still counted over 7 days. Larger payments still wait 2 days.'),
    );
    expect(shown, contains('Raises the limit'));
    expect(shown, contains('Starts $out, if approved'));
    expect(shown, contains('Ends if 2 of 3 haven\'t approved by'));
    expect(
      shown,
      allOf(
        contains('One more approval raises the limit.'),
        contains('If this looks wrong, call Ravi before Maya.'),
      ),
    );
    expect(find.text('Warn the others'), findsOneWidget);
    expect(shown, contains('Approved by Maya'));
    expect(find.text('Decline'), findsOneWidget);
    await tester.tap(find.text('Approve raising the limit'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'approve c1']);
  });

  testWidgets('a stricter request is plain Approve', (tester) async {
    await _open(
      tester,
      '/spending-policy/change/c2',
      _info(changes: [_change('c2', policy: policyOf(20), waits: false)]),
    );
    final shown = shownText(tester);
    expect(shown, contains('Lowers the limit'));
    expect(shown, contains('Starts when 2 of 3 approve'));
    expect(find.text('Approve'), findsOneWidget);
    expect(find.text('Approve raising the limit'), findsNothing);
  });

  testWidgets('a request to turn it off says so on the button', (tester) async {
    await _open(
      tester,
      '/spending-policy/change/c3',
      _info(changes: [_change('c3')]),
    );
    final shown = shownText(tester);
    expect(shown, contains('Maya asks to turn off the limit'));
    expect(shown, contains('Turn off the limit?'));
    expect(find.text('Approve turning it off'), findsOneWidget);
  });

  testWidgets('a lapsed change offers no approve', (tester) async {
    await _open(
      tester,
      '/spending-policy/change/c4',
      _info(changes: [_change('c4', policy: policyOf(200), lapsed: true)]),
    );
    expect(shownText(tester), contains('Not approved in time'));
    expect(find.text('Approve raising the limit'), findsNothing);
  });

  testWidgets('my pending change shows what it needs and no second edit', (
    tester,
  ) async {
    await _open(
      tester,
      '/spending-policy',
      _info(changes: [_change('c5', policy: policyOf(200), mine: true)]),
    );
    final shown = shownText(tester);
    expect(shown, contains('Starts $out, if approved in time.'));
    expect(find.text('Change'), findsNothing);
  });

  testWidgets('scheduled: cancelling it proposes the current policy', (
    tester,
  ) async {
    final calls = await _open(
      tester,
      '/spending-policy',
      _info(
        scheduled: true,
        next: policyOf(200),
        changes: [
          _change('c6', policy: policyOf(200), mine: true, accepted: true),
        ],
      ),
    );
    final shown = shownText(tester);
    expect(shown, contains('Changes $out'));
    expect(shown, contains('Approved by Maya and you.'));
    await tester.tap(find.text('Ask to cancel the change'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'propose 50/7/1']);
  });

  testWidgets('the editor keeps an exact limit and sees it as unchanged', (
    tester,
  ) async {
    final exact = rust.PolicyInfo(
      height: tipHeight,
      now: SpendingPolicy(
        limitZat: BigInt.from(123456780012),
        periodDays: 7,
        delayDays: 1,
      ),
      countedZat: BigInt.zero,
      changes: const [],
    );
    final calls = await _open(tester, '/spending-policy/edit', exact);
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '1234.56780012',
    );
    await tester.tap(find.text('Propose and approve'), warnIfMissed: false);
    await settleTaps(tester);
    expect(calls, isEmpty);
  });

  testWidgets('an older quote that answers late never replaces the newer', (
    tester,
  ) async {
    final calls = <String>[];
    final slow = _SlowQuotes();
    await pumpRoute(
      tester,
      location: '/spending-policy/edit',
      size: const Size(600, 2600),
      routes: {
        '/spending-policy/edit': (_) => const PolicyEditorScreen(),
        '/spending-policy': (_) => const Text('POLICY ROUTE'),
      },
      overrides: [
        ...vaultOverrides(items: const [], calls: calls, policy: _info()),
        policyActionsProvider.overrideWith((Ref ref) => slow),
      ],
    );
    await settleTaps(tester);
    await tester.enterText(find.byType(TextField), '200');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField), '20');
    await tester.pump(const Duration(milliseconds: 400));
    slow.answer('20/7/1', null);
    await settleTaps(tester);
    slow.answer('200/7/1', heightAt(goesOut));
    await settleTaps(tester);
    final shown = shownText(tester);
    expect(shown, contains('Starts when 2 of 3 approve'));
    expect(shown, isNot(contains('raises the limit')));
  });

  testWidgets('undoing a scheduled change reads as keeping the policy', (
    tester,
  ) async {
    final info = rust.PolicyInfo(
      height: tipHeight,
      now: policy50,
      countedZat: BigInt.zero,
      nextHeight: heightAt(goesOut),
      next: policyOf(200),
      changes: [_change('undo', policy: policy50, waits: false)],
    );
    await _open(tester, '/spending-policy/change/undo', info);
    final shown = shownText(tester);
    expect(shown, contains('Keep 50'));
    expect(shown, contains('Stops the change'));
    expect(shown, contains('Limit 50 → 200'));
    expect(shown, contains('Without enough, the change goes ahead.'));
    await _open(tester, '/spending-policy', info);
    final view = shownText(tester);
    expect(view, contains('Cancelling it needs 1 more approval'));
    expect(find.text('Ask to cancel the change'), findsNothing);
  });
}

class _SlowQuotes implements PolicyActions {
  final _waiting = <String, Completer<rust.PolicyChangeQuote>>{};

  void answer(String name, int? startsAt) => _waiting[name]!.complete(
    rust.PolicyChangeQuote(startsAtHeight: startsAt, approveByHeight: startsAt),
  );

  @override
  Future<rust.PolicyChangeQuote> quote(SpendingPolicy? policy) =>
      (_waiting[_Actions._name(policy)] = Completer()).future;

  @override
  Future<String> propose(SpendingPolicy? policy) async => 'new';

  @override
  Future<bool> decline(String changeId) async {
    return true;
  }

  @override
  Future<void> approve(String changeId) async {}
}
