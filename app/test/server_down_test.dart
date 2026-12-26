import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Size, SizedBox;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/errors/sync_failure.dart';
import 'package:zafe/src/features/home/sync_status_screen.dart';
import 'package:zafe/src/features/settings/vault_server_screen.dart';
import 'package:zafe/src/providers/endpoints_provider.dart';
import 'package:zafe/src/providers/relay_move_provider.dart';
import 'package:zafe/src/providers/server_down_provider.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/vault.dart' show VaultSummary;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';

import 'support/desk_states.dart';
import 'support/desktop.dart';
import 'support/fakes.dart';
import 'support/moves.dart';
import 'support/payments.dart';

class _Api extends FakeApi {
  Object? zcashFails;

  @override
  Future<int> crateApiVaultChainTip({required String lightwalletdUrl}) async =>
      zcashFails == null ? tipHeight : throw zcashFails!;

  @override
  VaultSummary crateApiVaultVaultSummary({required List<int> material}) =>
      const VaultSummary(
        vaultId: vaultId,
        name: 'Grants',
        network: 'main',
        threshold: 2,
        members: [],
      );

  @override
  Future<rust.Balance> crateApiVaultOpsVaultBalance({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) async => throw relayDownError;
}

ZafeError _zcash(ZafeErrorKind kind) =>
    ZafeError(kind: kind, message: 'no', endpoint: ZafeEndpoint.lightwalletd);

final _start = DateTime(2026, 12, 26, 9);

DateTime _after(int minutes) => _start.add(Duration(minutes: minutes));

void _downSince(DateTime? at) => FakeApi.relayDownSince = at == null
    ? null
    : BigInt.from(at.millisecondsSinceEpoch ~/ 1000);

class _Seen extends ServerDownNotifier {
  @override
  Map<String, ServerDown> build() => {
    vaultId: ServerDown(
      since: _start,
      firstAnswer: _start,
      lastAnswer: _after(30),
    ),
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _Api();
  setUpAll(() => RustLib.initMock(api: api));
  setUp(() {
    emptyPreferences();
    api.zcashFails = null;
    _downSince(_start);
  });
  tearDown(() => FakeApi.relayDownSince = null);

  ProviderContainer start() {
    final c = ProviderContainer(
      overrides: [endpointsProvider.overrideWith(FakeEndpoints.new)],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<bool> failsAt(ProviderContainer c, int minutes) async {
    await c
        .read(serverDownProvider.notifier)
        .compareWithZcash(vaultId, at: _after(minutes));
    return c.read(serverDownProvider)[vaultId]?.isTheServer ?? false;
  }

  group('evidence', () {
    test('a dead server: only once the Zcash server has answered beside it for '
        'half an hour', () async {
      final c = start();
      expect(await failsAt(c, 0), isFalse);
      expect(await failsAt(c, 29), isFalse);
      expect(await failsAt(c, 30), isTrue);
    });

    test(
      'a sync that fails at the vault\'s server asks the Zcash one',
      () async {
        final c = ProviderContainer(
          overrides: [
            vaultBootstrapProvider.overrideWithValue(
              VaultBootstrap(
                activeId: vaultId,
                vaults: [
                  StoredVault(
                    id: vaultId,
                    identity: Uint8List(32),
                    material: Uint8List(32),
                  ),
                ],
              ),
            ),
          ],
        );
        addTearDown(c.dispose);
        await c.read(vaultProvider.notifier).sync();
        await pumpEventQueue();
        expect(c.read(serverDownProvider).values.single.since, _start);
      },
    );

    test('bad Wi-Fi: nothing answers, so hours prove nothing', () async {
      final c = start();
      api.zcashFails = _zcash(ZafeErrorKind.network);
      expect(await failsAt(c, 0), isFalse);
      expect(await failsAt(c, 300), isFalse);
      api.zcashFails = null;
      expect(await failsAt(c, 301), isFalse, reason: 'the clock starts here');
    });

    test('a Wi-Fi sign-in page answers for nobody', () async {
      final c = start();
      api.zcashFails = _zcash(ZafeErrorKind.tls);
      expect(await failsAt(c, 0), isFalse);
      expect(await failsAt(c, 60), isFalse);
    });

    test('Tor down: neither is asked past it', () async {
      final c = start();
      api.zcashFails = const ZafeError(
        kind: ZafeErrorKind.torFailed,
        message: 'no',
        endpoint: ZafeEndpoint.none,
      );
      expect(await failsAt(c, 0), isFalse);
      expect(await failsAt(c, 60), isFalse);
      final shown = homeSyncFailure(
        syncError: api.zcashFails,
        relayError: relayDownError,
      )!;
      expect(shown.kind, SyncFailureKind.torFailed);
      expect(shown.canMoveRelay, isFalse);
    });

    test('right after a restart: what was seen before still counts', () async {
      await failsAt(start(), 0);
      expect(await failsAt(start(), 45), isTrue);
    });

    test(
      'right after a restart: a phone that was off proves nothing',
      () async {
        expect(await failsAt(start(), 600), isFalse);
      },
    );

    test('a saved time that makes no sense starts again', () async {
      for (final first in ['soon', '0']) {
        await (await SharedPreferences.getInstance()).setStringList(
          serverDownKey(vaultId),
          ['${_start.millisecondsSinceEpoch}', first],
        );
        final c = start();
        expect(await failsAt(c, 40), isFalse, reason: first);
        expect(await failsAt(c, 70), isTrue, reason: first);
      }
    });

    test('a server that came back in between starts again', () async {
      final c = start();
      await failsAt(c, 0);
      _downSince(null);
      expect(await failsAt(c, 40), isFalse);
      _downSince(_after(50));
      expect(await failsAt(c, 50), isFalse);
      expect(await failsAt(c, 80), isTrue);
    });
  });

  Future<String> status(WidgetTester tester, {required bool isServer}) async {
    await pumpRoute(
      tester,
      location: '/status',
      size: const Size(600, 2400),
      routes: {'/status': (_) => const SyncStatusScreen()},
      overrides: [
        ...vaultOverrides(
          items: const [],
          calls: [],
          relayError: relayDownError,
        ),
        relayMoveProvider.overrideWith(() => FakeMoves([])),
        if (isServer) serverDownProvider.overrideWith(_Seen.new),
      ],
    );
    await settleTaps(tester);
    return shownText(tester);
  }

  testWidgets('one failure on a phone: check your connection', (tester) async {
    final shown = await status(tester, isServer: false);
    expect(shown, contains('Check your connection.'));
    expect(shown, isNot(contains('Move to another server')));
  });

  testWidgets('a dead server on a phone: ask first, then move', (tester) async {
    final shown = await status(tester, isServer: true);
    expect(shown, isNot(contains('Check your connection.')));
    expect(
      shown.indexOf('Ask another signer if theirs works.'),
      lessThan(shown.indexOf('Move to another server')),
    );
    expect(shown, contains('Move to another server'));
  });

  testWidgets('the Server screen always has the move, asking first', (
    tester,
  ) async {
    await pumpRoute(
      tester,
      location: '/vault-server',
      size: const Size(600, 2400),
      routes: {'/vault-server': (_) => const VaultServerScreen()},
      overrides: [
        ...vaultOverrides(
          items: const [],
          calls: [],
          relayError: relayDownError,
        ),
        serverOf('relay.dao.org'),
        relayMoveProvider.overrideWith(() => FakeMoves([])),
      ],
    );
    await settleTaps(tester);
    final shown = shownText(tester);
    expect(shown, contains('First ask another signer if theirs works.'));
    expect(shown, contains('Move to another server'));
  });

  testWidgets('the same on a computer', (tester) async {
    onLinux();
    addTearDown(tester.view.reset);
    try {
      for (final isServer in [false, true]) {
        await pumpDesk(
          tester,
          path: '/status',
          overrides: [
            ...deskWith(relayError: relayDownError),
            if (isServer) serverDownProvider.overrideWith(_Seen.new),
          ],
        );
        final shown = shownText(tester);
        expect(shown.contains('Check your connection.'), !isServer);
        expect(shown.contains('Move the vault to another server'), isServer);
        expect(shown.contains('Ask another signer'), isServer);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
