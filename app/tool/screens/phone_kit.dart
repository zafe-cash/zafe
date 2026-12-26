import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/theme/app_theme.dart';

import '../../test/support/fakes.dart';
import 'ui3_kit.dart' as kit;

Future<void> shootPhone(
  WidgetTester tester,
  String flow,
  Map<
    String,
    (List<Override> Function(), Widget, Future<void> Function(WidgetTester)?)
  >
  shots,
) async {
  mockBridge();
  await tester.runAsync(kit.loadFonts);
  addTearDown(tester.view.reset);
  final root = Platform.environment['DESK_OUT'] ?? 'build/desk';
  final out = Directory('$root/$flow')..createSync(recursive: true);
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = kit.smallPhone * 2;
  for (final MapEntry(key: name, value: (overrides, page, act))
      in shots.entries) {
    for (final scale in [1.0, 2.0]) {
      for (final (theme, data) in [
        ('dark', AppThemeData.dark),
        ('light', AppThemeData.light),
      ]) {
        final boundary = GlobalKey();
        final router = GoRouter(
          routes: [GoRoute(path: '/', builder: (_, _) => page)],
        );
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: overrides(),
            child: MaterialApp.router(
              debugShowCheckedModeBanner: false,
              routerConfig: router,
              builder: (context, child) => RepaintBoundary(
                key: boundary,
                child: AppTheme(
                  data: data,
                  child: MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      textScaler: TextScaler.linear(scale),
                      disableAnimations: true,
                    ),
                    child: child!,
                  ),
                ),
              ),
            ),
          ),
        );
        await kit.settle(tester);
        await act?.call(tester);
        await kit.settle(tester, 3);
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final png = await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          return bytes!.buffer.asUint8List();
        });
        File(
          '${out.path}/$name-360x${scale.toInt()}-$theme.png',
        ).writeAsBytesSync(png!);
        await tester.pumpWidget(const SizedBox.shrink());
        router.dispose();
      }
    }
  }
}
