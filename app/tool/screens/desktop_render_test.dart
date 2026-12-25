import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/desktop/desktop_dialog.dart';
import 'package:zafe/src/desktop/desktop_kit.dart';
import 'package:zafe/src/desktop/desktop_lock.dart';
import 'package:zafe/src/desktop/keeper.dart';

import 'desktop_cases.dart';

Future<void> loadDesktopFonts() async {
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

const _moods = [
  ('The logo', 'at rest', KeeperPose()),
  ('Dozing', 'locked, nobody near', KeeperPose(eyes: KeeperEyes.closed)),
  (
    'Curious',
    'you came close',
    KeeperPose(eyes: KeeperEyes.wide, look: Offset(-1.4, 0.6)),
  ),
  (
    'Watching',
    'follows your cursor',
    KeeperPose(eyes: KeeperEyes.open, look: Offset(1.6, -0.4)),
  ),
  (
    'Hungry',
    'password field focused',
    KeeperPose(eyes: KeeperEyes.wide, look: Offset(-0.8, 1.4), open: 0.45),
  ),
  ('Gulp', 'each character', KeeperPose(eyes: KeeperEyes.closed)),
  ('Giggling', 'you poked it', KeeperPose(eyes: KeeperEyes.happy, open: 0.2)),
  ('Unimpressed', 'wrong password', KeeperPose(eyes: KeeperEyes.flat)),
];

class _Moods extends StatelessWidget {
  const _Moods();

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return ColoredBox(
      color: d.window,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          for (final (title, sub, pose) in _moods)
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 118,
                  height: 125,
                  child: CustomPaint(
                    painter: KeeperPainter(logo: d.logo, pose: pose),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  title,
                  style: DesktopType.bodyMedium.copyWith(color: d.inkSecondary),
                ),
                Text(sub, style: DesktopType.body.copyWith(color: d.muted)),
              ],
            ),
        ],
      ),
    );
  }
}

Future<void> shoot(
  WidgetTester tester,
  Directory out,
  String name,
  Size size,
  Widget Function() child, {
  double textScale = 1,
  List<Override> overrides = const [],
  Future<void> Function(WidgetTester tester)? act,
}) async {
  for (final (theme, data) in [
    ('light', AppThemeData.light),
    ('dark', AppThemeData.dark),
  ]) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    final boundary = GlobalKey();
    await tester.pumpWidget(
      ProviderScope(
        key: ValueKey('$name-$theme'),
        overrides: overrides,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          builder: (context, app) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
              disableAnimations: true,
            ),
            child: app!,
          ),
          home: RepaintBoundary(
            key: boundary,
            child: AppTheme(data: data, child: child()),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (act != null) await act(tester);
    await tester.pump(const Duration(milliseconds: 50));
    final image =
        await (boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary)
            .toImage();
    final bytes = await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.png),
    );
    File(
      '${out.path}/$name-$theme.png',
    ).writeAsBytesSync(bytes!.buffer.asUint8List());
  }
}

void main() {
  testWidgets('render desktop screens', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    debugDisableShadows = false;
    await tester.runAsync(loadDesktopFonts);
    final out = Directory(
      Platform.environment['DESKTOP_PREVIEW_OUT'] ?? 'build/desktop_preview',
    )..createSync(recursive: true);
    addTearDown(tester.view.reset);
    final only = Platform.environment['DESKTOP_ONLY'];
    bool want(String n) => only == null || n.startsWith(only);

    if (want('keeper')) {
      await shoot(
        tester,
        out,
        'keeper-moods',
        const Size(1280, 210),
        () => const _Moods(),
      );
    }
    if (want('hungry')) {
      await shoot(
        tester,
        out,
        'hungry',
        const Size(200, 200),
        () => Builder(
          builder: (context) => ColoredBox(
            color: context.desk.window,
            child: Center(
              child: SizedBox(
                width: 184,
                height: 184,
                child: CustomPaint(
                  painter: KeeperPainter(
                    logo: context.desk.logo,
                    pose: const KeeperPose(
                      eyes: KeeperEyes.wide,
                      look: Offset(-0.6, 1.4),
                      open: 0.45,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (want('lock')) {
      await shoot(
        tester,
        out,
        'lock',
        const Size(1280, 800),
        () => DeskLockScreen(check: (_) async => (UnlockResult.wrong, null)),
      );
      await shoot(
        tester,
        out,
        'lock-min-200',
        const Size(940, 560),
        textScale: 2,
        () => DeskLockScreen(check: (_) async => (UnlockResult.wrong, null)),
      );
    }
    if (want('dialog')) {
      await shoot(
        tester,
        out,
        'dialog-confirm',
        const Size(1280, 800),
        () => Center(
          child: DeskConfirm(
            title: 'Remove Ops fund from this computer?',
            body:
                'This deletes your key here. If fewer than 2 members keep '
                'theirs, the funds are lost for good. Your backup still restores it.',
            confirmLabel: 'Remove from this computer',
            cancelLabel: 'Keep it',
            destructive: true,
            onConfirm: () {},
            onCancel: () {},
          ),
        ),
      );
      await shoot(
        tester,
        out,
        'dialog-password',
        const Size(1280, 800),
        () => Center(
          child: DeskPasswordDialog(
            reason: 'Approve this payment. It can\'t be undone.',
            check: (_) async => false,
          ),
        ),
      );
    }
    await renderDesktopCases(tester, out, want);
    debugDefaultTargetPlatformOverride = null;
    debugDisableShadows = true;
  });
}
