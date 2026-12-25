import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/config/network_config.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/app_icon.dart';
import 'package:zafe/src/features/home/home_parts.dart';

import 'support/fonts.dart';

void main() {
  setUpAll(loadAppFonts);

  test('a row shows every digit of an amount', () {
    for (final (zat, text) in [
      (3489000, '0.03489'),
      (123456789, '1.23456789'),
      (1250000000, '12.50'),
      (1, '0.00000001'),
    ]) {
      expect(
        rowAmount(BigInt.from(zat), hide: false),
        '$text $kZcashDefaultCurrencyTicker',
      );
    }
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('a long amount fits its row whole at $scale', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(328, 400);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final amount = rowAmount(BigInt.from(1234512345678), hide: false);
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: StatusRow(
              icon: AppIcons.plane,
              title: 'Sent',
              detail: 'Dec 19, 17:03',
              amount: amount,
              onTap: () {},
            ),
          ),
          builder: (_, child) =>
              AppTheme(data: AppThemeData.dark, child: child!),
        ),
      );
      expect(tester.takeException(), isNull);
      final text = find.textContaining('12345.12345678', findRichText: true);
      final rect = tester.getRect(text);
      expect(rect.right, lessThanOrEqualTo(328));
      expect(rect.left, greaterThan(40));
      final painted = tester.widget<RichText>(text);
      expect(painted.overflow, isNot(TextOverflow.ellipsis));
    });
  }
}
