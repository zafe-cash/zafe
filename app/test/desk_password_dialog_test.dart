import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp;
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/desktop/desktop_dialog.dart';

import 'support/desktop.dart';

void main() {
  for (final what in ['payment', 'change']) {
    testWidgets('the password box says it cancels the $what', (tester) async {
      onLinux();
      await tester.pumpWidget(
        MaterialApp(
          home: AppTheme(
            data: AppThemeData.light,
            child: DeskPasswordDialog(
              reason: 'Cancel this $what',
              action: 'Cancel',
              check: (_) async => true,
            ),
          ),
        ),
      );
      await settleDesk(tester);
      expect(find.text('Cancel'), findsNothing);
      expect(find.text('Not now'), findsOneWidget);
      expect(find.text('Cancel this $what'), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());
      offLinux();
    });
  }
}
