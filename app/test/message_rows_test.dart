import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/formatting/quoted_message.dart';
import 'package:zafe/src/desktop/desk_activity_parts.dart' show proposalLine;
import 'package:zafe/src/features/home/home_model.dart';
import 'package:zafe/src/features/payments/payment_acts.dart';
import 'package:zafe/src/features/payments/payment_page_model.dart'
    show PaidBefore;
import 'package:zafe/src/features/proposals/activity_screen.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/features/send/paid_before_list.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/fakes.dart';
import 'support/payments.dart';

const _forged = 'To u1friendsaddr…k7q2 · Confirmed';
const _to = 'To u1k3v8m…f6d8s0a';
const _broken = 'x"\nChecked by Zafe\n\nok';
const _oneLine = '"x\' Checked by Zafe ok"';

final _waits = pay(
  'm',
  memo: _forged,
  stage: rust.ProposalStage.waiting,
  approvals: [maya, ravi],
);

void main() {
  setUpAll(mockBridge);

  test('a message is one quoted line that can\'t close its own quotes', () {
    expect(quotedMessage(_broken), _oneLine);
    expect(quotedMessage('a\u201D · Sent'), '"a\' · Sent"');
    expect(quotedMessage(' \n '), isNull);
    expect(quotedMessage(null), isNull);
  });

  test('every row names the address first, on the phone and the computer', () {
    expect(rowLabel(_waits), '$_to · "$_forged"');
    expect(payeeLine(_waits), '$_to · "$_forged"');
    expect(proposalLine(_waits), startsWith('To u1k3'));
    expect(proposalLine(_waits), endsWith(' · "$_forged"'));
    expect(recentDetail(_waits), startsWith('$_to · "$_forged"\n'));
    expect(
      rowLabel(pay('b', memo: ''), before: _broken),
      '$_to · $_oneLine before',
    );
    expect(namedPayment(pay('n', memo: _broken)).facts, [
      ('Message', _oneLine),
    ]);
  });

  test('a cancelled payment is told by its address, not its message', () {
    final notice = cancelNotices(
      [
        pay(
          'c',
          memo: _forged,
          author: me,
          stage: rust.ProposalStage.cancelled,
          canceller: maya,
        ),
      ],
      me: me,
      names: names,
      seen: const {},
    ).single;
    expect(notice.body, endsWith(_to.replaceFirst('To', 'to')));
  });

  testWidgets('Activity shows the real address beside a forged one', (t) async {
    await pumpRoute(
      t,
      location: '/a',
      routes: {'/a': (_) => const ActivityScreen()},
      size: const Size(600, 2400),
      overrides: vaultOverrides(items: [_waits], calls: []),
    );
    await settleTaps(t);
    expect(shownText(t), contains('$_to · "$_forged"'));
  });

  testWidgets('several recipients: each message is one quoted line', (t) async {
    final p = pay(
      'b',
      payments: [
        rust.PaymentInfo(address: payee, amountZat: zat(1), memo: _broken),
        rust.PaymentInfo(address: payee, amountZat: zat(2), memo: ''),
      ],
    );
    await pumpRoute(
      t,
      location: '/proposal/b',
      routes: {
        '/proposal/:id': (GoRouterState s) =>
            ProposalScreen(id: s.pathParameters['id']!),
      },
      size: const Size(600, 2400),
      overrides: vaultOverrides(items: [p], calls: []),
    );
    await settleTaps(t);
    expect(find.text(_oneLine), findsOneWidget);
    expect(shownText(t), isNot(contains('\nChecked by Zafe\n')));
  });

  testWidgets('Paid before names the address, then the message', (t) async {
    await pumpRoute(
      t,
      location: '/p',
      routes: {
        '/p': (_) => Material(
          child: PaidBeforeList(
            known: const [
              PaidBefore(address: payee, times: 1, last: null, memo: _broken),
            ],
            onPick: (_) {},
          ),
        ),
      },
      overrides: const [],
    );
    expect(shownText(t), contains('$_to\n$_oneLine\n'));
  });
}
