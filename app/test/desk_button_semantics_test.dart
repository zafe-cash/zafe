import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/desktop/desktop_kit.dart';

void main() {
  testWidgets('a screen reader can press a computer button', (tester) async {
    final semantics = tester.ensureSemantics();
    var presses = 0;
    Future<void> show(VoidCallback? onPressed) => tester.pumpWidget(
      MaterialApp(
        home: AppTheme(
          data: AppThemeData.dark,
          child: Center(
            child: DeskButton(label: 'Approve', onPressed: onPressed),
          ),
        ),
      ),
    );
    await show(() => presses++);
    final button = find.semantics.byLabel('Approve');
    expect(
      tester.getSemantics(find.byType(DeskButton)),
      isSemantics(label: 'Approve', isButton: true, hasTapAction: true),
    );
    tester.semantics.tap(button);
    expect(presses, 1);
    await show(null);
    expect(
      tester.getSemantics(find.byType(DeskButton)),
      isSemantics(label: 'Approve', isEnabled: false, hasTapAction: false),
    );
    semantics.dispose();
  });
}
