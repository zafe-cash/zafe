import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/config/docs_links.dart';
import 'package:zafe/src/core/storage/old_vault.dart';
import 'package:zafe/src/core/storage/stored_invite.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/backup/restore_screen.dart';
import 'package:zafe/src/features/onboarding/join_vault_screen.dart';
import 'package:zafe/src/rust/frb_generated.dart';

import 'support/fakes.dart';

final _oldBackup =
    'zafe-backup-v1:${base64Url.encode([...ascii.encode('ZAFEBAK'), 3, ...List.filled(76, 0)])}';

Widget _app(Widget home) => ProviderScope(
  child: MaterialApp(
    builder: (context, child) =>
        AppTheme(data: AppThemeData.dark, child: child!),
    home: home,
  ),
);

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    RustLib.initMock(api: FakeApi());
  });

  void phone(WidgetTester tester) {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(400 * 3, 1200 * 3);
    addTearDown(tester.view.reset);
  }

  test('codes of the old app get a sentence, new ones do not', () {
    for (final text in [
      'zafe-invite-v3:00ff',
      'Join us: zafe://join?invite=zafe-invite-v2:00ff',
      'https://zafe.cash/join#zafe-invite-v3:00ff',
    ]) {
      expect(oldCodeMessage(text), kOldInviteMessage, reason: text);
    }
    for (final text in ['zafe-seat-v1:00', 'code zafe-recover-v1:00']) {
      expect(oldCodeMessage(text), kOldSeatCodeMessage, reason: text);
    }
    for (final text in ['zafe-invite-v5:00', 'zafe-join-v2:00', 'hello']) {
      expect(oldCodeMessage(text), isNull, reason: text);
    }
  });

  test('a stored invite names its vault, link or not, and an old one none', () {
    for (final text in [
      'zafe-invite-v5:00ff',
      'cash.zafe.app://invite?invite=zafe-invite-v5:00ff',
      'https://zafe.cash/invite#zafe-invite-v5:00ff',
      'zafe-join-v2:00ff',
    ]) {
      expect(nameInInvite(text, linkHost: 'zafe.cash'), 'Grants', reason: text);
    }
    for (final text in [null, '', 'https://zafe.cash/join#zafe-invite-v3:00']) {
      expect(nameInInvite(text, linkHost: 'zafe.cash'), isNull, reason: text);
    }
  });

  testWidgets('an invite of the old app can\'t be joined and says why', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(_app(const JoinVaultScreen()));
    await tester.enterText(
      find.byType(EditableText).first,
      'https://zafe.cash/join#zafe-invite-v3:00ff',
    );
    await tester.pump();
    expect(find.text(kOldInviteMessage), findsOneWidget);
    expect(find.text('Your name'), findsNothing);
  });

  testWidgets('a backup of the old app says where it opens', (tester) async {
    phone(tester);
    await tester.pumpWidget(_app(const RestoreScreen()));
    await tester.enterText(find.byType(EditableText).first, _oldBackup);
    await tester.pump();
    expect(find.text(kOldBackupMessage), findsOneWidget);
  });

  testWidgets('someone whose vault is in the old app finds the guide', (
    tester,
  ) async {
    phone(tester);
    final opened = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/url_launcher'),
      (call) async {
        opened.add((call.arguments as Map)['url']);
        return true;
      },
    );
    await tester.pumpWidget(_app(const RestoreScreen()));
    await tester.tap(find.text('My vault is in the old app'));
    await tester.pump();
    expect(opened, [kDocsOldVaultsUrl]);
  });
}
