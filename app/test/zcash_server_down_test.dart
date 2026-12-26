import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/home/sync_status_screen.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'desk_pages_test.dart' show desk;
import 'support/desk_states.dart';
import 'support/desktop.dart';
import 'support/fakes.dart';

const _pick = 'Pick another Zcash server';

ZafeError _zcashServer(ZafeErrorKind kind) => ZafeError(
  kind: kind,
  message: 'connection refused',
  endpoint: ZafeEndpoint.lightwalletd,
);

class _JustCreated extends FakeVaultState {
  _JustCreated({super.error});

  @override
  rust.Balance? get balance => null;

  @override
  Map<String, DateTime> get syncedAt => const {};
}

const _said = {
  ZafeErrorKind.network: (
    'Can\'t reach the Zcash server',
    'The balance shows once it answers.',
  ),
  ZafeErrorKind.networkTimeout: (
    'The Zcash server isn\'t responding',
    'The balance shows once it answers.',
  ),
  ZafeErrorKind.tls: (
    'Secure connection failed',
    'Zafe won\'t use a server it can\'t verify.',
  ),
  ZafeErrorKind.wrongNetwork: (
    'The Zcash server is on another network',
    'serves a different network',
  ),
  ZafeErrorKind.serverBehind: (
    'The Zcash server is behind',
    'pick another server',
  ),
};

void main() {
  setUpAll(mockBridge);

  Future<void> pumpPhone(WidgetTester tester, Object error, String path) async {
    SharedPreferences.setMockInitialValues({});
    await pumpRoute(
      tester,
      location: path,
      size: const Size(600, 2600),
      routes: {
        '/home': (_) => HomeView(onRefresh: () async {}),
        '/status': (_) => const SyncStatusScreen(),
        '/zcash-server': (_) => const Text('ZCASH SERVERS'),
      },
      overrides: [
        ...vaultOverrides(
          items: const [],
          calls: [],
          vault: _JustCreated(error: error),
        ),
        ...homeOverrides(),
      ],
    );
    await settleTaps(tester);
  }

  for (final MapEntry(key: kind, value: (title, body)) in _said.entries) {
    testWidgets('a new vault on a phone, ${kind.name}: Home says so', (
      tester,
    ) async {
      await pumpPhone(tester, _zcashServer(kind), '/home');
      final shown = shownText(tester);
      expect(shown, contains(title));
      expect(shown, contains(body));
      expect(shown, isNot(contains('No connection')));
      await tester.tap(find.text(_pick));
      await settleTaps(tester);
      expect(find.text('ZCASH SERVERS'), findsOneWidget);
    });

    desk('a new vault on a computer, ${kind.name}: the strip says so', (
      tester,
    ) async {
      await pumpDesk(
        tester,
        path: '/home',
        overrides: deskWith(vault: _JustCreated(error: _zcashServer(kind))),
      );
      expect(find.textContaining(title), findsWidgets);
      expect(find.textContaining(body), findsWidgets);
      expect(find.textContaining('No connection'), findsNothing);
      expect(find.text(_pick), findsOneWidget);
    });
  }

  testWidgets('the Status page of a new vault offers another Zcash server', (
    tester,
  ) async {
    await pumpPhone(tester, _zcashServer(ZafeErrorKind.network), '/status');
    await tester.tap(find.text('Zcash server').last);
    await settleTaps(tester);
    expect(find.text('ZCASH SERVERS'), findsOneWidget);
  });
}
