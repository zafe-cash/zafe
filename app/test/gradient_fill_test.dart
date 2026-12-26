import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/desktop/gradient_fill.dart';

Future<List<int>> pixels(void Function(Canvas) draw) async {
  final recorder = ui.PictureRecorder();
  draw(Canvas(recorder));
  final image = await recorder.endRecording().toImage(1200, 780);
  final bytes = await image.toByteData();
  return bytes!.buffer.asUint8List();
}

void main() {
  test('desktop gradients never use the engine path that breaks without a '
      'graphics driver', () {
    final direct = [
      for (final file in Directory('lib/src/desktop').listSync(recursive: true))
        if (file is File &&
            !file.path.endsWith('gradient_fill.dart') &&
            !file.path.endsWith('keeper.dart'))
          if (RegExp(
            r'gradient:\s|\.\.shader\s*=',
          ).hasMatch(file.readAsStringSync()))
            file.path,
    ];
    expect(direct, isEmpty);
  });

  for (final (name, gradient) in <(String, Gradient)>[
    (
      'horizontal',
      const LinearGradient(
        stops: [0.36, 0.51, 0.58],
        colors: [Color(0x00F0F4F4), Color(0xE6F0F4F4), Color(0xFFF0F4F4)],
      ),
    ),
    (
      'diagonal',
      const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: [0, 0.55, 1],
        colors: [Color(0xFF0B4F49), Color(0xFF106B60), Color(0xFF0A3B37)],
      ),
    ),
    (
      'radial',
      const RadialGradient(
        center: Alignment(0, -0.2),
        radius: 0.8,
        colors: [Color(0xFFF4B728), Color(0xFFF0F4F4)],
      ),
    ),
  ]) {
    testWidgets('a $name gradient looks as it always did', (tester) async {
      const rect = Rect.fromLTWH(30, 20, 1140, 720);
      await tester.runAsync(() async {
        final plain = await pixels(
          (c) =>
              c.drawRect(rect, Paint()..shader = gradient.createShader(rect)),
        );
        final ours = await pixels((c) => paintGradient(c, rect, gradient));
        var worst = 0;
        for (var i = 0; i < plain.length; i++) {
          final off = (plain[i] - ours[i]).abs();
          if (off > worst) worst = off;
        }
        expect(worst, lessThanOrEqualTo(2));
      });
    });
  }
}
