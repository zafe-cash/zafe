import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/desktop/desk_update_line.dart';
import 'package:zafe/src/desktop/desk_update_row.dart';
import 'package:zafe/src/providers/device_lock_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/rust/api/update.dart';
import 'package:zafe/src/services/desktop_update.dart';
import 'package:zafe/src/services/relaunch_guard.dart';

import 'support/update_ops.dart';

class _Updates extends DesktopUpdateNotifier {
  _Updates(this.start);

  final DesktopUpdate start;
  int relaunches = 0;
  Completer<void>? holds;

  @override
  DesktopUpdate build() => start;

  void now(DesktopUpdate next) => state = next;

  @override
  Future<void> relaunch(RelaunchWait? Function() waits) async {
    if (waits() != null) return;
    relaunches++;
    await holds?.future;
  }
}

class _Proposals extends ProposalsNotifier {
  @override
  ProposalsState build() => const ProposalsState();
}

class _Lock extends AppLockedNotifier {
  _Lock(this.locked);

  final bool locked;

  @override
  bool build() => locked;

  void open() => state = false;
}

const _ready = DesktopUpdate(
  phase: DesktopUpdatePhase.ready,
  ready: ReadyUpdate(version: '0.3.0', sha256: 'x'),
  checksUpdates: true,
);

DesktopUpdate _required({
  DesktopUpdatePhase phase = DesktopUpdatePhase.ready,
  UpdateMethod method = UpdateMethod.appImage,
}) => DesktopUpdate(
  phase: phase,
  ready: phase == DesktopUpdatePhase.ready ? _ready.ready : null,
  offer: updateOffer('0.3.0', method: method, mandatory: true),
  checksUpdates: true,
);

class _App {
  _App(this.updates, this.container, this.router);

  final _Updates updates;
  final ProviderContainer container;
  final GoRouter router;
}

