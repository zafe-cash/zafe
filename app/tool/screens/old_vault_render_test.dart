import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/layout/mobile/zafe_screen.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/old_vault/old_vault_notice.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/frb_generated.dart';

class _Api implements RustLibApi {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _State extends VaultState {
  const _State();

  @override
  bool get canSign => true;
}

class _Vault extends VaultNotifier {
  @override
  VaultState build() => const _State();
}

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
  testWidgets('render the old vault notice', (tester) async {
    RustLib.initMock(api: _Api());
    await tester.runAsync(_loadFonts);
    final out = Directory(
      Platform.environment['SCREEN_PREVIEW_OUT'] ?? 'build/screen_preview',
    )..createSync(recursive: true);
    addTearDown(tester.view.reset);
    final pages = <(String, Widget)>[
      (
        'card',
        const ZafeScreen(
          title: 'Ops fund',
          showBack: false,
          children: [OldVaultCard()],
        ),
      ),
      (
        'card_dated',
        const ZafeScreen(
          title: 'Ops fund',
          showBack: false,
          children: [OldVaultCard(end: '1 March 2099')],
        ),
      ),
      ('page', const OldVaultNoticeScreen()),
      (
        'page_empty',
        const ZafeScreen(
          title: 'This vault',
          children: [OldVaultNoticeBody(canSign: true, empty: true)],
        ),
      ),
      (
        'page_dated',
        const ZafeScreen(
          title: 'This vault',
          children: [OldVaultNoticeBody(canSign: true, end: '1 March 2099')],
        ),
      ),
      ('no_create', const NewVaultsStoppedScreen()),
      ('no_join', const NewVaultsStoppedScreen(invited: true)),
    ];
    for (final (size, scale, tag) in [
      (const Size(390, 844), 1.0, '390'),
      (const Size(360, 640), 1.0, '360'),
      (const Size(360, 640), 1.3, '360x1.3'),
      (const Size(360, 640), 2.0, '360x2'),
    ]) {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = size * 2;
      for (final (name, page) in pages) {
        for (final (theme, data) in [
          ('dark', AppThemeData.dark),
          ('light', AppThemeData.light),
        ]) {
          final boundary = GlobalKey();
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey('$name$tag$theme'),
              overrides: [
                vaultProvider.overrideWith(_Vault.new),
                oldVaultAlarmProvider.overrideWith((ref) async => true),
                oldVaultFundedProvider.overrideWith((ref) async => true),
              ],
              child: RepaintBoundary(
                key: boundary,
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(scale)),
                    child: AppTheme(data: data, child: child!),
                  ),
                  home: page,
                ),
              ),
            ),
          );
          for (final end in [false, true]) {
            for (var i = 0; i < 6; i++) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 50)),
              );
              await tester.pump(const Duration(milliseconds: 100));
            }
            final bytes = await tester.runAsync(() async {
              final image =
                  await (boundary.currentContext!.findRenderObject()!
                          as RenderRepaintBoundary)
                      .toImage(pixelRatio: 2);
              final png = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              return png!.buffer.asUint8List();
            });
            final part = end ? '_end' : '';
            final path = '${out.path}/old_vault_${name}_$tag${part}_$theme.png';
            File(path).writeAsBytesSync(bytes!);
            var moved = false;
            for (final s in tester.stateList<ScrollableState>(
              find.byType(Scrollable),
            )) {
              if (s.position.maxScrollExtent > 0) moved = true;
              s.position.jumpTo(s.position.maxScrollExtent);
            }
            if (!moved) break;
          }
        }
      }
    }
  });
}
