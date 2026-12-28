import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:zafe/src/desktop/desktop_page.dart';

import '../../test/support/desktop.dart';
import '../../test/support/fakes.dart';
import 'desktop_render_test.dart' show loadDesktopFonts;

class DeskShot {
  const DeskShot(
    this.name,
    this.overrides, {
    this.path = '/home',
    this.extra,
    this.act,
  });

  final Object? extra;

  final String name;
  final List<Override> Function() overrides;
  final String path;
  final Future<void> Function(WidgetTester tester)? act;
}

const deskSizes = {
  '940': (Size(940, 560), 1.0),
  '1280': (Size(1280, 800), 1.0),
  '1480': (Size(1480, 900), 1.0),
  '940x2': (Size(940, 560), 2.0),
};

Future<void> shootDesk(
  WidgetTester tester,
  String flow,
  List<DeskShot> shots,
) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  debugDisableShadows = false;
  mockBridge();
  emptyPreferences();
  await tester.runAsync(loadDesktopFonts);
  addTearDown(tester.view.reset);
  final env = Platform.environment;
  final out = Directory('${env['DESK_OUT'] ?? 'build/desk'}/$flow')
    ..createSync(recursive: true);
  final only = _split(env['DESK_ONLY']);
  final sizes = _split(env['DESK_SIZES']) ?? [...deskSizes.keys];
  final themes = _split(env['DESK_THEMES']) ?? ['dark', 'light'];
  final problems = <String>[];
  for (final shot in shots) {
    if (only != null && !only.any(shot.name.startsWith)) continue;
    for (final size in sizes) {
      for (final theme in themes) {
        final id = '${shot.name}-$size-$theme';
        final previous = FlutterError.onError;
        FlutterError.onError = (e) =>
            problems.add('$id: ${e.exceptionAsString().split('\n').first}');
        final (window, scale) = deskSizes[size]!;
        try {
          await pumpDesk(
            tester,
            overrides: shot.overrides(),
            path: shot.path,
            extra: shot.extra,
            size: window,
            textScale: scale,
            dark: theme == 'dark',
          );
          await shot.act?.call(tester);
          await settleDesk(tester);
          for (final fallback in [DeskSubPage, DeskLegacyPage]) {
            if (find.byType(fallback).evaluate().isNotEmpty) {
              problems.add('$id: phone layout ($fallback)');
            }
          }
        } catch (e) {
          problems.add('$id: ${'$e'.split('\n').first}');
        }
        final render = deskBoundary.currentContext?.findRenderObject();
        if (render is! RenderRepaintBoundary) {
          FlutterError.onError = previous;
          continue;
        }
        final png = await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 40));
          final image = await render.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          return bytes!.buffer.asUint8List();
        });
        File('${out.path}/$id.png').writeAsBytesSync(png!);
        await tester.pumpWidget(const SizedBox.shrink());
        FlutterError.onError = previous;
      }
    }
  }
  await tester.pump(const Duration(minutes: 2));
  debugDisableShadows = true;
  debugDefaultTargetPlatformOverride = null;
  expect(problems, isEmpty, reason: problems.join('\n'));
}

List<String>? _split(String? list) =>
    list == null || list.isEmpty ? null : list.split(',');

Future<void> pressSeen(WidgetTester tester, String label) async {
  final rest = find.text('See the rest');
  for (var i = 0; i < 30 && rest.evaluate().isNotEmpty; i++) {
    await tester.tap(rest);
    await settleDesk(tester);
  }
  await tester.ensureVisible(find.text(label).last);
  await settleDesk(tester);
  await tester.tap(find.text(label).last);
  await settleDesk(tester);
}
