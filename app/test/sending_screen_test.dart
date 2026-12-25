import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/features/proposals/sending_screen.dart';
import 'package:zafe/src/providers/proposals_provider.dart' show SendState;
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/fakes.dart';
import 'support/payments.dart';

void main() {
  setUpAll(mockBridge);

  Future<String> sent(WidgetTester tester, {bool hide = false}) async {
    await pumpRoute(
      tester,
      location: '/sending/s',
      routes: {
        '/sending/:id': (s) => SendingScreen(id: s.pathParameters['id']!),
        '/home': (_) => const Text('HOME ROUTE'),
      },
      size: const Size(390, 844),
      overrides: vaultOverrides(
        items: [
          pay('s', approvals: [me, maya], stage: rust.ProposalStage.sending),
        ],
        calls: [],
        hideAmounts: hide,
      ),
    );
    final text = shownText(tester);
    await tester.pump(kSentHoldTime);
    await tester.pump(const Duration(seconds: 1));
    return text;
  }

  testWidgets('a sent payment names the amount and who approved it', (
    tester,
  ) async {
    final text = await sent(tester);
    expect(text, contains('80 TAZ\nis on its way'));
    expect(text, contains('Approved by Maya and you.'));
  });

  testWidgets('hidden amounts stay hidden while it goes out', (tester) async {
    final text = await sent(tester, hide: true);
    expect(text, contains('On its way'));
    expect(text, isNot(contains('80')));
  });

  testWidgets('a dropped connection is named, not called unsent', (
    tester,
  ) async {
    await pumpRoute(
      tester,
      location: '/sending/s',
      routes: {
        '/sending/:id': (s) => SendingScreen(id: s.pathParameters['id']!),
      },
      size: const Size(360, 640),
      overrides: vaultOverrides(
        items: [
          pay('s', approvals: [me, maya], stage: rust.ProposalStage.approved),
        ],
        calls: [],
        sends: {
          's': SendState.failed(
            const ZafeError(
              kind: ZafeErrorKind.network,
              message: 'dropped',
              endpoint: ZafeEndpoint.lightwalletd,
            ),
          ),
        },
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    final text = shownText(tester);
    expect(text, contains('The payment hasn\'t gone through'));
    expect(text, contains('Can\'t reach the Zcash server.'));
    expect(text, isNot(contains('Nothing was sent')));
    expect(find.text('Try again'), findsOneWidget);
  });
}
