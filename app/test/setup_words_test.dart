import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/widgets/action_button.dart';
import 'package:zafe/src/features/onboarding/join_vault_screen.dart';
import 'package:zafe/src/features/onboarding/setup_screen.dart';
import 'package:zafe/src/features/signers/safety_words.dart';

import '../tool/screens/ui3_kit.dart' show loadFonts;
import 'support/fakes.dart';
import 'support/payments.dart';
import 'support/setup.dart';

const _small = Size(360, 640);
const _words = 'regular fancy about business';

Future<void> _setup(WidgetTester tester, double scale) async {
  await tester.runAsync(loadFonts);
  await pumpRoute(
    tester,
    location: '/setup',
    size: _small,
    textScale: scale,
    routes: {'/setup': (_) => const SetupScreen()},
    overrides: vaultOverrides(
      notifier: () => SetupVault(
        setupProgress(members: members3, sealed: true, words: _words),
      ),
      items: const [],
      calls: [],
    ),
  );
  await settleTaps(tester);
}

void main() {
  setUpAll(() {
    mockBridge();
    emptyPreferences();
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('the words come first, then both answers, at $scale', (
      tester,
    ) async {
      await _setup(tester, scale);
      expect(find.text(kReadOnACall).hitTestable(), findsOneWidget);
      if (scale > 1.3) {
        expect(find.text(kAllReadAndMatch(3)), findsNothing);
        for (var i = 0; i < 6; i++) {
          final rest = find.text(ActionButton.seeRest);
          if (rest.evaluate().isEmpty) break;
          await tester.tap(rest);
          await settleTaps(tester);
        }
      }
      for (final answer in [kAllReadAndMatch(3), kDontMatch]) {
        final rect = tester.getRect(find.text(answer));
        expect(rect.bottom, lessThanOrEqualTo(_small.height));
        expect(find.text(answer).hitTestable(), findsOneWidget);
      }
      expect(shownText(tester), contains(kSomeoneMissing));
    });
  }

  testWidgets('different words say someone else may be in', (tester) async {
    await _setup(tester, 1);
    await tester.tap(find.text(kDontMatch));
    await settleTaps(tester);
    expect(shownText(tester), contains('Someone else may be in this setup'));
    expect(shownText(tester), contains('another way'));
  });

  testWidgets('at 2.0 the first tap brings the empty name into view', (
    tester,
  ) async {
    await tester.runAsync(loadFonts);
    await pumpRoute(
      tester,
      location: '/join',
      size: _small,
      textScale: 2,
      routes: {
        '/join': (GoRouterState _) =>
            const JoinVaultScreen(initialInvite: 'zafe-invite-v4:abc'),
      },
      overrides: vaultOverrides(items: const [], calls: []),
    );
    await settleTaps(tester);
    await tester.scrollUntilVisible(
      find.text('Join vault'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await settleTaps(tester);
    await tester.ensureVisible(find.text('Join vault'));
    await settleTaps(tester);
    await tester.tap(find.text('Join vault'));
    await settleTaps(tester);
    expect(find.textContaining('Without a name').hitTestable(), findsOneWidget);
    expect(find.byType(EditableText).last.hitTestable(), findsOneWidget);
  });

  testWidgets('joining without a name takes a second, deliberate tap', (
    tester,
  ) async {
    await pumpRoute(
      tester,
      location: '/join',
      size: _small,
      routes: {
        '/join': (GoRouterState _) =>
            const JoinVaultScreen(initialInvite: 'zafe-invite-v4:abc'),
      },
      overrides: vaultOverrides(items: const [], calls: []),
    );
    await settleTaps(tester);
    await tester.tap(find.text('Join vault'));
    await settleTaps(tester);
    expect(find.text('Join without a name'), findsOneWidget);
    expect(shownText(tester), contains('the others see only a code for you'));
    await tester.enterText(find.byType(EditableText).last, 'Sam');
    await settleTaps(tester);
    expect(find.text('Join vault'), findsOneWidget);
  });
}
