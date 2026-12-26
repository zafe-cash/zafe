import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/layout/mobile/seen_gate.dart';
import 'package:zafe/src/features/payments/payment_widgets.dart';

import 'support/fakes.dart';

void main() {
  setUpAll(mockBridge);

  testWidgets('a card that says something new must be seen again', (
    tester,
  ) async {
    final body = ValueNotifier('2 ZEC stays behind.');
    addTearDown(body.dispose);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await pumpRoute(
      tester,
      location: '/a',
      size: const Size(360, 400),
      overrides: vaultOverrides(items: const [], calls: []),
      routes: {
        '/a': (GoRouterState _) => SeenGate(
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  controller: scroll,
                  children: [
                    ValueListenableBuilder(
                      valueListenable: body,
                      builder: (_, now, _) =>
                          AlertCard('Money gets stuck', body: now),
                    ),
                    const SizedBox(height: 2000),
                  ],
                ),
              ),
              Builder(
                builder: (context) =>
                    Text(SeenGate.allSeenIn(context) ? 'READY' : 'NOT YET'),
              ),
            ],
          ),
        ),
      },
    );
    await settleTaps(tester);
    expect(find.text('READY'), findsOneWidget);
    scroll.jumpTo(150);
    await settleTaps(tester);
    body.value = '90 ZEC stays behind.';
    await settleTaps(tester);
    expect(find.text('NOT YET'), findsOneWidget);
    scroll.jumpTo(0);
    await settleTaps(tester);
    expect(find.text('READY'), findsOneWidget);
  });
}
