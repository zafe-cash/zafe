import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/app.dart';
import 'package:zafe/src/core/storage/vault_summaries.dart';
import 'package:zafe/src/rust/frb_generated.dart';

import '../../test/support/old_phone.dart';

typedef _Case = ({
  String name,
  List<String> vaults,
  String? active,
  bool backedUp,
  bool recovering,
  List<Finder> taps,
});

_Case _shot(
  String name, {
  List<String> vaults = const ['grants'],
  String? active = 'grants',
  bool backedUp = false,
  bool recovering = false,
  List<Finder> taps = const [],
}) => (
  name: name,
  vaults: vaults,
  active: active,
  backedUp: backedUp,
  recovering: recovering,
  taps: taps,
);

final _cases = [
  _shot('vault'),
  _shot('vault-backed-up', backedUp: true),
  _shot('setup', vaults: ['setup'], active: 'setup'),
  _shot('recovery', vaults: [], active: null, recovering: true),
  _shot('remove', taps: [find.text('Remove')]),
  _shot('remove-backed-up', backedUp: true, taps: [find.text('Remove')]),
  _shot(
    'switcher',
    vaults: ['grants', 'garden', 'setup'],
    recovering: true,
    taps: [find.byKey(const ValueKey('mobile_top_nav_account'))],
  ),
  _shot(
    'vaults',
    vaults: ['grants', 'garden', 'setup'],
    recovering: true,
    taps: [
      find.byKey(const ValueKey('mobile_top_nav_account')),
      find.text('Manage vaults'),
    ],
  ),
  _shot('back-up', taps: [find.text('Back up now')]),
];

const _variants = <(String, Size, double, String)>[
  ('390_dark', Size(390, 844), 1, 'dark'),
  ('390_light', Size(390, 844), 1, 'light'),
  ('360_2x_dark', Size(360, 640), 2, 'dark'),
  ('360_2x_light', Size(360, 640), 2, 'light'),
  ('360_1x_dark', Size(360, 640), 1, 'dark'),
];

Future<void> _loadFonts() async {
  for (final MapEntry(key: family, value: weights) in {
    'DM Sans': ['Regular', 'Medium', 'SemiBold'],
    'JetBrains Mono': ['Regular', 'Medium'],
    'Space Grotesk': ['Medium', 'SemiBold'],
  }.entries) {
    final loader = FontLoader(family);
    for (final w in weights) {
      final file = 'assets/fonts/${family.replaceAll(' ', '')}-$w.ttf';
      loader.addFont(
        Future.value(ByteData.sublistView(File(file).readAsBytesSync())),
      );
    }
    await loader.load();
  }
}

void main() {
  testWidgets('old vault screens fit', (tester) async {
    final phone = (await tester.runAsync(OldPhone.start))!;
    addTearDown(phone.dispose);
    addTearDown(RustLib.dispose);
    await tester.runAsync(_loadFonts);
    final out = Directory(
      Platform.environment['OLD_VAULT_OUT'] ?? 'build/old_vault',
    )..createSync(recursive: true);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final problems = <String>[];

    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    for (final (tag, size, scale, theme) in _variants) {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = size * 2;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      for (final c in _cases) {
        final errors = <FlutterErrorDetails>[];
        final previous = FlutterError.onError;
        FlutterError.onError = errors.add;
        final container = (await tester.runAsync(() async {
          await phone.updatedFrom0131(
            vaults: c.vaults,
            active: c.active,
            recovering: c.recovering,
            prefs: {'zafe_theme_mode': theme, 'zafe_app_lock': 'off'},
          );
          if (c.backedUp) {
            await VaultSummaries.write(phone.vault(c.active!), backedUp: true);
          }
          return phone.launch();
        }))!;
        final boundary = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: UncontrolledProviderScope(
              container: container,
              child: const ZafeApp(),
            ),
          ),
        );
        await settle();
        for (final target in c.taps) {
          if (target.evaluate().isEmpty) {
            await tester.scrollUntilVisible(
              target,
              200,
              scrollable: find.byType(Scrollable).first,
            );
          }
          await tester.ensureVisible(target.last);
          await tester.pump();
          await tester.tap(target.last);
          await settle();
        }
        Future<void> save(String part) async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final png = await tester.runAsync(() async {
            final image = await render.toImage(pixelRatio: 2);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            return data!.buffer.asUint8List();
          });
          File('${out.path}/${c.name}_$tag$part.png').writeAsBytesSync(png!);
        }

        await save('');
        final scrolls = tester.stateList<ScrollableState>(
          find.byType(Scrollable),
        );
        final long = scrolls
            .where((s) => s.position.maxScrollExtent > 0)
            .toList();
        if (long.isNotEmpty) {
          for (var i = 0; i < 5; i++) {
            for (final s in long) {
              s.position.jumpTo(s.position.maxScrollExtent);
            }
            await tester.pump(const Duration(milliseconds: 200));
          }
          await save('_end');
        }
        FlutterError.onError = previous;
        for (final e in errors) {
          problems.add(
            '${c.name} $tag: ${e.exceptionAsString().split('\n').first}',
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
      }
    }
    expect(problems, isEmpty, reason: problems.join('\n'));
  }, timeout: const Timeout(Duration(minutes: 20)));
}
