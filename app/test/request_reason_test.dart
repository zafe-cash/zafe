import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/widgets/action_button.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/fakes.dart';
import 'support/fonts.dart';
import 'support/payments.dart';

const _reason =
    'Zafe doesn\'t build payments this way. It could pay something this page '
    'doesn\'t show. Call Maya and Ravi.';

Future<void> _open(
  WidgetTester tester,
  rust.ProposalInfo p, {
  required rust.ReviewInfo review,
  required double textScale,
}) => pumpRoute(
  tester,
  location: '/proposal/${p.id}',
  routes: {'/proposal/:id': (s) => ProposalScreen(id: s.pathParameters['id']!)},
  size: const Size(360, 640),
  textScale: textScale,
  overrides: vaultOverrides(items: [p], calls: [], review: review),
);

void main() {
  _cancelFails();

  setUpAll(() async {
    mockBridge();
    await loadAppFonts();
  });

  for (final scale in [1.0, 2.0]) {
    for (final waits in [true, false]) {
      testWidgets(
        'a payment to refuse shows why on opening, waits: $waits, text $scale',
        (tester) async {
          await _open(
            tester,
            pay('a', waits: waits),
            review: reviewRefused(rust.RefusalReason.dontApprove),
            textScale: scale,
          );
          final cancel = find.widgetWithText(AppButton, 'Cancel for everyone');
          final decline = find.widgetWithText(AppButton, 'Decline');
          expect(cancel, waits ? findsOneWidget : findsNothing);
          expect(find.textContaining('Approve'), findsNothing);
          expect(find.text('See the rest'), findsNothing);
          expect(
            find.text('Don\'t approve this').hitTestable(),
            findsOneWidget,
          );
          final top = tester.getTopLeft(waits ? cancel : decline).dy;
          final reason = tester.getRect(find.text(_reason));
          expect(reason.bottom, lessThanOrEqualTo(top));
          if (waits && scale > 1.3) {
            await tester.scrollUntilVisible(
              decline,
              200,
              scrollable: find.byType(Scrollable).first,
            );
            await settleTaps(tester);
          }
          expect(decline.hitTestable(), findsOneWidget);
        },
      );
    }

    testWidgets(
      'one that can no longer be approved says so first, text $scale',
      (tester) async {
        await _open(
          tester,
          pay('a'),
          review: reviewRefused(rust.RefusalReason.over),
          textScale: scale,
        );
        expect(find.text('Can\'t be approved').hitTestable(), findsOneWidget);
        expect(
          find.text('Nothing to do. Maya must propose it again.').hitTestable(),
          findsOneWidget,
        );
        expect(find.textContaining('Approve'), findsNothing);
        expect(find.text('Cancel for everyone'), findsNothing);
      },
    );
  }
}

void _cancelFails() {
  testWidgets('a cancel that was not sent is on screen with its retry', (
    tester,
  ) async {
    await pumpRoute(
      tester,
      location: '/proposal/w',
      routes: {
        '/proposal/:id': (s) => ProposalScreen(id: s.pathParameters['id']!),
      },
      size: const Size(360, 640),
      textScale: 2,
      overrides: vaultOverrides(
        items: [
          pay('w', approvals: [maya, me], stage: rust.ProposalStage.waiting),
        ],
        calls: [],
        failCancel: StateError('offline'),
      ),
    );
    final cancel = find.text('Cancel for everyone');
    await tester.scrollUntilVisible(cancel, 200);
    await settleTaps(tester);
    await tester.tap(cancel);
    await settleTaps(tester);
    final rest = find.text(ActionButton.seeRest).hitTestable();
    expect(rest, findsOneWidget);
    for (var i = 0; i < 12 && rest.evaluate().isNotEmpty; i++) {
      await tester.tap(rest);
      await settleTaps(tester);
    }
    await tester.tap(cancel.last);
    await settleTaps(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(
      find.text('The cancel hasn\'t gone through').hitTestable(),
      findsOneWidget,
    );
    expect(find.text('Try again').hitTestable(), findsOneWidget);
  });
}
