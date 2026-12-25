import 'package:flutter/widgets.dart' show EditableText;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/rust/api/payees.dart' show PayeeCheck, PayeeStanding;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import '../../test/support/payees.dart';
import '../../test/support/payments.dart' show fullAddress, pay;
import 'ui3_kit.dart';

const _other =
    'u1q7m2xv9k4tz8hs3wn6rj5yd0gfc2pae7l9uq3xk6vm8t4zs2hw7nr5jy9dg0fcp3ae6l8uq2xk5vm7t9zs4hw6nr3jy8dg2fcp5ae7l0uq9xk3vm6t8zs5hw4nr2jy7dg9fcp0ae3l6';

rust.PaymentInfo _to(String address, num amount, [String memo = '']) =>
    rust.PaymentInfo(
      address: address,
      amountZat: BigInt.from(zec(amount)),
      memo: memo,
    );

final _single = pay(
  'ask',
  amount: 40,
  payments: [_to(poisoned, 40, 'Audit, second half')],
  waits: false,
);
final _batch = pay(
  'batch',
  amount: 57,
  payments: [
    _to(fullAddress, 40, 'Audit'),
    _to(_other, 12, 'Design'),
    _to(poisoned, 5, 'Expenses'),
  ],
  waits: false,
);
final _waits = pay(
  'waits',
  amount: 40,
  payments: [_to(poisoned, 40)],
  approvals: const [maya, me],
  stage: rust.ProposalStage.waiting,
);

GoRouter _at(String location, [SendPrefill? prefill]) => GoRouter(
  initialLocation: location,
  routes: [
    GoRoute(
      path: '/proposal/:id',
      builder: (_, s) => ProposalScreen(id: s.pathParameters['id']!),
    ),
    GoRoute(
      path: '/send',
      builder: (_, _) => SendScreen(prefill: prefill),
    ),
  ],
);

rust.PaymentInput _input(String address, num amount) => rust.PaymentInput(
  address: address,
  amountZat: BigInt.from(zec(amount)),
  memo: '',
);

void main() {
  testWidgets('lookalike warnings', (tester) async {
    final paid = looksLike(poisoned, fullAddress, known: booked(fullAddress));
    void now(PayeeCheck check) {
      FakeApi.checks
        ..clear()
        ..[poisoned] = check;
    }

    now(paid);
    final before = pay(
      'before',
      stage: rust.ProposalStage.sent,
      settled: paidOn,
      payments: [_to(fullAddress, 40)],
    );
    final problems = <String>[
      ...await renderShots(tester, [
        Shot(
          'request',
          baseOverrides(items: [_single, before]),
          route: () => _at('/proposal/ask'),
        ),
        Shot(
          'request_scrolled',
          baseOverrides(items: [_single, before]),
          route: () => _at('/proposal/ask'),
          after: (tester) async {
            for (var taps = 0; taps < 2; taps++) {
              final rest = find.text('See the rest');
              if (rest.evaluate().isNotEmpty) await tester.tap(rest);
              await settle(tester, 4);
            }
          },
        ),
        Shot(
          'request_batch',
          baseOverrides(items: [_batch, before]),
          route: () => _at('/proposal/batch'),
        ),
        Shot(
          'waiting',
          baseOverrides(items: [_waits, before]),
          route: () => _at('/proposal/waits'),
        ),
        Shot(
          'paste',
          baseOverrides(items: [before]),
          route: () => _at('/send'),
          after: (tester) async {
            await tester.enterText(find.byType(EditableText).first, poisoned);
          },
        ),
        Shot(
          'review',
          baseOverrides(items: [before]),
          route: () =>
              _at('/send', SendPrefill(payments: [_input(poisoned, 40)])),
        ),
      ], folder: 'lookalike'),
    ];
    now(
      looksLike(
        poisoned,
        fullAddress,
        known: booked(fullAddress, standing: PayeeStanding.ours),
      ),
    );
    problems.addAll(
      await renderShots(tester, [
        Shot(
          'request_own',
          baseOverrides(items: [_single, before]),
          route: () => _at('/proposal/ask'),
        ),
      ], folder: 'lookalike'),
    );
    now(
      looksLike(
        poisoned,
        fullAddress,
        known: booked(
          fullAddress,
          standing: PayeeStanding.askedFor,
          payment: 'before',
        ),
      ),
    );
    problems.addAll(
      await renderShots(tester, [
        Shot(
          'request_asked',
          baseOverrides(items: [_single, before]),
          route: () => _at('/proposal/ask'),
        ),
      ], folder: 'lookalike'),
    );
    FakeApi.checks.clear();
    problems.addAll(
      await renderShots(tester, [
        Shot(
          'request_normal',
          baseOverrides(items: [_single, before]),
          route: () => _at('/proposal/ask'),
        ),
      ], folder: 'lookalike'),
    );
    expect(problems, isEmpty);
  });
}
