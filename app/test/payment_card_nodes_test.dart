import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/payments/payment_widgets.dart';

void main() {
  testWidgets('the payment card reads as amount, what is next, and address', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AppTheme(
          data: AppThemeData.light,
          child: PaymentHero(
            amountText: '0.05',
            next: const Text('Needs 2 more approvals'),
            chip: PayeeChip(
              address: 'tmAMWUnn1jjpM7TDbX1Pyk5xGJpThse453ND',
              onTap: () {},
              onCard: true,
            ),
          ),
        ),
      ),
    );
    String? labelOf(String text) =>
        tester.getSemantics(find.textContaining(text)).label;
    SemanticsNode chip() => tester.getSemantics(find.textContaining('tmAMWU'));
    expect(labelOf('0.05'), 'Payment\n0.05 TAZ');
    expect(labelOf('Needs 2'), 'Needs 2 more approvals');
    expect(chip().label, startsWith('Show the full address\nTo '));
    expect(chip().flagsCollection.isButton, isTrue);
    expect(
      tester.getSemantics(find.textContaining('0.05')).flagsCollection.isButton,
      isFalse,
    );
  });
}
