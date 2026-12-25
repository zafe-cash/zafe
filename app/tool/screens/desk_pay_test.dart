import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/providers/proposals_provider.dart' show SendState;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import '../../test/support/desk_states.dart';
import '../../test/support/desktop.dart';
import '../../test/support/fakes.dart';
import '../../test/support/payments.dart';
import 'desk_kit.dart';

rust.PaymentQuote quoted({
  bool waits = false,
  num change = 19.9999,
  List<String> rivals = const [],
  String? cancelFirst,
}) => rust.PaymentQuote(
  feeZat: BigInt.from(10000),
  sendsAtHeight: waits ? heightAt(goesOut) : null,
  approveByHeight: waits ? heightAt(approveBy) : null,
  countedZat: zat(18.5),
  competesWith: rivals,
  replaces: const [],
  cancelFirst: cancelFirst,
  changeZat: zat(change),
);

SendPrefill paying(
  num amount, {
  String memo = 'Q1 grants',
  String to = fullAddress,
}) => SendPrefill(
  payments: [
    rust.PaymentInput(address: to, amountZat: zat(amount), memo: memo),
  ],
);

void main() {
  testWidgets('computer new payment', (tester) async {
    DeskShot pays(
      String name,
      SendPrefill? prefill, {
      rust.PaymentQuote? quote,
      List<rust.ProposalInfo> items = const [],
      num held = 0,
      num counted = 18.5,
      bool password = false,
      Future<void> Function(WidgetTester tester)? act,
    }) => DeskShot(
      name,
      path: '/send',
      extra: prefill,
      act: (t) async {
        await t.pump(const Duration(milliseconds: 400));
        await settleDesk(t);
        await act?.call(t);
      },
      () => deskWith(
        items: items,
        quote: quote ?? quoted(),
        policy: policyNow(counted: counted),
        vault: FakeVaultState(held: held),
        asksPassword: password,
      ),
    );
    await shootDesk(tester, 'pay', [
      pays('00-empty', null),
      pays('01-empty-held', null, held: 100, items: [waiting]),
      pays('02-typed', paying(4.25)),
      pays('03-over', paying(80), quote: quoted(waits: true)),
      pays(
        '04-over-by-count',
        paying(40),
        quote: quoted(waits: true),
        counted: 41,
      ),
      pays('05-too-much', paying(500)),
      pays(
        '06-only-one',
        paying(12.5),
        quote: quoted(rivals: ['w']),
        items: [waiting],
      ),
      pays(
        '07-cancel-first',
        paying(12.5),
        quote: quoted(cancelFirst: 'c'),
        items: [cancelling],
      ),
      pays(
        '08-many',
        SendPrefill(
          payments: [
            for (final p in manyPayments.take(4))
              rust.PaymentInput(
                address: p.address,
                amountZat: p.amountZat,
                memo: p.memo,
              ),
          ],
        ),
      ),
      pays('09-paid-before', paying(3, to: payee), items: paidPayee),
      pays(
        '10-long-message',
        paying(80, memo: longMessage),
        quote: quoted(waits: true),
      ),
      pays(
        '11-password',
        paying(80),
        quote: quoted(waits: true),
        password: true,
        act: (t) async {
          await t.tap(find.textContaining(RegExp('Propose and|See the')).last);
          await settleDesk(t);
          final again = find.text('Propose and approve');
          if (find.text('Not now').evaluate().isEmpty) {
            await t.tap(again.last);
            await settleDesk(t);
          }
        },
      ),
      DeskShot(
        '12-linked',
        path: '/send',
        extra: paying(4.25),
        () => linkedHome(),
      ),
      DeskShot('13-newcomer', path: '/send', () => newcomerHome()),
      DeskShot(
        '14-on-its-way',
        path: '/proposal/r/send',
        () => deskWith(
          items: [ready],
          sends: const {'r': SendState(txid: 'abc')},
        ),
      ),
      DeskShot(
        '15-sending',
        path: '/proposal/r/send',
        () => deskWith(items: [ready], sends: const {'r': SendState()}),
      ),
      DeskShot(
        '16-send-failed',
        path: '/proposal/r/send',
        () => deskWith(
          items: [ready],
          sends: const {'r': SendState(error: 'Couldn\'t reach the server.')},
        ),
      ),
    ]);
  });
}
