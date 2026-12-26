import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/scan_qr.dart';
import 'package:zafe/src/desktop/desktop_kit.dart' show DeskQrCard;
import 'package:zafe/src/features/receive/receive_screen.dart';
import 'package:zafe/src/providers/vault_address_provider.dart';

import 'support/fakes.dart';

const _longest =
    'turegtest1r9mkaft588f84h32nk44szqaa7vvsl4m3ywnn6hw8fnylca6j738560q88l4s5ucwzus2rd65vk2nwqm85qkjy2e';

class _Address extends VaultAddressNotifier {
  @override
  AsyncValue<String?> build() => const AsyncData(_longest);
}

typedef _Pixels = ({ui.Image image, int Function(double x, double y) luma});

Future<_Pixels> _render(WidgetTester tester, Finder finder, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.ancestor(of: finder, matching: find.byType(RepaintBoundary)).first,
  );
  final box = tester.getRect(finder);
  final origin = boundary.localToGlobal(Offset.zero);
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = (await image.toByteData())!;
    final out = Platform.environment['QR_OUT'];
    if (out != null) {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    }
    int luma(double x, double y) {
      final px = (box.left - origin.dx + x).floor();
      final py = (box.top - origin.dy + y).floor();
      final i = (py * image.width + px) * 4;
      return (bytes.getUint8(i) * 77 +
              bytes.getUint8(i + 1) * 150 +
              bytes.getUint8(i + 2) * 29) >>
          8;
    }

    return (image: image, luma: luma);
  }))!;
}

Future<void> _expectReadable(
  WidgetTester tester, {
  required String data,
  required int level,
  required String name,
}) async {
  final view = find.byType(PrettyQrView);
  final side = tester.getSize(view).width;
  expect(tester.getSize(view).height, side);
  final code = PrettyQrMatrix.fromQrImage(
    QrImage(QrCode.fromData(data: data, errorCorrectLevel: level)),
  );
  final n = code.dimension;
  final scale = 1 - 8 / n;
  final module = side / n * scale;
  final edge = (side - module * n) / 2;
  expect(edge, greaterThanOrEqualTo(4 * module), reason: 'quiet zone');
  const corner = 36.0;
  final (:image, :luma) = await _render(tester, view, name);
  for (var at = 0.5; at < edge - 1; at += 1) {
    for (var along = corner; along < side - corner; along += 1) {
      expect(luma(along, at), greaterThan(230), reason: 'quiet zone above');
      expect(luma(at, along), greaterThan(230), reason: 'quiet zone left');
      expect(luma(along, side - at), greaterThan(230), reason: 'below');
      expect(luma(side - at, along), greaterThan(230), reason: 'right');
    }
  }
  var wrong = 0;
  for (final m in code) {
    final light = luma(
      edge + (m.x + 0.5) * module,
      edge + (m.y + 0.5) * module,
    );
    if (m.isDark != (light < 128)) wrong++;
  }
  expect(wrong, 0, reason: 'dark modules on a light ground');
  image.dispose();
}

void main() {
  setUpAll(mockBridge);

  final themes = {'light': AppThemeData.light, 'dark': AppThemeData.dark};
  const invite =
      'https://zafe.cash/join#zafe-invite-v3:1d0a93015c486a3b718935d46114733a0b07f030b77deab4a77f61db97e55c0f0116687474703a2f2f3132372e302e302e313a3338383030';

  for (final MapEntry(key: name, value: theme) in themes.entries) {
    for (final width in [360.0, 320.0]) {
      testWidgets('the address on Receive at $width, $name', (tester) async {
        await pumpRoute(
          tester,
          location: '/receive',
          size: Size(width, 640),
          theme: theme,
          routes: {'/receive': (_) => const ReceiveScreen()},
          overrides: [
            ...vaultOverrides(items: const [], calls: [], changes: false),
            ...changeOverrides(changes: const [], calls: []),
            ...seatOverrides(),
            ...homeOverrides(),
            vaultAddressProvider.overrideWith(_Address.new),
          ],
        );
        await settleTaps(tester);
        expect(tester.getSize(find.byType(ScanQr)).width, 244);
        await _expectReadable(
          tester,
          data: _longest,
          level: scanQrLevel(_longest),
          name: 'receive-$name-$width',
        );
      });
    }

    for (final (what, build, data) in <(String, Widget, String)>[
      (
        'invite',
        const ScanQr(data: invite, size: 240, semanticsLabel: 'invite'),
        invite,
      ),
      (
        'computer',
        const DeskQrCard(data: invite, semanticsLabel: 'invite'),
        invite,
      ),
    ]) {
      testWidgets('the $what code, $name', (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: AppTheme(
              data: theme,
              child: Center(child: RepaintBoundary(child: build)),
            ),
          ),
        );
        await _expectReadable(
          tester,
          data: data,
          level: build is ScanQr ? scanQrLevel(data) : QrErrorCorrectLevel.M,
          name: '$what-$name',
        );
      });
    }
  }
}
