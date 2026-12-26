import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/security/app_lock_gate.dart';
import 'package:zafe/src/core/security/device_auth.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/providers/device_lock_provider.dart';

import 'support/desktop.dart';
import 'support/fakes.dart';

class _LockedAtStart extends AppLockedNotifier {
  @override
  bool build() => true;
}

void main() {
  Future<void> open(WidgetTester tester, List<String> calls) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appLockedProvider.overrideWith(_LockedAtStart.new),
          deviceAuthProvider.overrideWithValue(
            DeviceAuth(FakeAuthenticator(calls)),
          ),
        ],
        child: const MaterialApp(
          home: AppTheme(
            data: AppThemeData.dark,
            child: AppLockGate(usesPassword: false, child: Text('VAULT')),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('asks at once when Zafe starts in front', (tester) async {
    final calls = <String>[];
    await open(tester, calls);
    expect(calls, ['unlock']);
  });

  testWidgets('started behind the phone\'s lock screen, asks once in front', (
    tester,
  ) async {
    final binding = tester.binding;
    void go(AppLifecycleState state) =>
        binding.handleAppLifecycleStateChanged(state);
    go(AppLifecycleState.inactive);
    go(AppLifecycleState.hidden);
    go(AppLifecycleState.paused);
    addTearDown(() => go(AppLifecycleState.resumed));
    final calls = <String>[];
    await open(tester, calls);
    binding.scheduleForcedFrame();
    await tester.pump(const Duration(milliseconds: 50));
    expect(calls, isEmpty);
    go(AppLifecycleState.hidden);
    go(AppLifecycleState.inactive);
    go(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 50));
    expect(calls, ['unlock']);
  });

  group('on a computer', () {
    setUpAll(mockBridge);

    Future<(ProviderContainer, void Function(Duration))> openDesk(
      WidgetTester tester,
    ) async {
      onLinux();
      SharedPreferences.setMockInitialValues({});
      var time = DateTime(2026, 12, 26);
      final c = ProviderContainer(
        overrides: vaultOverrides(
          items: const [],
          calls: [],
          vault: TwoVaultsState(),
        ),
      );
      addTearDown(c.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            home: const Text('Page'),
            builder: (_, child) => AppTheme(
              data: AppThemeData.light,
              child: AppLockGate(now: () => time, child: child!),
            ),
          ),
        ),
      );
      c.read(appLockedProvider.notifier).unlock();
      await tester.pump();
      return (c, (Duration d) => time = time.add(d));
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      offLinux();
    }

    Future<void> moveMouse(WidgetTester tester) async {
      await tester.sendEventToBinding(
        const PointerHoverEvent(
          position: Offset(200, 200),
          kind: PointerDeviceKind.mouse,
        ),
      );
      await tester.pump();
    }

    testWidgets('the first move after a long sleep locks it', (tester) async {
      final (c, wait) = await openDesk(tester);
      wait(const Duration(hours: 3));
      await moveMouse(tester);
      final isLocked = c.read(appLockedProvider);
      await close(tester);
      expect(isLocked, isTrue);
    });

    testWidgets('moves in time keep it open', (tester) async {
      final (c, wait) = await openDesk(tester);
      for (var i = 0; i < 3; i++) {
        wait(const Duration(seconds: 40));
        await moveMouse(tester);
      }
      final isLocked = c.read(appLockedProvider);
      await close(tester);
      expect(isLocked, isFalse);
    });

    testWidgets('a long fingerprint prompt that passed counts as being here', (
      tester,
    ) async {
      final (c, wait) = await openDesk(tester);
      final answer = Completer<void>();
      final asked = DeviceAuth(
        FakeAuthenticator([], hold: answer),
      ).unlock(required: true, reason: 'Send');
      await tester.pump();
      wait(const Duration(hours: 1));
      answer.complete();
      expect(await asked, UnlockOutcome.unlocked);
      await moveMouse(tester);
      final isLocked = c.read(appLockedProvider);
      await close(tester);
      expect(isLocked, isFalse);
    });

    testWidgets('it locks when the computer goes to sleep', (tester) async {
      final (c, _) = await openDesk(tester);
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'xyz.zafe/power',
        const StandardMethodCodec().encodeMethodCall(const MethodCall('sleep')),
        (_) {},
      );
      await tester.pump();
      final isLocked = c.read(appLockedProvider);
      await close(tester);
      expect(isLocked, isTrue);
    });
  });
}
