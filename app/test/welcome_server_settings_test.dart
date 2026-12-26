import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:zafe/src/core/config/endpoints.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/onboarding/welcome_screen.dart';
import 'package:zafe/src/providers/endpoints_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';

import 'support/desktop.dart';
import 'support/fonts.dart';

class _Endpoints extends EndpointsNotifier {
  _Endpoints(this.endpoints);
  final ZafeEndpoints endpoints;

  @override
  ZafeEndpoints build() => endpoints;
}

class _Vault extends VaultNotifier {
  @override
  VaultState build() => const VaultState();
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('the Zcash server opens from the welcome screen', (tester) async {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(600 * 3, 900 * 3);
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const WelcomeScreen()),
        GoRoute(
          path: '/zcash-server',
          builder: (_, _) => const Text('zcash server page'),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [vaultProvider.overrideWith(_Vault.new)],
        child: MaterialApp.router(
          routerConfig: router,
          builder: (context, child) =>
              AppTheme(data: AppThemeData.light, child: child!),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('No relay set'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Zcash server'));
    await tester.pumpAndSettle();
    expect(find.text('zcash server page'), findsOneWidget);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('all three ways in show on a small phone at $scale', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [vaultProvider.overrideWith(_Vault.new)],
          child: MaterialApp(
            home: const WelcomeScreen(),
            builder: (context, child) =>
                AppTheme(data: AppThemeData.light, child: child!),
          ),
        ),
      );
      await tester.pump();
      for (final way in [
        'Create a vault',
        'Join with an invite',
        'Get back into a vault',
      ]) {
        expect(find.text(way).hitTestable(), findsOneWidget, reason: way);
        expect(
          tester.getRect(find.text(way)).bottom,
          lessThanOrEqualTo(640),
          reason: way,
        );
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });
  }

  testWidgets('already in a vault opens the restore screen', (tester) async {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(600 * 3, 900 * 3);
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const WelcomeScreen()),
        GoRoute(
          path: '/restore',
          builder: (_, _) => const Text('restore page'),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          endpointsProvider.overrideWith(
            () => _Endpoints(
              const ZafeEndpoints(
                relayUrl: 'https://relay.example.org',
                lightwalletdUrl: 'https://testnet.zec.rocks:443',
              ),
            ),
          ),
          vaultProvider.overrideWith(_Vault.new),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          builder: (context, child) =>
              AppTheme(data: AppThemeData.light, child: child!),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Restore from backup'), findsNothing);

    await tester.tap(find.text('Get back into a vault'));
    await tester.pumpAndSettle();
    expect(find.text('restore page'), findsOneWidget);
  });

  testWidgets('the computer\'s first page links to a phone in one click', (
    tester,
  ) async {
    onLinux();
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final size in [const Size(1200, 780), smallDesk]) {
      tester.view.physicalSize = size;
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const WelcomeScreen()),
          GoRoute(path: '/link', builder: (_, _) => const Text('link page')),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [vaultProvider.overrideWith(_Vault.new)],
          child: MaterialApp.router(
            routerConfig: router,
            builder: (context, child) =>
                AppTheme(data: AppThemeData.light, child: child!),
          ),
        ),
      );
      await settleDesk(tester);
      expect(find.text('Get back into a vault').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Link to my phone'));
      await settleDesk(tester);
      expect(find.text('link page'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    }
    offLinux();
  });
}
