import 'package:file_picker/file_picker.dart' show FilePickerPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/clipboard_countdown.dart';
import 'package:zafe/src/features/backup/restore_screen.dart';

import 'support/csv.dart' show NoPicker;
import 'support/desktop.dart' show offLinux, onLinux;

void _clipboard(WidgetTester tester, String? text) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async => call.method == 'Clipboard.getData'
        ? (text == null ? null : {'text': text})
        : null,
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
}

Widget _app(Widget home) => ProviderScope(
  child: MaterialApp(
    builder: (context, child) =>
        AppTheme(data: AppThemeData.dark, child: child!),
    home: home,
  ),
);

void main() {
  testWidgets('Paste with an empty clipboard says so (it used to do nothing)', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(400 * 3, 900 * 3);
    addTearDown(tester.view.reset);
    _clipboard(tester, null);
    await tester.pumpWidget(_app(const RestoreScreen()));
    await tester.tap(find.text('Paste'));
    await tester.pump();
    expect(
      find.text(
        'Nothing on the clipboard. Copy the backup text again, or choose the file.',
      ),
      findsOneWidget,
    );
  });

  for (final onComputer in [false, true]) {
    testWidgets('a backup file that can\'t open says so on a '
        '${onComputer ? 'computer' : 'phone'}', (tester) async {
      FilePickerPlatform.instance = NoPicker();
      if (onComputer) onLinux();
      try {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = onComputer
            ? const Size(1200, 780)
            : const Size(400, 900);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(_app(const RestoreScreen()));
        await tester.tap(find.text('Choose backup file'));
        await tester.pump();
        expect(find.textContaining('Couldn\'t open the file'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      } finally {
        offLinux();
      }
    });
  }

  testWidgets('Paste keeps text that is not a backup out of the field', (
    tester,
  ) async {
    _clipboard(tester, 'my bank password');
    final pasted = await pastedBackupText();
    expect(pasted.text, isNull);
    expect(pasted.problem, startsWith("That isn't backup text"));
  });

  testWidgets('Paste takes backup text, trimmed', (tester) async {
    _clipboard(tester, '  zafe-backup-v1:WkFGRUJBSw  \n');
    final pasted = await pastedBackupText();
    expect(pasted.text, 'zafe-backup-v1:WkFGRUJBSw');
    expect(pasted.problem, isNull);
  });

  testWidgets('the countdown shows the seconds left, then that it is gone', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        ClipboardCountdown(
          copiedAt: DateTime.now().subtract(const Duration(seconds: 18)),
        ),
      ),
    );
    expect(find.text('Clears in 42 s if Zafe is open'), findsOneWidget);
    await tester.pumpWidget(
      _app(
        ClipboardCountdown(
          copiedAt: DateTime.now().subtract(const Duration(seconds: 61)),
        ),
      ),
    );
    expect(find.text('No longer on the clipboard'), findsOneWidget);
  });
}
