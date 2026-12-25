import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/errors/sync_failure.dart';
import 'package:zafe/src/features/home/sync_status_screen.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/rust/api/error.dart';

import 'support/fakes.dart';

const _follow = 'Follow the server instead';

ZafeError _error(ZafeErrorKind kind) =>
    ZafeError(kind: kind, message: 'detail', endpoint: ZafeEndpoint.relay);

Future<void> _scrollTo(WidgetTester tester, String label) async {
  await tester.scrollUntilVisible(
    find.text(label),
    120,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pump();
}

Future<void> _open(WidgetTester tester, {ZafeErrorKind? serverAnswers}) async {
  final calls = <String>[];
  await pumpRoute(
    tester,
    location: '/status',
    routes: {'/status': (_) => const SyncStatusScreen()},
    size: const Size(360, 640),
    textScale: 2,
    overrides: [
      ...vaultOverrides(
        items: const [],
        calls: calls,
        relayError: _error(ZafeErrorKind.logCopyInvalid),
      ),
      ...homeOverrides(),
    ],
  );
  await settleTaps(tester);
  expect(shownText(tester), contains('saved history is damaged'));
  expect(find.text(_follow), findsNothing);
  final screen = tester.element(find.byType(SyncStatusScreen));
  final proposals = ProviderScope.containerOf(
    screen,
  ).read(proposalsProvider.notifier);
  if (serverAnswers case final kind?) {
    (proposals as RecordingProposals).refuseHistory = _error(kind);
  }
  await _scrollTo(tester, reloadHistoryLabel);
  await tester.tap(find.text(reloadHistoryLabel));
  await settleTaps(tester);
  expect(calls, ['get history again']);
}

void main() {
  setUpAll(mockBridge);

  testWidgets('a damaged history is read again with one tap', (tester) async {
    await _open(tester);
    expect(shownText(tester), contains(reloadHistoryDone));
    expect(find.text(_follow), findsNothing);
  });

  for (final kind in [
    ZafeErrorKind.relayForked,
    ZafeErrorKind.relayRolledBack,
  ]) {
    testWidgets('$kind: following the server is offered next', (tester) async {
      await _open(tester, serverAnswers: kind);
      await _scrollTo(tester, _follow);
    });
  }

  testWidgets('a server that can\'t be reached is no reason to follow it', (
    tester,
  ) async {
    await _open(tester, serverAnswers: ZafeErrorKind.network);
    expect(find.text(_follow), findsNothing);
    expect(find.text(reloadHistoryLabel), findsOneWidget);
  });
}
