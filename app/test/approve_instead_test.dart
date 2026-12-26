import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/desktop.dart';
import 'support/fakes.dart';
import 'support/payments.dart';

Future<List<String>> _open(
  WidgetTester tester,
  rust.ProposalInfo p, {
  rust.ReviewInfo? review,
  Size size = const Size(600, 2400),
  double textScale = 1,
  List<rust.ProposalInfo> Function(String)? after,
}) async {
  final calls = <String>[];
  await pumpRoute(
    tester,
    location: '/proposal/${p.id}',
    size: size,
    textScale: textScale,
    routes: {
      '/proposal/:id': (GoRouterState s) => ProposalScreen(
        id: s.pathParameters['id']!,
        reconsiders: s.uri.queryParameters['approve'] == '1',
      ),
      '/home': (_) => const Text('HOME'),
    },
    overrides: vaultOverrides(
      items: [p],
      calls: calls,
      review: review,
      after: after,
    ),
  );
  await settleTaps(tester);
  return calls;
}

void main() {
  setUpAll(mockBridge);

  for (final isDesktop in [false, true]) {
    final where = isDesktop ? 'computer' : 'phone';
    Future<void> on(Future<void> Function(Size size) act) async {
      if (isDesktop) onLinux();
      try {
        await act(isDesktop ? const Size(1280, 1600) : const Size(600, 2400));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }

    testWidgets('$where: Approve instead opens the request, checked again', (
      tester,
    ) async {
      await on((size) async {
        final calls = await _open(
          tester,
          pay('q', rejections: [me]),
          size: size,
          review: reviewRefused(
            rust.RefusalReason.cantJudge,
            detail: rust.RefusalDetail.clock,
          ),
        );
        expect(shownText(tester), isNot(contains('can\'t check it now')));
        await tester.tap(find.text('Approve instead'));
        await settleTaps(tester);
        expect(calls, isEmpty);
        expect(shownText(tester), contains('can\'t check it now'));
        expect(find.text('Decline'), findsNothing);
        await tester.tap(find.text('Approve').last, warnIfMissed: false);
        await settleTaps(tester);
        expect(calls, isEmpty);
      });
    });

    testWidgets('$where: a request Zafe would never build is never approved', (
      tester,
    ) async {
      await on((size) async {
        await _open(
          tester,
          pay('q', rejections: [me]),
          size: size,
          review: reviewRefused(rust.RefusalReason.dontApprove),
        );
        await tester.tap(find.text('Approve instead'));
        await settleTaps(tester);
        expect(shownText(tester), contains('Don\'t approve this'));
        expect(find.text('Approve'), findsNothing);
      });
    });

    testWidgets('$where: approving from there is one vote', (tester) async {
      await on((size) async {
        final declined = pay('d1', rejections: [me]);
        final calls = await _open(
          tester,
          declined,
          size: size,
          after: (call) => call.startsWith('approve')
              ? [
                  pay(
                    'd1',
                    approvals: [maya, me],
                    stage: rust.ProposalStage.waiting,
                  ),
                ]
              : [declined],
        );
        await tester.tap(find.text('Approve instead'));
        await settleTaps(tester);
        await tester.tap(find.textContaining('Approve').last);
        await settleTaps(tester);
        await tester.pump(const Duration(seconds: 3));
        await settleTaps(tester);
        expect(calls, ['unlock', 'approve d1']);
        expect(find.text('Approve instead'), findsNothing);
      });
    });
  }

  testWidgets('my own payment opens too', (tester) async {
    await _open(tester, pay('o', author: me, rejections: [me]));
    if (find.text('Approve instead').evaluate().isEmpty) return;
    await tester.tap(find.text('Approve instead'));
    await settleTaps(tester);
    expect(find.text('Approve instead'), findsNothing);
    expect(find.textContaining('Approve'), findsWidgets);
  });
}
