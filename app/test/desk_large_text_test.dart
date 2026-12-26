import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/desktop/desk_link.dart';
import 'package:zafe/src/desktop/desk_seats.dart';
import 'package:zafe/src/desktop/desktop_kit.dart';

import '../tool/screens/desktop_render_test.dart' show loadDesktopFonts;
import 'support/desk_change.dart';
import 'support/desktop.dart';
import 'support/desk_states.dart';
import 'support/fakes.dart';

void main() {
  setUpAll(() async {
    mockBridge();
    await loadDesktopFonts();
  });

  for (final phase in [DeskLinkPhase.words, DeskLinkPhase.waiting]) {
    testWidgets('${phase.name}: words and answer fit the smallest window', (
      tester,
    ) async {
      onLinux();
      try {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = smallDesk;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: smallDesk,
                textScaler: TextScaler.linear(2),
                disableAnimations: true,
              ),
              child: AppTheme(
                data: AppThemeData.dark,
                child: DeskLinkView(
                  phase: phase,
                  code: 'zafe-link-v1:x',
                  host: 'server.zafe.cash',
                  secondsLeft: 100,
                  words: const ['lamp', 'river', 'onion', 'quiz'],
                  onBack: () {},
                  onChangeServer: () {},
                  onMatch: () {},
                  onMismatch: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final answers = phase == DeskLinkPhase.words
            ? find.byType(DeskButton)
            : find.text('Waiting for your phone');
        final top = tester.getRect(answers.first).top;
        for (final e in answers.evaluate().indexed) {
          final box = tester.getRect(answers.at(e.$1));
          expect(box.bottom, lessThanOrEqualTo(smallDesk.height));
        }
        for (var i = 0; i < 4; i++) {
          final card = tester.getRect(find.byType(DeskWordCard).at(i));
          expect(card.top, greaterThanOrEqualTo(0));
          expect(card.bottom, lessThanOrEqualTo(top), reason: 'word ${i + 1}');
        }
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  for (final (name, changes, items, card) in [
    ('what blocks it', [inTheWay], [waiting], 'Approved payment: 80 TAZ'),
    ('when it moves', [lastDayMoving], null, 'Vault moves tomorrow'),
  ]) {
    testWidgets('a signer change in large text says $name before the people', (
      tester,
    ) async {
      onLinux();
      try {
        for (final scale in [1.0, 2.0]) {
          await pumpDesk(
            tester,
            path: '/signers/change/c1',
            textScale: scale,
            overrides: signersWith(changes: changes, items: items ?? const []),
          );
          final said = tester.getRect(find.textContaining(card).first);
          final people = tester.getRect(find.byType(DeskSeats));
          if (scale == 1) {
            expect(people.bottom, lessThan(said.top));
          } else {
            expect(said.bottom, lessThan(people.top));
            expect(said.bottom, lessThan(smallDesk.height - 80));
          }
          await tester.pumpWidget(const SizedBox());
        }
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
