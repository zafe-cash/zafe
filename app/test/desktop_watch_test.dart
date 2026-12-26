import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/app.dart';
import 'package:zafe/src/core/platform/desktop_window.dart';
import 'package:zafe/src/core/storage/vault_summaries.dart';
import 'package:zafe/src/core/storage/zafe_paths.dart';
import 'package:zafe/src/notifications/notice_board.dart';
import 'package:zafe/src/notifications/notices.dart';
import 'package:zafe/src/notifications/told_store.dart';
import 'package:zafe/src/notifications/vault_watch.dart' show notificationTaps;
import 'package:zafe/src/providers/device_lock_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart' show kActiveVaultKey;
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' show MyVote, ProposalStage;

import 'support/old_phone.dart';
import 'support/proposals.dart';

class _Shown extends LinuxFlutterLocalNotificationsPlugin {
  _Shown(this.titles);
  final List<String> titles;

  @override
  Future<bool?> initialize({
    required LinuxInitializationSettings settings,
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
  }) async => true;

  @override
  Future<void> show({
    required int id,
    String? title,
    String? body,
    LinuxNotificationDetails? notificationDetails,
    String? payload,
  }) async {
    titles.add('$title $body');
    up[id] = id;
  }

  final up = <int, int>{};

  @override
  Future<void> cancel({required int id}) async => up.remove(id);

  @override
  Future<Map<int, int>> getSystemIdMap() async => up;
}

const _tray = 'hidden to the tray';

const _states = <String, (List<AppLifecycleState>, bool)>{
  'behind another window': ([AppLifecycleState.inactive], false),
  'minimised': ([AppLifecycleState.inactive, AppLifecycleState.hidden], false),
  _tray: ([AppLifecycleState.inactive, AppLifecycleState.hidden], false),
  'reported in front but not focused': ([], false),
};

