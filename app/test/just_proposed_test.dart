import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';

import 'support/fakes.dart';
import 'support/payments.dart';

void main() {
  setUpAll(() => RustLib.initMock(api: FakeApi()));

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets('a payment just made is never called gone, ${platform.name}', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      final reads = Completer<List<rust.ProposalInfo>>();
      final made = pay('new', author: me, approvals: [me]);
      await pumpRoute(
        tester,
        location: '/start',
        routes: {
          '/start': (_) => Consumer(
            builder: (_, ref, _) {
              ref.watch(proposalsProvider);
              return const Text('START');
            },
          ),
          '/proposal/:id': (s) => ProposalScreen(id: s.pathParameters['id']!),
        },
        size: const Size(1280, 900),
        overrides: vaultOverrides(items: const [], calls: []),
      );
      final start = tester.element(find.text('START'));
      final proposals =
          ProviderScope.containerOf(start).read(proposalsProvider.notifier)
              as RecordingProposals;
      proposals.reads = reads;
      unawaited(GoRouter.of(start).push('/proposal/new'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text(kNotHereTitle), findsNothing);
      reads.complete([made]);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text(kNotHereTitle), findsNothing);
      expect(shownText(tester), contains('80.00'));
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('a click anywhere in the Amount box starts typing there', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await pumpRoute(
      tester,
      location: '/send',
      routes: {'/send': (_) => const SendScreen()},
      size: const Size(1280, 900),
      overrides: vaultOverrides(items: const [], calls: []),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final label = tester.getTopLeft(find.text('Amount'));
    await tester.tapAt(label + const Offset(300, 60));
    await tester.pump();
    final amount = tester.widget<TextField>(
      find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '0',
      ),
    );
    expect(amount.focusNode!.hasFocus, isTrue);
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
}
