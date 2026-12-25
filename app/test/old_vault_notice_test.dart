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

  test(
    'money left in a vault is told again a month later, not sooner',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final start = DateTime.utc(2026, 12, 25, 9);
      final money = BigInt.from(5000000);
      final shown = <String>[];
      var enabled = true;
      var hidden = Duration.zero;
      Future<int> check(int day, {String id = 'aa', BigInt? zat}) async {
        final before = shown.length;
        await tellAboutOldVault(
          prefs: prefs,
          vaultId: id,
          vaultName: id,
          balanceZat: zat ?? money,
          now: start.add(Duration(days: day)),
          hidden: () async => hidden,
          enabled: () async => enabled,
          show: (u) async {
            expect(u.proposalId, kOldVaultPayload);
            shown.add(u.title);
          },
        );
        return shown.length - before;
      }

      enabled = false;
      expect(await check(0), 0);
      enabled = true;
      expect(await check(0, zat: BigInt.zero), 0);
      expect(await check(0, zat: kOldVaultLeftoverZat), 0);
      expect(await check(0), 1);
      expect(shown, ['aa: move your money out now']);
      expect(await check(0), 0);
      expect(await check(29), 0);
      expect(
        await check(3, id: 'bb'),
        1,
        reason: 'each vault has its own month',
      );
      expect(await check(30, id: 'bb'), 0);
      hidden = const Duration(days: 2);
      expect(await check(30), 0, reason: 'hidden for a week');
      hidden = Duration.zero;
      expect(await check(32), 1);
      expect(await check(61), 0);
      expect(await check(62, zat: BigInt.zero), 0, reason: 'emptied');
      expect(await check(62), 1);
      await OldVaultReminder.rest(
        prefs,
        'aa',
        now: start.add(const Duration(days: 90)),
      );
      expect(await check(92), 0, reason: 'its page was opened on day 90');
      expect(await check(119), 0);
      expect(await check(120), 1);
      expect(
        OldVaultReminder.due(
          prefs,
          'aa',
          now: start.add(const Duration(days: 121)),
          end: '1 March 2099',
        ),
        isTrue,
        reason: 'a date set later is told at once',
      );
    },
  );

  testWidgets('opening the page counts as told, for that vault only', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vaultProvider.overrideWith(_Vault.new),
          oldVaultAlarmProvider.overrideWith((ref) async => true),
        ],
        child: MaterialApp(
          builder: (_, child) =>
              AppTheme(data: AppThemeData.light, child: child!),
          home: const OldVaultNoticeScreen(),
        ),
      ),
    );
    await tester.pump();
    final now = DateTime.now();
    expect(OldVaultReminder.due(prefs, 'aa', now: now), isFalse);
    expect(OldVaultReminder.due(prefs, 'bb', now: now), isTrue);
  });

  testWidgets('a linked computer is sent to the phone for Send all', (
    tester,
  ) async {
    for (final canSign in [true, false]) {
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) =>
              AppTheme(data: AppThemeData.light, child: child!),
          home: Scaffold(
            body: SingleChildScrollView(
              child: OldVaultNoticeBody(canSign: canSign),
            ),
          ),
        ),
      );
      expect(find.textContaining('Send all'), findsNWidgets(2));
      expect(
        find.textContaining('Send all on your phone'),
        canSign ? findsNothing : findsNWidgets(2),
      );
    }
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
