import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/fakes.dart';
import 'support/payments.dart';

const _channel = MethodChannel('xyz.zafe/payment_feedback');

Future<List<String>> _open(
  WidgetTester tester,
  rust.ProposalInfo p, {
  rust.ReviewInfo? review,
  Object? failCancel,
}) async {
  final played = <String>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_channel, (call) async {
    played.add((call.arguments as Map)['moment'] as String);
    return true;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  await pumpRoute(
    tester,
    location: '/proposal/${p.id}',
    routes: {
      '/proposal/:id': (GoRouterState s) =>
          ProposalScreen(id: s.pathParameters['id']!),
      '/home': (_) => const Text('HOME ROUTE'),
    },
    size: const Size(600, 2400),
    overrides: vaultOverrides(
      items: [p],
      calls: [],
      review: review,
      failCancel: failCancel,
    ),
  );
  return played;
}

void main() {
  setUpAll(mockBridge);

  testWidgets('a request that shouldn\'t be approved warns once', (
    tester,
  ) async {
    final played = await _open(
      tester,
      pay('r1'),
      review: reviewRefused(rust.RefusalReason.dontApprove),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(played, ['warning']);
  });

  testWidgets('an ordinary request opens in silence', (tester) async {
    final played = await _open(tester, pay('r2'));
    await tester.pump(const Duration(seconds: 2));
    expect(played, isEmpty);
  });

  testWidgets('a cancel that fails is heard, its buttons are not', (
    tester,
  ) async {
    final played = await _open(
      tester,
      pay('r3', approvals: [maya, me], stage: rust.ProposalStage.waiting),
      failCancel: Exception('offline'),
    );
    await tester.tap(find.text('Cancel for everyone'));
    await tester.pumpAndSettle();
    expect(played, isEmpty);
    await tester.tap(find.text('Cancel for everyone').last);
    await tester.pumpAndSettle();
    expect(played, ['failed']);
  });
}
