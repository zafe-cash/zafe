import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/storage/vault_summaries.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/notifications/vault_watch.dart';
import 'package:zafe/src/rust/api/error.dart';

import 'package:zafe/src/features/payments/payment_page_model.dart'
    show zecText;
import 'package:zafe/src/notifications/notice_board.dart';
import 'package:zafe/src/notifications/notice_route.dart';
import 'package:zafe/src/notifications/notices.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/unapproved_spends_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' show MoneyOut;

import 'support/old_phone.dart';
import 'support/payments.dart' show spent, zat;

const _fork = ZafeError(
  kind: ZafeErrorKind.relayForked,
  message: 'another history',
  endpoint: ZafeEndpoint.relay,
);

const _noNetwork = ZafeError(
  kind: ZafeErrorKind.network,
  message: 'no route',
  endpoint: ZafeEndpoint.relay,
);

const _left = 'Money left a vault';
const _cannotCheck = 'Zafe can\'t check a vault';

class _Board implements NoticeBoard {
  final told = <String>[];
  final shown = <int>{};

  @override
  Future<void> show(
    String vaultId,
    Notice notice, {
    bool isSilent = false,
  }) async {
    told.add(notice.locked.title);
    shown.add(noticeId(vaultId, notice.item));
  }

  @override
  Future<Set<int>> showing() async => {...shown};

  @override
  Future<void> remove(int id) async => shown.remove(id);
}

