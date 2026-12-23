import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/app_confirm.dart';
import 'package:zafe/src/core/widgets/mobile/mobile_surface_card.dart';
import 'package:zafe/src/rust/frb_generated.dart';

import 'ui3_kit.dart';
import 'ui3_parts.dart';
import 'ui3_payments.dart';

class _Approve extends StatefulWidget {
  const _Approve();

  @override
  State<_Approve> createState() => _ApproveState();
}

class _ApproveState extends State<_Approve> {
  int _stage = 0;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 220),
    child: _stage == 0
        ? KeyedSubtree(
            key: const ValueKey('request'),
            child: requestScreen(
              wait: waitPill,
              first: true,
              approve: 'Approve and start the wait',
              onApprove: () =>
                  Future<void>.delayed(const Duration(milliseconds: 700)),
              onDone: () {
                setState(() => _stage = 1);
                Future<void>.delayed(
                  const Duration(milliseconds: 450),
                  () => setState(() => _stage = 2),
                );
              },
            ),
          )
        : ProtoHome(
            key: const ValueKey('home'),
            heldText: _stage == 2 ? heldLine : null,
            notices: [
              AnimatedSize(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 300),
                  switchInCurve: const Interval(0.5, 1),
                  switchOutCurve: const Interval(0.5, 1),
                  child: _stage == 1
                      ? Padding(
                          key: const ValueKey('ask'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.xs,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const SectionHead('Needs you', brand: true),
                              gapS,
                              askCard(),
                            ],
                          ),
                        )
                      : const MobileSurfaceCard(
                          key: ValueKey('row'),
                          cornerRadius: AppRadii.large,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SectionHead('In progress'),
                              gapS,
                              waitingRow,
                            ],
                          ),
                        ),
                ),
              ),
            ],
            recent: recentRows(),
          ),
  );
}

class _Cancel extends StatefulWidget {
  const _Cancel();

  @override
  State<_Cancel> createState() => _CancelState();
}

class _CancelState extends State<_Cancel> {
  bool _cancelled = false;

  Future<void> _ask() async {
    final yes = await showAppConfirm(
      context,
      title: 'Cancel this payment?',
      body: motionConfirmBody,
      confirmLabel: 'Cancel payment',
      cancelLabel: 'Keep it',
    );
    if (!yes || !mounted) return;
    await Future<void>.delayed(const Duration(milliseconds: 150));
    if (mounted) setState(() => _cancelled = true);
  }

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 300),
    switchInCurve: const Interval(0.5, 1),
    switchOutCurve: const Interval(0.5, 1),
    child: _cancelled
        ? KeyedSubtree(
            key: const ValueKey('cancelling'),
            child: motionCancelling(),
          )
        : KeyedSubtree(
            key: const ValueKey('waiting'),
            child: motionWaiting(_ask),
          ),
  );
}

void main() {
  testWidgets('ui3 motion frames', (tester) async {
    RustLib.initMock(api: FakeApi());
    await tester.runAsync(loadFonts);
    final root = Platform.environment['UI3_OUT'] ?? 'build/ui3';
    tester.view.devicePixelRatio = 1.5;
    tester.view.physicalSize = phone * 1.5;
    addTearDown(tester.view.reset);

    Future<void> record(
      String name,
      Widget child,
      List<(String?, int)> script,
    ) async {
      final out = Directory('$root/motion/$name')..createSync(recursive: true);
      final boundary = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: baseOverrides(),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            builder: (context, app) => RepaintBoundary(
              key: boundary,
              child: AppTheme(data: AppThemeData.dark, child: app!),
            ),
            home: child,
          ),
        ),
      );
      await settle(tester);
      var frame = 0;
      Future<void> snap() async {
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final bytes = await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 1.5);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          return data!.buffer.asUint8List();
        });
        File(
          '${out.path}/${frame.toString().padLeft(3, '0')}.png',
        ).writeAsBytesSync(bytes!);
        frame++;
      }

      for (var i = 0; i < 8; i++) {
        await snap();
      }
      for (final (tap, ms) in script) {
        if (tap != null) await tester.tap(find.text(tap).last);
        for (var t = 0; t < ms; t += 50) {
          await tester.pump(const Duration(milliseconds: 50));
          await snap();
        }
      }
      for (var i = 0; i < 16; i++) {
        await snap();
      }
    }

    await record('approve', const _Approve(), [
      ('Approve and start the wait', 3000),
    ]);
    await record('cancel', const _Cancel(), [
      ('Cancel payment', 900),
      ('Cancel payment', 900),
    ]);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 1));
  });
}
