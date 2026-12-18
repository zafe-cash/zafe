import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/receipt/receipt.dart';

const _txid =
    '10616fc1aa000000000000000000000000000000000000000000000000c84a8447';
const _address =
    'u1qwertyuiopasdfghjklzxcvbnmqwertyuiopasdfghjklzxcvbnmqwertyuiopasdfgh';

Receipt _sent({int recipients = 1}) => Receipt(
  sent: true,
  amountZat: BigInt.from(125000000),
  txid: _txid,
  to: _address,
  recipients: recipients,
  at: DateTime(2026, 12, 18, 9, 5),
  block: 3690123,
);

void main() {
  test('the text names the payment and nothing about the vault', () {
    final text = receiptText(_sent());
    expect(text, contains('Sent'));
    expect(text, contains('To: $_address'));
    expect(text, contains('Date: Dec 18, 2026, 09:05'));
    expect(text, contains('Block: 3690123'));
    expect(text, contains('Transaction: $_txid'));
  });

  test('several recipients are counted, not listed', () {
    final text = receiptText(_sent(recipients: 3));
    expect(text, contains('To: 3 recipients'));
    expect(text, isNot(contains(_address)));
  });

  test('an unmined receipt leaves out date and block', () {
    final text = receiptText(
      Receipt(sent: false, amountZat: BigInt.from(5000), txid: _txid),
    );
    expect(text, contains('Received'));
    expect(text, isNot(contains('Date:')));
    expect(text, isNot(contains('Block:')));
  });

  for (final (name, data) in [
    ('dark', AppThemeData.dark),
    ('light', AppThemeData.light),
  ]) {
    testWidgets('the card fits its frame ($name)', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: AppTheme(
            data: data,
            child: Center(child: ReceiptCard(receipt: _sent())),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Share receipt'), findsNothing);
      expect(find.text(txidLines(_txid)), findsOneWidget);
    });
  }
}
