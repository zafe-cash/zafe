import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/platform/instance_lock.dart';
import 'package:zafe/src/core/theme/app_theme.dart';

import 'support/desktop.dart' show offLinux, onLinux;

void main() {
  Future<void> show(WidgetTester tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(360, 640);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 640),
            textScaler: TextScaler.linear(2),
          ),
          child: AppTheme(
            data: AppThemeData.light,
            child: StartNotice(
              title: kKeysUnreadable,
              line: keysUnreadableLine,
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('a phone warns before it names reinstalling as the way on', (
    tester,
  ) async {
    await show(tester);
    final said = keysUnreadableLine;
    final steps = [
      'Your keys may still be here',
      'open it again',
      'restart this phone',
      'Without a backup of every vault, don\'t reinstall Zafe',
      'that deletes the keys stored here',
      'reinstall Zafe and restore them',
    ].map(said.indexOf).toList();
    expect(steps, isNot(contains(-1)));
    expect(steps, [...steps]..sort());
    await tester.ensureVisible(find.text('Close'));
    await tester.pump();
    expect(tester.getRect(find.text('Close')).bottom, lessThanOrEqualTo(640));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a computer never tells anyone to reinstall', (tester) async {
    onLinux();
    await show(tester);
    expect(keysUnreadableLine, contains('restart this computer'));
    expect(keysUnreadableLine, contains('restore your backup on another'));
    expect(keysUnreadableLine, isNot(contains('reinstall')));
    offLinux();
  });
}
