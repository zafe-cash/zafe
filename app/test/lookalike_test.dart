import 'package:flutter_riverpod/flutter_riverpod.dart' show AsyncData;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/formatting/chain_day.dart';
import 'package:zafe/src/features/payments/payment_page_model.dart';
import 'package:zafe/src/features/payments/payment_widgets.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/providers/vault_address_provider.dart';
import 'package:zafe/src/rust/api/payees.dart' show PayeeStanding;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import '../tool/screens/ui3_kit.dart' show loadFonts;
import 'support/fakes.dart';
import 'support/payees.dart';
import 'support/payments.dart';

const _title = 'Looks like an address paid before, but it\'s a different one';

rust.PaymentInfo _to(String address, [num amount = 5]) =>
    rust.PaymentInfo(address: address, amountZat: zat(amount), memo: '');

final _paid = pay(
  'paid',
  stage: rust.ProposalStage.sent,
  settled: paidOn,
  payments: [_to(fullAddress)],
);

final _asked = pay('ask', payments: [_to(poisoned)], waits: false);
final _likePaid = looksLike(poisoned, fullAddress, known: booked(fullAddress));

RequestModel _model(
  rust.ProposalInfo p,
  List<dynamic> payees, {
  List<rust.ProposalInfo> all = const [],
}) => requestModel(
  inputOf(p, all: [p, _paid, ...all], payees: payees.cast()),
  review: reviewOk(),
);

Future<List<String>> _open(
  WidgetTester tester,
  rust.ProposalInfo p, {
  Size size = const Size(600, 2400),
  double textScale = 1,
}) async {
  final calls = <String>[];
  await pumpRoute(
    tester,
    location: '/proposal/${p.id}',
    routes: {
      '/proposal/:id': (GoRouterState s) =>
          ProposalScreen(id: s.pathParameters['id']!),
      '/proposal/:id/send': (_) => const Text('SEND ROUTE'),
      '/home': (_) => const Text('HOME ROUTE'),
    },
    size: size,
    textScale: textScale,
    overrides: vaultOverrides(items: [p, _paid], calls: calls),
  );
  return calls;
}

