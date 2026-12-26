import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:zafe/src/services/relaunch_guard.dart';

RelaunchWait? _wait({
  bool sending = false,
  Iterable<RelaunchWait> underway = const [],
  List<String> pages = const ['/home'],
  bool isWriting = false,
}) => relaunchWait(
  sending: sending,
  underway: underway,
  openPages: pages,
  isWriting: isWriting,
);

void main() {
  test('an invite asks before it drops what is being written', () {
    bool loses(String page, {bool isWriting = true}) =>
        losesWriting(['/home', page], isWriting: isWriting);
    expect(loses('/send'), isTrue);
    expect(loses('/send', isWriting: false), isFalse);
    expect(loses('/payment-request', isWriting: false), isTrue);
    expect(loses('/spending-policy/edit', isWriting: false), isTrue);
    expect(loses('/receive'), isFalse);
  });

  test('nothing under way, nothing to wait for', () {
    expect(_wait(), isNull);
    for (final page in [
      '/settings',
      '/proposal/p1',
      '/signers',
      '/spending-policy',
      '/receive',
      '/send',
    ]) {
      expect(_wait(pages: ['/home', page]), isNull, reason: page);
    }
  });

  test('a payment being sent comes first', () {
    expect(
      _wait(sending: true, underway: [RelaunchWait.approving]),
      RelaunchWait.sending,
    );
  });

  for (final wait in RelaunchWait.values) {
    test('waits for ${wait.name} under way, in words', () {
      expect(_wait(underway: [wait]), wait);
      expect(wait.words, startsWith('After '));
      expect(wait.words.length, lessThan(40));
    });
  }

  for (final (page, wait) in const [
    ('/signers/change', RelaunchWait.signers),
    ('/signers/change/c1', RelaunchWait.signers),
    ('/signers/change/c1/words/j1', RelaunchWait.signers),
    ('/joined', RelaunchWait.signers),
    ('/join-words', RelaunchWait.signers),
    ('/create', RelaunchWait.settingUp),
    ('/join', RelaunchWait.settingUp),
    ('/scan-invite', RelaunchWait.settingUp),
    ('/setup', RelaunchWait.settingUp),
    ('/restore', RelaunchWait.settingUp),
    ('/export', RelaunchWait.backup),
    ('/link', RelaunchWait.linking),
    ('/link-check', RelaunchWait.linking),
    ('/payment-request', RelaunchWait.writing),
    ('/spending-policy/edit', RelaunchWait.limit),
  ]) {
    test('waits while $page is open, even under another page', () {
      expect(_wait(pages: ['/home', page]), wait);
      expect(_wait(pages: ['/home', page, '/status']), wait);
    });
  }

  test('a payment typed in waits only while its page is open', () {
    expect(
      _wait(pages: ['/home', '/send'], isWriting: true),
      RelaunchWait.writing,
    );
    expect(_wait(pages: ['/home'], isWriting: true), isNull);
  });

  test('work is held until it ends, also when it fails', () async {
    final guard = RelaunchGuard();
    addTearDown(guard.dispose);
    final first = Completer<void>(), second = Completer<void>();
    final a = guard.hold(RelaunchWait.approving, () => first.future);
    final b = guard.hold(RelaunchWait.approving, () => second.future);
    first.complete();
    await a;
    expect(guard.underway, [RelaunchWait.approving]);
    second.completeError(StateError('refused'));
    await expectLater(b, throwsStateError);
    expect(guard.underway, isEmpty);
  });

  testWidgets('every open page is seen, pushed ones and shells too', (
    tester,
  ) async {
    GoRoute at(String path) =>
        GoRoute(path: path, builder: (_, _) => const SizedBox());
    final router = GoRouter(
      initialLocation: '/home',
      routes: [
        ShellRoute(
          builder: (_, _, child) => child,
          routes: [at('/home'), at('/send'), at('/proposal/:id')],
        ),
        at('/export'),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      WidgetsApp.router(color: const Color(0xFF000000), routerConfig: router),
    );
    unawaited(router.push('/send'));
    await tester.pumpAndSettle();
    unawaited(router.push('/export'));
    await tester.pumpAndSettle();
    expect(openPages(router), ['/home', '/send', '/export']);
    router.pop();
    unawaited(router.push('/proposal/p1'));
    await tester.pumpAndSettle();
    expect(openPages(router), ['/home', '/send', '/proposal/p1']);
  });
}
