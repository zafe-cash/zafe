import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/security/app_lock_gate.dart';
import 'package:zafe/src/core/security/device_auth.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/providers/device_lock_provider.dart';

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
}
