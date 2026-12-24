import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/old_vault/old_vault_notice.dart';
import 'package:zafe/src/features/old_vault/old_vault_words.dart';
import 'package:zafe/src/providers/vault_provider.dart';

class _Vault extends VaultNotifier {
  @override
  VaultState build() => const VaultState(activeId: 'aa');

  void open(String id) => state = VaultState(activeId: id);
}

void main() {
  late Directory support;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    support = Directory.systemTemp.createTempSync('zafe_old_vault');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => support.path,
        );
  });

  tearDownAll(() => support.deleteSync(recursive: true));

  test('the words work without a date and name it once there is one', () {
    expect(oldVaultCardBody(null), contains('Your money is safe'));
    expect(oldVaultMoveBody(null), contains('There is no date yet.'));
    expect(oldVaultMoveTitle(null), 'Plan to move it out');
    const end = '1 March 2099';
    expect(oldVaultCardBody(end), contains('by $end.'));
    expect(oldVaultMoveTitle(end), 'Move it out by $end');
    expect(oldVaultMoveBody(end), isNot(contains('no date')));
  });

  test('a date set later shows the notice again', () async {
    final file = File('${support.path}/seen/old_vault_seen.txt');
    expect(await OldVaultSeen.readFrom(file), isFalse);
    await OldVaultSeen.writeTo(file);
    expect(await OldVaultSeen.readFrom(file), isTrue);
    expect(await OldVaultSeen.readFrom(file, end: '1 March 2099'), isFalse);
    await OldVaultSeen.writeTo(file, end: '1 March 2099');
    expect(await OldVaultSeen.readFrom(file, end: '1 March 2099'), isTrue);
  });

  testWidgets('Got it hides the card for this vault only', (tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: OldVaultCard()),
        ),
        GoRoute(
          path: kOldVaultPath,
          builder: (_, _) => const OldVaultNoticeScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);
    final container = ProviderContainer(
      overrides: [vaultProvider.overrideWith(_Vault.new)],
    );
    addTearDown(container.dispose);
    Future<void> settle() async {
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router,
          builder: (_, child) =>
              AppTheme(data: AppThemeData.light, child: child!),
        ),
      ),
    );
    await settle();
    await tester.tap(find.text(kOldVaultTitle));
    await settle();
    expect(find.byType(OldVaultNoticeScreen), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await settle();
    expect(find.byType(OldVaultNoticeScreen), findsNothing);
    expect(find.text(kOldVaultTitle), findsNothing);

    (container.read(vaultProvider.notifier) as _Vault).open('bb');
    await settle();
    expect(find.text(kOldVaultTitle), findsOneWidget);
    (container.read(vaultProvider.notifier) as _Vault).open('aa');
    await settle();
    expect(find.text(kOldVaultTitle), findsNothing);
  });
}