Future<void> _finish(WidgetTester tester, Future<void> Function() work) async {
  var isDone = false;
  await tester.runAsync(() async {
    unawaited(work().whenComplete(() => isDone = true));
  });
  for (var i = 0; i < 6000 && !isDone; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(isDone, isTrue);
}

void main() {
  late OldPhone computer;
  var isFocused = true;
  final windowCalls = <String>[];
  final trayIcons = <String>[];
  late final _Shown shown;
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    computer = await OldPhone.start();
    FlutterLocalNotificationsPlatform.instance = shown = _Shown(
      computer.notified,
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (call) async {
        windowCalls.add(call.method);
        return switch (call.method) {
          'isFocused' => isFocused,
          'isMinimized' => false,
          _ => null,
        };
      },
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('tray_manager'),
      (call) async {
        if (call.method == 'setIcon') {
          trayIcons.add('${(call.arguments as Map)['iconPath']}');
        }
        return null;
      },
    );
  });
  tearDownAll(() => computer.dispose());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> untilTold(
    WidgetTester tester,
    String vaultId,
    bool Function(Told told) isIt,
  ) async {
    final dir = Directory((await ZafePaths.get()).vaultDir(vaultId));
    bool isThere = false;
    for (var i = 0; i < 1000 && !isThere; i++) {
      final told = await tester.runAsync(ToldStore(dir).read);
      isThere = told != null && isIt(told);
      if (!isThere) await settle(tester);
    }
    expect(isThere, isTrue, reason: 'recorded as seen');
  }

  bool hasP1(Told told) => told.items.keys.any((item) => item.contains('p1'));

  Future<void> see(
    WidgetTester tester,
    Iterable<AppLifecycleState> states, {
    required bool focused,
  }) async {
    isFocused = focused;
    await tester.runAsync(() async {
      states.forEach(binding.handleAppLifecycleStateChanged);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await settle(tester);
  }

  Future<void> leave(WidgetTester tester, String state) {
    final (steps, focused) = _states[state]!;
    if (state == _tray) DesktopWindow.instance.onWindowClose();
    return see(tester, steps, focused: focused);
  }

  Future<void> comeBack(WidgetTester tester, String state) {
    if (state == _tray) DesktopWindow.instance.onTrayIconMouseDown();
    return see(tester, [
      for (final step in _states[state]!.$1.reversed.skip(1)) step,
      AppLifecycleState.resumed,
    ], focused: true);
  }

  Future<ProviderContainer> open(
    WidgetTester tester, {
    bool isLinked = false,
  }) async {
    VaultSummaries.forgetQueue();
    ToldStore.forgetTurns();
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    computer.api.proposals = const [];
    isFocused = true;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = (await tester.runAsync(() async {
      await computer.updatedFrom0131(
        vaults: [],
        active: 'new',
        alsoNew: true,
        alsoLinked: isLinked,
        prefs: {
          kKeepRunningKey: true,
          if (isLinked) kActiveVaultKey: linkedVaultId,
        },
      );
      return computer.launch();
    }))!;
    container.read(appLockedProvider.notifier).unlock();
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ZafeApp()),
    );
    await untilTold(
      tester,
      isLinked ? linkedVaultId : newVaultId,
      (told) => told.kinds.isNotEmpty,
    );
    await settle(tester);
    return container;
  }

  Future<void> close(WidgetTester tester, ProviderContainer container) async {
    await see(tester, [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ], focused: true);
    final dir = Directory((await ZafePaths.get()).vaultDir(newVaultId));
    await _finish(
      tester,
      () => ToldStore(dir).change((told) async => told ?? const Told()),
    );
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.pump(const Duration(minutes: 1));
    noticeBoard = const SystemNoticeBoard();
    debugDefaultTargetPlatformOverride = null;
  }

  Future<List<String>> check(WidgetTester tester) async {
    computer.notified.clear();
    await _finish(tester, DesktopWindow.instance.check);
    return [...computer.notified];
  }

  for (final state in _states.keys) {
    testWidgets('$state: the open vault notifies, once', (tester) async {
      final container = await open(tester);
      await leave(tester, state);
      computer.api.proposals = [proposal('p1')];
      expect(await check(tester), [startsWith('New fund: ')]);
      expect(await check(tester), isEmpty, reason: 'still away');
      await comeBack(tester, state);
      expect(await check(tester), isEmpty, reason: 'back in front');
      await leave(tester, state);
      expect(await check(tester), isEmpty, reason: 'away again');
      await close(tester, container);
    });
  }

  testWidgets('in front: the open vault stays quiet, and later too', (
    tester,
  ) async {
    final container = await open(tester);
    computer.api.proposals = [proposal('p1')];
    expect(await check(tester), isEmpty);
    await _finish(tester, container.read(proposalsProvider.notifier).refresh);
    await untilTold(tester, newVaultId, hasP1);
    await leave(tester, 'minimised');
    expect(await check(tester), isEmpty, reason: 'it was on screen');
    await close(tester, container);
  });

  testWidgets('locked: it notifies without the vault or the amount', (
    tester,
  ) async {
    final container = await open(tester);
    container.read(appLockedProvider.notifier).lock();
    computer.api.proposals = [proposal('p1')];
    final told = await check(tester);
    expect(told, hasLength(1));
    expect(told.single, isNot(contains('New fund')));
    expect(told.single, isNot(contains('1.5')));
    await tester.runAsync(() async {
      container.read(appLockedProvider.notifier).unlock();
    });
    await settle(tester);
    expect(await check(tester), isEmpty, reason: 'unlocked, in front');
    await leave(tester, 'behind another window');
    expect(await check(tester), isEmpty);
    await close(tester, container);
  });

  testWidgets('what came in behind and was then looked at never notifies', (
    tester,
  ) async {
    final container = await open(tester);
    await tester.tap(find.text('Settings').first);
    await settle(tester);
    await leave(tester, 'behind another window');
    computer.api.proposals = [proposal('p1')];
    await _finish(tester, container.read(proposalsProvider.notifier).refresh);
    await comeBack(tester, 'behind another window');
    await untilTold(tester, newVaultId, hasP1);
    await leave(tester, 'behind another window');
    expect(await check(tester), isEmpty);
    await close(tester, container);
  });

  testWidgets('a linked computer tells of a request and where to approve it', (
    tester,
  ) async {
    final container = await open(tester, isLinked: true);
    await leave(tester, 'behind another window');
    computer.api.proposals = [proposal('p1')];
    final told = await check(tester);
    expect(
      told.where((t) => t.startsWith('Linked fund: ')).single,
      endsWith('Approve on your phone.'),
    );
    expect(told.where((t) => t.startsWith('New fund: ')), hasLength(1));
    await close(tester, container);
  });

  testWidgets('locked, a linked computer names no vault and no amount', (
    tester,
  ) async {
    final container = await open(tester, isLinked: true);
    container.read(appLockedProvider.notifier).lock();
    computer.api.proposals = [proposal('p1')];
    final told = await check(tester);
    expect(
      told,
      contains('A payment needs your approval Approve on your phone.'),
    );
    for (final text in told) {
      expect(text, isNot(anyOf(contains('fund'), contains('1.5'))));
    }
    await close(tester, container);
  });

  testWidgets('a settled notice is taken away, and the dot with it', (
    tester,
  ) async {
    final container = await open(tester);
    await tester.runAsync(DesktopWindow.instance.start);
    await leave(tester, 'behind another window');
    shown.up.clear();
    computer.api.proposals = [proposal('p1'), proposal('p2')];
    await check(tester);
    expect(shown.up, hasLength(2));
    expect(trayIcons.last, contains('tray_icon_dot.'));
    computer.api.proposals = [
      proposal('p1', myVote: MyVote.approved),
      proposal('p2'),
    ];
    await check(tester);
    expect(shown.up.keys, [noticeId(newVaultId, 'p2')]);
    expect(trayIcons.last, contains('tray_icon_dot.'));
    computer.api.proposals = [
      proposal('p1', stage: ProposalStage.cancelled, canceller: 'aa'),
      proposal('p2', myVote: MyVote.approved),
    ];
    await check(tester);
    expect(shown.up, isEmpty);
    expect(trayIcons.last, contains('tray_icon.'));
    await close(tester, container);
  });

  testWidgets('once unlinked, nothing waits here and nothing is told', (
    tester,
  ) async {
    final container = await open(tester, isLinked: true);
    await leave(tester, 'behind another window');
    computer.api.linkedFails = const ZafeError(
      kind: ZafeErrorKind.unlinked,
      message: '',
      endpoint: ZafeEndpoint.relay,
    );
    addTearDown(() => computer.api.linkedFails = null);
    computer.api.proposals = [proposal('p1', myVote: MyVote.approved)];
    expect(await check(tester), isEmpty);
    expect(
      (await tester.runAsync(() => VaultSummaries.anyWaiting([linkedVaultId]))),
      isFalse,
    );
    await close(tester, container);
  });

  testWidgets('a click on a notification brings the window up', (tester) async {
    await tester.runAsync(DesktopWindow.instance.start);
    windowCalls.clear();
    notificationTaps.value = notificationPayload(newVaultId, 'p1');
    for (var i = 0; i < 1000 && !windowCalls.contains('focus'); i++) {
      await settle(tester);
    }
    expect(windowCalls, containsAllInOrder(['show', 'focus']));
    notificationTaps.value = null;
  });
}
