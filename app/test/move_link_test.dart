import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/core/widgets/scan_qr.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/features/relay_move/move_link.dart';
import 'package:zafe/src/features/relay_move/move_link_screens.dart';
import 'package:zafe/src/features/relay_move/relay_move_screen.dart';
import 'package:zafe/src/features/settings/vault_server_screen.dart';
import 'package:zafe/src/providers/relay_move_provider.dart';
import 'package:zafe/src/providers/server_down_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/providers/vault_relay.dart';
import 'package:zafe/src/rust/api/relay_move.dart';
import 'package:zafe/src/rust/api/vault.dart' show HeldIds, VaultRelaySettings;
import 'package:zafe/src/services/invite_links.dart';

import 'support/desk_states.dart';
import 'support/desktop.dart';
import 'support/fakes.dart';
import 'support/moves.dart';
import 'support/payments.dart';

final _since = DateTime(2026, 12, 21, 9, 30);

class _Dead extends ServerDownNotifier {
  @override
  Map<String, ServerDown> build() => {
    vaultId: ServerDown(
      since: _since,
      firstAnswer: _since,
      lastAnswer: _since.add(kServerDownFor),
    ),
  };
}

void main() {
  setUpAll(mockBridge);
  setUp(() {
    emptyPreferences();
    FakeApi.held['2'] = const HeldIds(current: 'other', earlier: ['before']);
  });
  tearDown(() {
    FakeApi.held.clear();
    moveLinks.value = null;
  });

  Future<GoRouter> desk(
    WidgetTester tester, {
    String path = '/home',
    required FakeVault Function() notifier,
  }) => pumpDesk(
    tester,
    size: const Size(1280, 900),
    path: path,
    overrides: [
      ...deskWith(notifier: notifier),
      relayMoveProvider.overrideWith(() => FakeMoves([])),
    ],
  );

  testWidgets('an opened link leads to the page that asks to move', (
    tester,
  ) async {
    onLinux();
    addTearDown(tester.view.reset);
    try {
      final vaults = SwitchingVault();
      final router = await desk(tester, notifier: () => vaults);
      moveLinks.value = moveLinkTo(vaultId);
      await settleDesk(tester);
      expect(vaults.switched, isEmpty, reason: 'the vault is open already');
      expect(router.state.uri.path, '/vault-server/follow');
      expect(shownText(tester), contains('to relay.dao.org?'));
      router.pop();
      await settleDesk(tester);
      moveLinks.value = moveLinkTo('before');
      await settleDesk(tester);
      expect(vaults.switched, ['other'], reason: 'found by an earlier id');
      expect(router.state.uri.path, '/vault-server/follow');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a link that leads nowhere says why', (tester) async {
    onLinux();
    addTearDown(tester.view.reset);
    try {
      final router = await desk(tester, notifier: SwitchingVault.new);
      moveLinks.value = moveLinkTo('unknown');
      await settleDesk(tester);
      expect(router.state.uri.path, '/home');
      expect(shownText(tester), contains('isn\'t on this computer'));
      moveLinks.value = 'https://zafe.cash/move-server#cut';
      await settleDesk(tester);
      expect(shownText(tester), contains(kDamagedMoveLink));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test('a computer that only watches says where to open it', () {
    String? said(StoredVault vault) => moveLinkProblem(
      VaultState(vaults: [vault]),
      readMoveLink(moveLinkTo(vault.id)),
    );
    final some = Uint8List(32);
    expect(
      said(StoredVault(id: 'v', view: some)),
      contains('Only a signer\'s own device'),
    );
    expect(
      said(StoredVault(id: 'v', identity: some)),
      contains('haven\'t finished joining'),
    );
    expect(said(StoredVault(id: 'v', material: some)), isNull);
  });

  Future<List<String>> phone(
    WidgetTester tester, {
    RelayMoveStatus? moving,
    String location = '/vault-server',
    Object? relayError,
  }) async {
    final calls = <String>[];
    await pumpRoute(
      tester,
      location: location,
      size: const Size(600, 2400),
      routes: {
        '/vault-server': (_) => const VaultServerScreen(),
        '/vault-server/link': (_) => const EnterMoveLinkScreen(),
        '/vault-server/link/scan': (_) => const Text('SCANNER'),
        '/vault-server/moved': (_) => const VaultMovedScreen(),
        '/vault-server/follow': (GoRouterState s) =>
            FollowMoveScreen(link: s.uri.queryParameters['link']!),
        '/home': (_) => const Text('HOME'),
      },
      overrides: [
        ...vaultOverrides(
          items: const [],
          calls: calls,
          notifier: SwitchingVault.new,
          relayError: relayError,
        ),
        activeVaultRelayProvider.overrideWithValue(
          const VaultRelaySettings(
            url: 'https://relay.dao.org',
            label: 'label',
            hasCreateToken: false,
          ),
        ),
        relayMoveProvider.overrideWith(() => FakeMoves(calls, status: moving)),
      ],
    );
    await settleTaps(tester);
    return calls;
  }

  testWidgets('the Server screen takes a pasted link to the move', (
    tester,
  ) async {
    await phone(tester);
    await tester.tap(find.text(kHaveMoveLink));
    await settleTaps(tester);
    await tester.enterText(find.byType(EditableText), 'https://x.org/hello');
    await tester.pump();
    expect(find.text(kDamagedMoveLink), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await settleTaps(tester);
    expect(find.byType(FollowMoveScreen), findsNothing);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? {'text': 'Open this:\n${moveLinkTo(vaultId)}'}
          : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.tap(find.text('Paste'));
    await tester.pump();
    expect(find.text(kDamagedMoveLink), findsNothing);
    await tester.tap(find.text('Continue'));
    await settleTaps(tester);
    expect(find.byType(FollowMoveScreen), findsOneWidget);
  });

  testWidgets('with the server down the mover is told to send the link', (
    tester,
  ) async {
    await phone(tester, moving: moveStatus(), relayError: relayDownError);
    final shown = shownText(tester);
    expect(shown, contains('Send them the link'));
    expect(shown, isNot(contains('They see the move in Zafe')));
    expect(find.byType(ScanQr), findsOneWidget);
  });

  testWidgets('a signer with the server down hears a move may be on', (
    tester,
  ) async {
    await phone(tester, relayError: relayDownError);
    expect(find.textContaining(kMayHaveStarted), findsOneWidget);
  });

  testWidgets('a signer with their own move leaves it for the other one', (
    tester,
  ) async {
    final other = moveLinkTo(vaultId, host: 'relay.guild.org');
    final calls = await phone(
      tester,
      moving: moveStatus(),
      location: followMovePath(other),
    );
    expect(
      shownText(tester),
      contains('This cancels your move to relay.dao.org.'),
    );
    await tester.tap(find.text('Move'));
    await settleTaps(tester);
    expect(calls, ['unlock', 'cancel', 'follow $other']);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the link stays at hand after the switch', (tester) async {
    await phone(
      tester,
      moving: moveStatus(isSwitched: true, arrived: [me, maya]),
    );
    await tester.tap(find.text('Move link'));
    await settleTaps(tester);
    expect(shownText(tester), contains('hasn\'t moved'));
    expect(find.byType(ScanQr), findsOneWidget);
  });

  testWidgets('a request says approving waits for the server, or the move', (
    tester,
  ) async {
    for (final (moving, said) in [
      (
        null,
        'Check your connection. Nothing can be approved until it answers.',
      ),
      (
        moveStatus(host: 'relay.guild.org'),
        'Payments resume when 1 more signer moves to relay.guild.org.',
      ),
    ]) {
      await pumpRoute(
        tester,
        location: '/proposal/p',
        size: const Size(600, 2400),
        routes: {'/proposal/:id': (_) => const ProposalScreen(id: 'p')},
        overrides: [
          ...vaultOverrides(
            items: [
              pay('p', approvals: [maya]),
            ],
            calls: [],
            relayError: relayDownError,
          ),
          relayMoveProvider.overrideWith(() => FakeMoves([], status: moving)),
        ],
      );
      await settleTaps(tester);
      final shown = shownText(tester);
      expect(shown, contains('Can\'t reach the server'));
      expect(shown, contains(said));
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a linked computer says when the server last answered and how '
      'to come back after a move', (tester) async {
    onLinux();
    addTearDown(tester.view.reset);
    addTearDown(() => FakeApi.relayReached = null);
    addTearDown(() => FakeApi.relayDownSince = null);
    FakeApi.relayDownSince = FakeApi.relayReached = BigInt.from(
      _since.millisecondsSinceEpoch ~/ 1000,
    );
    try {
      final router = await pumpDesk(
        tester,
        size: const Size(1280, 900),
        path: '/status',
        overrides: [
          ...deskWith(vault: LinkedVaultState(), relayError: relayDownError),
          serverDownProvider.overrideWith(_Dead.new),
        ],
      );
      final shown = shownText(tester);
      expect(shown, contains('Dec 21'));
      expect(shown, isNot(contains('Last reached: Not yet')));
      expect(shown, contains('link this computer again'));
      await tester.tap(find.text('Link again'));
      await settleDesk(tester);
      expect(router.state.uri.path, '/link');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a link opened again never asks to move again', (tester) async {
    for (final (host, moving, said) in [
      ('relay.guild.org', null, 'Grants is already on relay.guild.org'),
      (
        'relay.dao.org',
        moveStatus(host: 'relay.guild.org'),
        'Moving Grants to relay.guild.org',
      ),
    ]) {
      await pumpRoute(
        tester,
        location: '/follow',
        size: const Size(600, 2400),
        routes: {
          '/follow': (_) => FollowMoveScreen(
            link: moveLinkTo(vaultId, host: 'relay.guild.org'),
          ),
        },
        overrides: [
          ...vaultOverrides(items: const [], calls: []),
          activeVaultRelayProvider.overrideWithValue(
            VaultRelaySettings(
              url: 'https://$host',
              label: 'label',
              hasCreateToken: false,
            ),
          ),
          relayMoveProvider.overrideWith(() => FakeMoves([], status: moving)),
        ],
      );
      await settleTaps(tester);
      expect(shownText(tester), contains(said));
      expect(find.text('Move'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
