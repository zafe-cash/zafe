import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/app.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/theme/material_theme.dart';

const smallDesk = Size(940, 560);

final deskBoundary = GlobalKey();

Future<GoRouter> pumpDesk(
  WidgetTester tester, {
  required List<Override> overrides,
  String path = '/home',
  Object? extra,
  Size size = smallDesk,
  double textScale = 1,
  bool dark = true,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  final container = ProviderContainer(overrides: overrides);
  addTearDown(container.dispose);
  final router = container.read(appRouterProvider);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: RepaintBoundary(
        key: deskBoundary,
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          theme: dark ? buildMaterialDarkTheme() : buildMaterialLightTheme(),
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: true,
              textScaler: TextScaler.linear(textScale),
            ),
            child: AppTheme(
              data: dark ? AppThemeData.dark : AppThemeData.light,
              child: child!,
            ),
          ),
        ),
      ),
    ),
  );
  await settleDesk(tester);
  if (path != '/home') {
    router.push(path, extra: extra);
    await settleDesk(tester);
  }
  return router;
}

Future<void> settleDesk(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void onLinux() {
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
}

void offLinux() => debugDefaultTargetPlatformOverride = null;

ProviderContainer containerOf(WidgetTester tester) => ProviderScope.containerOf(
  tester.element(find.byType(RepaintBoundary).first),
);