void main() {
  late OldPhone phone;

  setUpAll(() async => phone = await OldPhone.start());
  tearDownAll(() => phone.dispose());

  Future<void> check({List<String> spends = const [], Object? logError}) async {
    phone.api
      ..unapproved = [for (final txid in spends) spent(txid)]
      ..logError = logError;
    phone.notified.clear();
    await checkVaultAndNotify();
  }

  test('money leaving is told, not judged, when the history fails', () async {
    await phone.updatedFrom0131(vaults: [], active: 'new', alsoNew: true);
    await check();
    expect(phone.notified, isEmpty);
    await check(spends: ['ab'], logError: _fork);
    expect(phone.notified, ['New fund: money left']);
    await check(spends: ['ab'], logError: _fork);
    expect(phone.notified, isEmpty);
    await check(spends: ['ab']);
    expect(phone.notified, [
      'New fund: a payment was sent without approval in Zafe',
    ]);
  });

  test('a check never writes keys, so the app\'s newer ones stay', () async {
    await phone.updatedFrom0131(vaults: [], active: 'new', alsoNew: true);
    const key = 'zafe_vault_${newVaultId}_material';
    final before = phone.api.store[key]!;
    final newer = base64Encode([4, 9]);
    phone.api
      ..checked.clear()
      ..updatedMaterial = Uint8List.fromList([4, 1])
      ..afterRead = (read) {
        if (read != key || phone.api.checked.isEmpty) return;
        phone.api.store[key] = newer;
      };
    addTearDown(() {
      phone.api
        ..updatedMaterial = null
        ..afterRead = null;
    });
    await check();
    expect(phone.api.checked, isNotEmpty);
    expect(phone.api.store[key], anyOf(before, newer));
  });

  test('a join left behind lights the dot when its words are here', () async {
    await phone.updatedFrom0131(vaults: [], active: 'new', alsoNew: true);
    await ZafeSecureStore.instance.add(
      id: 'joining',
      identity: Uint8List(32),
      invite: 'zafe-join-v2:00',
    );
    await check();
    expect((await VaultSummaries.read('joining')).actionable, 0);
    phone.api.joinWords = 'one two three';
    addTearDown(() => phone.api.joinWords = null);
    await check();
    expect(await VaultSummaries.anyWaiting(['joining']), isTrue);
  });

  test('a restart leaves an unfinished join and opens the vault', () async {
    await phone.updatedFrom0131(
      vaults: [],
      alsoNew: true,
      prefs: {kActiveVaultKey: 'joining'},
    );
    await ZafeSecureStore.instance.add(
      id: 'joining',
      identity: Uint8List(32),
      invite: 'zafe-join-v2:00',
    );
    final app = await phone.launch();
    addTearDown(app.dispose);
    expect(app.read(vaultProvider).activeId, newVaultId);
    expect(app.read(vaultProvider).vaults, hasLength(2));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(kActiveVaultKey), newVaultId);
  });

  test('the system log never names a vault', () async {
    final said = <String>[];
    final before = debugPrint;
    debugPrint = (message, {wrapWidth}) => said.add('$message');
    try {
      await phone.updatedFrom0131(vaults: [], active: 'new', alsoNew: true);
      await check();
      await check(logError: _fork);
    } finally {
      debugPrint = before;
    }
    expect(said, isNotEmpty);
    for (final line in said) {
      expect(line, isNot(contains('New fund')));
      expect(line, isNot(contains(newVaultId)));
    }
  });

  group('without the history', () {
    var board = _Board();
    var day = DateTime.utc(2026, 12, 1, 9);

    Future<void> look({
      List<String> out = const [],
      Object? error,
      Object? chainError,
      Duration later = Duration.zero,
    }) async {
      day = day.add(later);
      phone.api
        ..unapproved = const []
        ..moneyOut = [
          for (final txid in out) MoneyOut(txid: txid, leftZat: zat(1)),
        ]
        ..logError = error
        ..overviewError = error
        ..chainError = chainError;
      board.told.clear();
      await checkVaultAndNotify(now: () => day);
    }

    tearDown(() => noticeBoard = const SystemNoticeBoard());

    setUp(() async {
      noticeBoard = board = _Board();
      day = DateTime.utc(2026, 12, 1, 9);
      await phone.updatedFrom0131(vaults: [], active: 'new', alsoNew: true);
    });

    test('money that left is told at once, once', () async {
      await look(out: ['aa']);
      expect(board.told, isEmpty);
      await look(out: ['aa'], error: _fork);
      expect(board.told, isEmpty);
      await look(out: ['aa', 'bb'], error: _fork);
      expect(board.told, [_left]);
      await look(out: ['aa', 'bb'], error: _fork);
      expect(board.told, isEmpty);
      await look(out: ['aa', 'bb']);
      expect(board.told, isEmpty);
      expect(board.shown, isEmpty);
    });

    test('what left before the first check is not news', () async {
      await look(out: ['aa'], error: _fork);
      expect(board.told, isEmpty);
    });

    test('a vault Zafe can\'t check for 3 days is told once', () async {
      const aDay = Duration(days: 1);
      await look();
      await look(error: _fork);
      await look(error: _fork, later: aDay);
      await look(error: _fork, later: aDay);
      expect(board.told, isEmpty);
      await look(error: _fork, later: aDay);
      expect(board.told, [_cannotCheck]);
      await look(error: _fork, later: aDay);
      expect(board.told, isEmpty);
      await look(later: aDay);
      expect(board.shown, isEmpty);
      await look(error: _fork, later: aDay);
      await look(error: _fork, later: aDay * 2);
      expect(board.told, isEmpty);
      await look(error: _fork, later: aDay);
      expect(board.told, [_cannotCheck]);
    });

    test('days without a connection don\'t count', () async {
      const aDay = Duration(days: 1);
      await look();
      for (var i = 0; i < 6; i++) {
        await look(error: _noNetwork, chainError: _noNetwork, later: aDay);
        expect(board.told, isEmpty);
      }
    });

    test('days when only the vault\'s server is away do count', () async {
      const aDay = Duration(days: 1);
      await look();
      for (var i = 0; i < 3; i++) {
        await look(error: _noNetwork, later: aDay);
        expect(board.told, isEmpty);
      }
      await look(error: _noNetwork, later: aDay);
      expect(board.told, [_cannotCheck]);
    });
  });

  group('the open app', () {
    var board = _Board();
    const aDay = Duration(days: 1);
    final day = DateTime.utc(2026, 12, 1, 9);
    final binding = TestWidgetsFlutterBinding.ensureInitialized();

    Future<void> look(int days) async {
      await checkVaultAndNotify(now: () => day.add(aDay * days));
    }

    Future<void> refreshApp({
      required AppLifecycleState state,
      bool Function()? until,
    }) async {
      binding.handleAppLifecycleStateChanged(state);
      final app = await phone.launch();
      app.listen(proposalsProvider, (_, _) {});
      app.listen(unapprovedSpendsProvider, (_, _) {});
      await app.read(proposalsProvider.notifier).refresh();
      await app.read(unapprovedSpendsProvider.notifier).refresh();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      for (var i = 0; i < 200 && !(until?.call() ?? true); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      app.dispose();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }

    setUp(() async {
      noticeBoard = board = _Board();
      await phone.updatedFrom0131(vaults: [], active: 'new', alsoNew: true);
      phone.api
        ..unapproved = const []
        ..moneyOut = const []
        ..overviewError = null
        ..chainError = null
        ..logError = null;
      await look(0);
      phone.api.logError = _noNetwork;
    });

    tearDown(() => noticeBoard = const SystemNoticeBoard());

    test('a balance from the copy doesn\'t restart the 3 days', () async {
      for (var i = 0; i < 3; i++) {
        await look(i);
        await refreshApp(state: AppLifecycleState.resumed);
      }
      expect(board.told, isEmpty);
      await look(3);
      expect(board.told, [_cannotCheck]);
      await refreshApp(state: AppLifecycleState.resumed);
      expect(board.shown, isNotEmpty);
    });

    test('reading the history in view takes the notice away', () async {
      for (var i = 0; i < 4; i++) {
        await look(i);
      }
      expect(board.told, [_cannotCheck]);
      phone.api.logError = null;
      await refreshApp(state: AppLifecycleState.inactive);
      expect(board.shown, isNotEmpty);
      await refreshApp(
        state: AppLifecycleState.resumed,
        until: () => board.shown.isEmpty,
      );
      expect(board.shown, isEmpty);
    });
  });

  test('both open what Status says', () {
    for (final item in [leftItem('aa'), NoticeKind.unchecked.prefix]) {
      expect(routeOfNotice(item), (tab: '/home', page: '/status'));
    }
  });

  test('a hidden amount stays out, and the locked text names no vault', () {
    Notice notice({required bool hideAmounts}) => leftUnchecked(
      [MoneyOut(txid: 'aa', leftZat: zat(1))],
      vaultName: 'Grants',
      hideAmounts: hideAmounts,
    ).single.notice!;
    expect('${notice(hideAmounts: false).full}', contains(zecText(zat(1))));
    expect(
      '${notice(hideAmounts: true).full}',
      isNot(contains(zecText(zat(1)))),
    );
    for (final told in [
      notice(hideAmounts: false),
      cannotCheck('Grants').notice!,
    ]) {
      expect('${told.locked}', isNot(contains('Grants')));
      expect('${told.locked}', isNot(contains(zecText(zat(1)))));
    }
  });
}