Future<List<String>> _compose(
  WidgetTester tester, {
  SendPrefill? prefill,
}) async {
  final calls = <String>[];
  await pumpRoute(
    tester,
    location: '/send',
    routes: {
      '/send': (_) => SendScreen(prefill: prefill),
      '/proposal/:id': (_) => const Text('PAYMENT'),
    },
    size: const Size(600, 2400),
    overrides: [
      ...vaultOverrides(items: [_paid], calls: calls, quote: quoteOf()),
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
  setUp(FakeApi.checks.clear);

  test('an approver is told who should check, instead of first payment', () {
    final model = _model(_asked, [_likePaid]);
    final warning = model.lookalikes.single;
    expect(warning.title, _title);
    expect(
      warning.body,
      'Thieves make such addresses. Don\'t approve until Maya has checked it with the payee on a call.',
    );
    expect(warning.knownLabel, 'Paid once, ${dayOf(paidOn)}');
    expect(warning.thisLabel, 'This payment');
    expect(model.firstLine, isNull);
    expect(model.paidBefore, isNull);
    expect(model.canApprove, isTrue);
  });

  test('without a lookalike the page says what it said before', () {
    final model = _model(_asked, [nothing]);
    expect(model.lookalikes, isEmpty);
    expect(
      model.firstLine,
      'First payment to this address. Ask Maya if the payee confirmed it on a call.',
    );
  });

  test('the same payee in another encoding was paid before', () {
    final model = _model(_asked, [isKnown(booked(fullAddress, times: 3))]);
    expect(model.firstLine, isNull);
    expect(model.newPayees, isEmpty);
    expect(model.paidBefore, 'Paid 3 times, last ${dayOf(paidOn)}');
  });

  test(
    'a payment that went out after it was declined is not a known payee',
    () {
      final p = pay('again');
      final anyway = pay(
        'anyway',
        stage: rust.ProposalStage.sent,
        sentAnyway: true,
      );
      final model = requestModel(
        inputOf(p, all: [p, anyway], payees: [nothing]),
        review: reviewOk(),
      );
      expect(model.paidBefore, isNull);
      expect(model.firstLine, startsWith('First payment to this address.'));
    },
  );

  test('the vault, another payment and another recipient are named', () {
    final ours = booked('u1ours', standing: PayeeStanding.ours);
    expect(
      _model(_asked, [
        looksLike(poisoned, fullAddress, known: ours),
      ]).lookalikes.single.title,
      'Looks like this vault\'s address, but it\'s a different one',
    );
    final other = pay('other', author: ravi, amount: 5);
    final asked = booked(
      fullAddress,
      standing: PayeeStanding.askedFor,
      payment: 'other',
    );
    final open = _model(
      _asked,
      [looksLike(poisoned, fullAddress, known: asked)],
      all: [other],
    ).lookalikes.single;
    expect(
      open.title,
      'Looks like an address in another payment, but it\'s a different one',
    );
    expect(open.knownLabel, 'Ravi\'s ${zecText(zat(5))}');
    final batch = pay(
      'batch',
      payments: [_to(fullAddress), _to('u1other'), _to(poisoned)],
    );
    final beside = _model(batch, [
      nothing,
      nothing,
      looksLike(poisoned, fullAddress, recipient: 0),
    ]).lookalikes.single;
    expect(
      beside.title,
      'Recipient 3 looks like recipient 1, but it\'s a different one',
    );
    expect(
      (beside.knownLabel, beside.thisLabel),
      ('Recipient 1', 'Recipient 3'),
    );
  });

  test('an open or waiting payment still warns, a finished one doesn\'t', () {
    String? body(rust.ProposalStage stage) => lookalikesWhileOpen(
      inputOf(pay('w', stage: stage), payees: [_likePaid]),
    ).firstOrNull?.body;
    expect(
      body(rust.ProposalStage.waiting),
      'Thieves make such addresses. Check it with the payee on a call, and cancel if it\'s wrong.',
    );
    expect(
      body(rust.ProposalStage.approved),
      'Thieves make such addresses. Check it with the payee on a call.',
    );
    expect(body(rust.ProposalStage.sent), isNull);
    expect(body(rust.ProposalStage.cancelling), isNull);
  });

  testWidgets('the request shows both addresses and still lets me approve', (
    tester,
  ) async {
    FakeApi.checks[poisoned] = _likePaid;
    final calls = await _open(tester, _asked);
    final shown = shownText(tester);
    expect(shown, contains(_title));
    expect(
      shown,
      contains('u1l8xunezsvh… …98j4pp7rhukz2'.replaceFirst('98j4pp7', '4pp7')),
    );
    expect(shown, contains('u1l8xun4qpz0… …'));
    expect(shown, isNot(contains('First payment')));
    await tester.tap(find.text('Maya checked it. Approve and send'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'approve ask']);
  });

  testWidgets('a normal request has no warning', (tester) async {
    await _open(tester, _asked);
    expect(find.byType(LookalikeCard), findsNothing);
  });

  testWidgets(
    'on a small phone the warning is seen first, then approving works',
    (tester) async {
      await tester.runAsync(loadFonts);
      FakeApi.checks[poisoned] = _likePaid;
      final calls = await _open(
        tester,
        _asked,
        size: const Size(360, 640),
        textScale: 2,
      );
      expect(find.textContaining('Approve and send'), findsNothing);
      expect(find.text('See the rest'), findsOneWidget);
      expect(calls, isEmpty);
      expect(tester.takeException(), isNull);
      var taps = 0;
      while (find.text('See the rest').evaluate().isNotEmpty && taps < 12) {
        await tester.tap(find.text('See the rest'));
        await settleTaps(tester);
        taps++;
      }
      await tester.tap(find.text('Maya checked it. Approve and send'));
      await settleTaps(tester);
      expect(calls, ['unlock', 'approve ask']);
    },
  );

  testWidgets('pasting a lookalike warns and Continue still works', (
    tester,
  ) async {
    FakeApi.checks[poisoned] = _likePaid;
    await _compose(tester);
    await tester.enterText(find.byType(EditableText), poisoned);
    await settleTaps(tester);
    expect(shownText(tester), contains(_title));
    expect(
      shownText(tester),
      contains('Call the payee and compare the underlined part.'),
    );
    await tester.enterText(find.byType(EditableText), fullAddress);
    await settleTaps(tester);
    expect(find.byType(LookalikeCard), findsNothing);
    await tester.enterText(find.byType(EditableText), poisoned);
    await settleTaps(tester);
    await tester.tap(find.text('Continue'));
    await settleTaps(tester);
    expect(find.text('Sending to'), findsOneWidget);
  });

  testWidgets('the vault\'s own address in another encoding is refused', (
    tester,
  ) async {
    FakeApi.checks[fullAddress] = isKnown(
      booked('u1old', standing: PayeeStanding.ours),
    );
    await _compose(tester);
    await tester.enterText(find.byType(EditableText), fullAddress);
    await settleTaps(tester);
    expect(shownText(tester), contains('This is the vault\'s own address.'));
  });

  testWidgets('the review warns and proposes with the same one tap', (
    tester,
  ) async {
    FakeApi.checks[poisoned] = _likePaid;
    final calls = await _compose(
      tester,
      prefill: SendPrefill(
        payments: [
          rust.PaymentInput(address: poisoned, amountZat: zat(5), memo: ''),
        ],
      ),
    );
    expect(shownText(tester), contains(_title));
    await tester.tap(find.text('I checked it. Propose and approve'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'propose 1']);
  });
}
