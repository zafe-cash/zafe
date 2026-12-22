import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/providers/proposals_provider.dart';

import 'bonsai_ui_parts.dart';
import 'bonsai_ui_payment.dart';
import 'bonsai_ui_policy.dart';
import 'bonsai_ui_signers.dart';

Future<void> _loadFonts() async {
  final families = <String, List<String>>{
    'DM Sans': ['Regular', 'Medium', 'SemiBold'],
    'JetBrains Mono': ['Regular', 'Medium'],
    'Space Grotesk': ['Medium', 'SemiBold'],
  };
  for (final MapEntry(key: family, value: weights) in families.entries) {
    final loader = FontLoader(family);
    final file = family.replaceAll(' ', '');
    for (final w in weights) {
      final bytes = File('assets/fonts/$file-$w.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }
}

void main() {
  testWidgets('render bonsai ui', (tester) async {
    await tester.runAsync(_loadFonts);
    final env = Platform.environment;
    final out = Directory(env['SCREEN_PREVIEW_OUT'] ?? 'build/screen_preview');
    final only = (env['ONLY'] ?? '').split(',').where((s) => s.isNotEmpty);
    final matrix = env['MATRIX'] == '1';
    final sizes = matrix
        ? const [(Size(360, 640), 1.0), (Size(360, 640), 2.0)]
        : const [(Size(390, 844), 1.0)];
    const themes = [('dark', AppThemeData.dark), ('light', AppThemeData.light)];
    addTearDown(tester.view.reset);
    final overflows = <String>[];

    for (final shot in [...policyShots, ...paymentShots, ...signerShots]) {
      final id = '${shot.flow}/${shot.name}';
      if (only.isNotEmpty && !only.any(id.contains)) continue;
      if (matrix && shot.flow == 'discarded') continue;
      for (final (size, scale) in sizes) {
        tester.view.devicePixelRatio = 3;
        tester.view.physicalSize = size * 3;
        for (final (theme, data) in themes) {
          final boundary = GlobalKey();
          await tester.pumpWidget(const SizedBox());
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                proposalReviewProvider.overrideWith((ref, id) async => review),
              ],
              child: RepaintBoundary(
                key: boundary,
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  scrollBehavior: const MaterialScrollBehavior().copyWith(
                    scrollbars: false,
                  ),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(scale)),
                    child: AppTheme(data: data, child: child!),
                  ),
                  home: shot.build(),
                ),
              ),
            ),
          );
          Future<void> settle() async {
            for (var i = 0; i < 12; i++) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 50)),
              );
              await tester.pump(const Duration(milliseconds: 300));
            }
          }

          await settle();
          if (shot.act case final act?) {
            await act(tester);
            await settle();
          }
          final tag = matrix
              ? '_${size.width.toInt()}x${size.height.toInt()}_${scale == 1.0 ? '1x' : '2x'}'
              : '';
          Object? error;
          while ((error = tester.takeException()) != null) {
            overflows.add('$id$tag $theme: ${'$error'.split('\n').first}');
          }
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final bytes = await tester.runAsync(() async {
            final image = await render.toImage(pixelRatio: 3);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            return data!.buffer.asUint8List();
          });
          final file = matrix
              ? File('${out.path}/${shot.flow}_${shot.name}${tag}_$theme.png')
              : File('${out.path}/${shot.flow}/${shot.name}_$theme.png');
          file.parent.createSync(recursive: true);
          file.writeAsBytesSync(bytes!);
          stdout.writeln(file.path);
        }
      }
    }
    for (final o in overflows) {
      stdout.writeln('OVERFLOW $o');
    }
    expect(overflows, isEmpty);
  });
}
