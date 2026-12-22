import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/layout/mobile/zafe_screen.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/action_button.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/core/widgets/app_confirm.dart';
import 'package:zafe/src/core/widgets/app_icon.dart';
import 'package:zafe/src/features/proposals/proposal_parts.dart';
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
        ? ZafeScreen(
            key: const ValueKey('request'),
            title: 'Payment request',
            bottom: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ActionButton(
                  label: 'Approve',
                  icon: AppIcons.check,
                  doneLabel: 'Approved',
                  onPressed: () =>
                      Future<void>.delayed(const Duration(milliseconds: 700)),
                  onDone: () {
                    setState(() => _stage = 1);
                    Future<void>.delayed(
                      const Duration(milliseconds: 500),
                      () => setState(() => _stage = 2),
                    );
                  },
                ),
                gap,
                ActionButton(
                  label: 'Decline',
                  variant: AppButtonVariant.ghost,
                  onPressed: () async {},
                ),
              ],
            ),
            children: [
              PaymentRequestView(
                proposal: motionAsk(),
                members: members3,
                me: me,
                names: names,
                height: tipHeight,
                note: const WaitNote(
                  pill: 'Waits until $goesOutDay',
                  lines: [
                    'More than 50 $kTicker in 7 days. Approve by $approveByTime.',
                  ],
                ),
              ),
            ],
          )
        : ProtoHome(
            key: const ValueKey('home'),
            heldText: _stage == 2 ? motionHeld() : null,
            needsYou: [if (_stage == 1) motionAskCard()],
            inProgress: [if (_stage == 2) motionWaitingRow()],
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
      body:
          '80 $kTicker to $payeeShort won\'t go out. Maya and Ravi see that you cancelled it. It can be proposed again.',
      confirmLabel: 'Cancel payment',
      cancelLabel: 'Keep it',
    );
    if (yes && mounted) setState(() => _cancelled = true);
  }

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 220),
    child: _cancelled
        ? KeyedSubtree(
            key: const ValueKey('cancelling'),
            child: motionCancellingPage(),
          )
        : KeyedSubtree(
            key: const ValueKey('waiting'),
            child: motionWaitingPage(_ask),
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
          overrides: baseOverrides(items: [motionAsk()], waits: true),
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

    await record('approve', const _Approve(), [('Approve', 2900)]);
    await record('cancel', const _Cancel(), [
      ('Cancel payment', 900),
      ('Cancel payment', 900),
    ]);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 1));
  });
}
