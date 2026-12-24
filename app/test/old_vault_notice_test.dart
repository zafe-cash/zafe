import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/backup/backup_prompt_screen.dart';
import 'package:zafe/src/features/old_vault/old_vault_notice.dart';
import 'package:zafe/src/features/old_vault/old_vault_words.dart';
import 'package:zafe/src/features/settings/settings_screen.dart';
import 'package:zafe/src/notifications/notification_primer.dart';
import 'package:zafe/src/notifications/vault_updates.dart';
import 'package:zafe/src/notifications/vault_watch.dart' show tellAboutOldVault;
import 'package:zafe/src/providers/device_lock_provider.dart';
import 'package:zafe/src/providers/relay_move_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/providers/vault_relay.dart';
import 'package:zafe/src/rust/api/vault.dart' show Balance, VaultSummary;

class _Vault extends VaultNotifier {
  @override
  VaultState build() => _holding('aa', 5000000);

  void open(String id, {int zat = 5000000}) => state = _holding(id, zat);

  static VaultState _holding(String id, int zat) => VaultState(
    activeId: id,
    balances: {
      id: Balance(
        lockedZat: BigInt.zero,
        totalZat: BigInt.from(zat),
        spendableZat: BigInt.from(zat),
        incomingPendingZat: BigInt.zero,
        changePendingZat: BigInt.zero,
        height: 100,
      ),
    },
  );
}

class _ReadyVault extends VaultNotifier {
  @override
  VaultState build() => const _Ready();
}

class _Ready extends VaultState {
  const _Ready() : super(activeId: 'aa');

  @override
  VaultSummary? get summary => const VaultSummary(
    vaultId: 'aa',
    name: 'Ops fund',
    network: 'test',
    address: 'u1',
    threshold: 2,
    members: ['a', 'b', 'c'],
    birthdayHeight: 2,
  );
}

class _NoMove extends RelayMoveNotifier {
  @override
  RelayMoveView build() => const RelayMoveView();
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
    expect(oldVaultTitle(null), 'Move your money out now');
    expect(
      oldVaultTitle('1 March 2099'),
      'Move your money out by 1 March 2099',
    );
    expect(
      oldVaultNotificationTitle('1 March 2099'),
      'move your money out by 1 March 2099',
    );
  });

  test('hiding lasts a week at most and a date set later ends it', () async {
    final file = File('${support.path}/hide/old_vault_hidden.txt');
    final at = DateTime.utc(2026, 12, 25, 9);
    Future<Duration> left(Duration after, {String? end}) =>
        OldVaultSnooze.leftIn(file, now: at.add(after), end: end);
    expect(await left(Duration.zero), Duration.zero);
    await OldVaultSnooze.startIn(file, now: at);
    expect(await left(Duration.zero), const Duration(days: 7));
    expect(await left(const Duration(days: 6)), const Duration(days: 1));
    expect(await left(const Duration(days: 7)), Duration.zero);
    expect(await left(const Duration(days: -1)), Duration.zero);
    expect(
      await left(const Duration(days: 1), end: '1 March 2099'),
      Duration.zero,
    );
  });

  test('a vault with money is told once, and only when it can hear', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final shown = <VaultUpdate>[];
    var enabled = false;
    Future<void> check(String id, BigInt? zat) => tellAboutOldVault(
      prefs: prefs,
      vaultId: id,
      vaultName: 'Ops fund',
      balanceZat: zat,
      enabled: () async => enabled,
      show: (u) async => shown.add(u),
    );
    final money = BigInt.from(5000000);
    await check('aa', money);
    expect(shown, isEmpty);
    enabled = true;
    await check('aa', null);
    await check('aa', BigInt.zero);
    await check('aa', kOldVaultLeftoverZat);
    expect(shown, isEmpty);
    await check('aa', money);
    await check('aa', money);
    expect(shown.single.title, 'Ops fund: move your money out now');
    expect(shown.single.proposalId, kOldVaultPayload);
    await check('bb', money);
    expect(shown, hasLength(2));
  });

  testWidgets('the card leads to a payment, hides per vault, and leaves an '
      'empty vault alone', (tester) async {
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
        GoRoute(
          path: '/send',
          builder: (_, _) => const Scaffold(body: Text('Payment stand-in')),
        ),
      ],
    );
    addTearDown(router.dispose);
    final container = ProviderContainer(
      overrides: [vaultProvider.overrideWith(_Vault.new)],
    );
    addTearDown(container.dispose);
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(done(), isTrue);
    }

    bool shows(Finder f) => f.evaluate().isNotEmpty;
    final title = find.text(oldVaultTitle(null));
    final page = find.byType(OldVaultNoticeScreen);
    bool settled() =>
        container.read(oldVaultAlarmProvider) is AsyncData<bool> &&
        !container.read(oldVaultAlarmProvider).isLoading;
    final vaults = container.read(vaultProvider.notifier) as _Vault;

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
    await until(() => shows(title));
    await tester.tap(find.text(kOldVaultMove));
    await until(() => shows(find.text('Payment stand-in')));
    router.pop();
    await until(() => !shows(find.text('Payment stand-in')));

    await tester.tap(title);
    await until(() => shows(find.text(kOldVaultLater)));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text(kOldVaultLater));
    await until(() => !shows(page) && settled() && !shows(title));

    vaults.open('bb');
    await until(() => shows(title));
    vaults.open('aa');
    await until(() => settled() && !shows(title));

    vaults.open('bb', zat: 900);
    await until(() => settled() && !shows(title));
    vaults.open('bb');
    await until(() => shows(title));

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Settings keeps a way back to the page while it is hidden',
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.linux,
    }),
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = defaultTargetPlatform == TargetPlatform.linux
          ? const Size(1280, 1600)
          : const Size(390, 1600);
      addTearDown(tester.view.reset);
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const SettingsScreen()),
          GoRoute(
            path: kOldVaultPath,
            builder: (_, _) => const Scaffold(body: Text('Notice stand-in')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            vaultProvider.overrideWith(_ReadyVault.new),
            relayMoveProvider.overrideWith(_NoMove.new),
            activeVaultRelayProvider.overrideWithValue(null),
            oldVaultFundedProvider.overrideWith((ref) async => true),
            backupStatusProvider.overrideWith((ref) async => true),
            notificationsEnabledProvider.overrideWith((ref) async => true),
            hasScreenLockProvider.overrideWith((ref) async => true),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            builder: (_, child) =>
                AppTheme(data: AppThemeData.light, child: child!),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text(oldVaultRow(empty: false)));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Notice stand-in'), findsOneWidget);
    },
  );
}