Future<_App> _pump(
  WidgetTester tester,
  DesktopUpdate update, {
  bool locked = false,
}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  final updates = _Updates(update);
  final router = GoRouter(
    initialLocation: '/home',
    routes: [
      ShellRoute(
        builder: (_, _, child) => Column(
          children: [
            Expanded(child: child),
            const DeskUpdateLine(),
          ],
        ),
        routes: [
          for (final path in ['/home', '/send'])
            GoRoute(path: path, builder: (_, _) => const SizedBox.expand()),
          GoRoute(
            path: '/settings',
            builder: (_, _) => const DeskUpdateRow(version: '0.2.0'),
          ),
        ],
      ),
      GoRoute(path: '/export', builder: (_, _) => const SizedBox.expand()),
    ],
  );
  final container = ProviderContainer(
    overrides: [
      desktopUpdateProvider.overrideWith(() => updates),
      proposalsProvider.overrideWith(_Proposals.new),
      appLockedProvider.overrideWith(() => _Lock(locked)),
    ],
  );
  addTearDown(container.dispose);
  addTearDown(router.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router,
        builder: (_, child) => AppTheme(
          data: AppThemeData.light,
          child: Material(child: child),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return _App(updates, container, router);
}

void _desktopTest(String name, Future<void> Function(WidgetTester) body) =>
    testWidgets(name, (tester) async {
      try {
        await body(tester);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

void main() {
  _desktopTest('nothing shows until an update is ready', (tester) async {
    final app = await _pump(tester, const DesktopUpdate(checksUpdates: true));
    expect(find.text(kRelaunchToUpdate), findsNothing);
    app.updates.now(
      DesktopUpdate(
        phase: DesktopUpdatePhase.working,
        offer: updateOffer('0.3.0'),
        checksUpdates: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(kRelaunchToUpdate), findsNothing);
    app.updates.now(_ready);
    await tester.pumpAndSettle();
    expect(find.text(kRelaunchToUpdate), findsOneWidget);
    await tester.tap(find.text(kRelaunchToUpdate));
    await tester.pumpAndSettle();
    expect(app.updates.relaunches, 1);
  });

  _desktopTest('work under way dims the line and says what it waits for', (
    tester,
  ) async {
    final app = await _pump(tester, _ready);
    final work = Completer<void>();
    final held = app.container
        .read(relaunchGuardProvider)
        .hold(RelaunchWait.approving, () => work.future);
    await tester.pumpAndSettle();
    expect(find.text('After your approval'), findsOneWidget);
    await tester.tap(find.text(kRelaunchToUpdate), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(app.updates.relaunches, 0);
    work.complete();
    await held;
    await tester.pumpAndSettle();
    expect(find.text('After your approval'), findsNothing);
  });

  _desktopTest('a payment being written is never lost', (tester) async {
    final app = await _pump(tester, _ready);
    unawaited(app.router.push('/send'));
    app.container.read(relaunchGuardProvider).noteWriting(true);
    await tester.pumpAndSettle();
    expect(find.text('After the payment you\'re writing'), findsOneWidget);
    app.router.pop();
    await tester.pumpAndSettle();
    expect(find.text('After the payment you\'re writing'), findsNothing);
  });

  _desktopTest('nothing else can be clicked while it relaunches', (
    tester,
  ) async {
    final app = await _pump(tester, _ready);
    app.updates.holds = Completer();
    await tester.tap(find.text(kRelaunchToUpdate));
    await tester.pump();
    await tester.tap(find.text(kRelaunchToUpdate), warnIfMissed: false);
    await tester.pump();
    expect(app.updates.relaunches, 1);
    app.updates.holds!.complete();
    app.updates.holds = null;
    await tester.pumpAndSettle();
    await tester.tap(find.text(kRelaunchToUpdate));
    await tester.pumpAndSettle();
    expect(app.updates.relaunches, 2);
  });

  _desktopTest('a required update asks once, and only when ready', (
    tester,
  ) async {
    final app = await _pump(
      tester,
      _required(phase: DesktopUpdatePhase.working),
    );
    expect(find.text('Update Zafe to 0.3.0'), findsNothing);
    app.updates.now(_required());
    await tester.pumpAndSettle();
    expect(find.text('Update Zafe to 0.3.0'), findsOneWidget);
    expect(find.text('This update is required.'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    app.updates.now(_required());
    await tester.pumpAndSettle();
    expect(find.text('Update Zafe to 0.3.0'), findsNothing);
    expect(app.updates.relaunches, 0);
    expect(find.text(kRelaunchToUpdate), findsOneWidget);
  });

  _desktopTest('the required dialog uses the same rule as the line', (
    tester,
  ) async {
    final app = await _pump(tester, const DesktopUpdate());
    final work = Completer<void>();
    final held = app.container
        .read(relaunchGuardProvider)
        .hold(RelaunchWait.cancelling, () => work.future);
    app.updates.now(_required());
    await tester.pumpAndSettle();
    expect(find.text('Update Zafe to 0.3.0'), findsNothing);
    work.complete();
    await held;
    await tester.pumpAndSettle();
    expect(find.text('Update Zafe to 0.3.0'), findsOneWidget);
    await tester.tap(find.text(kRelaunchToUpdate).last);
    await tester.pumpAndSettle();
    expect(app.updates.relaunches, 1);
  });

  _desktopTest('the required dialog waits for the unlock', (tester) async {
    final app = await _pump(tester, _required(), locked: true);
    expect(find.text('Update Zafe to 0.3.0'), findsNothing);
    (app.container.read(appLockedProvider.notifier) as _Lock).open();
    await tester.pumpAndSettle();
    expect(find.text('Update Zafe to 0.3.0'), findsOneWidget);
  });

  _desktopTest('a required update for apt says how', (tester) async {
    await _pump(
      tester,
      _required(
        phase: DesktopUpdatePhase.available,
        method: UpdateMethod.systemUpdater,
      ),
    );
    expect(
      find.text(
        'This update is required. Zafe 0.3.0 is out. '
        'Update with your system updater.',
      ),
      findsOneWidget,
    );
  });

  _desktopTest('Settings shows the version and relaunches too', (tester) async {
    final app = await _pump(
      tester,
      DesktopUpdate(checkedAt: DateTime(2026), checksUpdates: true),
    );
    app.router.go('/settings');
    await tester.pumpAndSettle();
    expect(find.text('Zafe 0.2.0'), findsOneWidget);
    expect(find.text('Up to date'), findsOneWidget);
    expect(find.text(kCheckForUpdates), findsOneWidget);
    app.updates.now(_ready);
    await tester.pumpAndSettle();
    expect(find.text('Zafe 0.3.0 is ready'), findsOneWidget);
    await tester.tap(find.text(kRelaunchToUpdate).first);
    await tester.pumpAndSettle();
    expect(app.updates.relaunches, 1);
  });
}
