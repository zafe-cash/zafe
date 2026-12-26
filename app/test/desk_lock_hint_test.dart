import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/platform/desktop_window.dart';
import 'package:zafe/src/core/storage/vault_summaries.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/desktop/desktop_lock.dart';
import 'package:zafe/src/providers/lock_hint_provider.dart';

import 'support/stored_phone.dart';

void main() {
  late StoredPhone computer;
  setUpAll(() async => computer = await StoredPhone.start());
  tearDownAll(() => computer.dispose());

  Future<void> look(WidgetTester tester, {required int waiting}) async {
    await tester.runAsync(
      () => VaultSummaries.write(newVaultId, actionable: waiting),
    );
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  testWidgets(
    'the lock says only that something waits, and can be told not to',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      Future<void> show() => tester.pumpWidget(
        MaterialApp(
          home: AppTheme(
            data: AppThemeData.light,
            child: const DeskLockScreen(),
          ),
        ),
      );
      await show();
      await look(tester, waiting: 0);
      expect(find.text(kNeedsYouNow), findsNothing);
      await look(tester, waiting: 3);
      expect(find.text(kNeedsYouNow), findsOneWidget);
      expect(find.textContaining(RegExp(r'\d')), findsNothing);
      SharedPreferences.setMockInitialValues({kLockHintKey: false});
      await look(tester, waiting: 3);
      expect(find.text(kNeedsYouNow), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('closing says what stops on this computer', () {
    expect(quitBody(canSign: true), contains('send or cancel'));
    expect(quitBody(canSign: false), isNot(contains('send or cancel')));
    expect(quitBody(canSign: false), contains('Your phone still can.'));
  });
}
