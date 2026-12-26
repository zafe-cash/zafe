import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/relay_move/relay_move_screen.dart';
import 'package:zafe/src/notifications/notification_primer.dart';
import 'package:zafe/src/providers/relay_move_provider.dart';
import 'package:zafe/src/rust/api/relay_move.dart';
import 'package:zafe/src/rust/api/vault.dart' show HeldIds;
import 'package:zafe/src/rust/frb_generated.dart';

import 'support/desk_states.dart';
import 'support/desktop.dart';
import 'support/fakes.dart';
import 'support/payments.dart';

const _notice = RelayMoveNotice(
  relayUrl: 'https://relay.dao.org',
  host: 'relay.dao.org',
  link: 'zafe.cash/move#$vaultId',
  moverHex: maya,
  arrived: 1,
  needed: 2,
  members: 3,
  moved: false,
);

class _Api extends FakeApi {
  @override
  MoveLinkInfo crateApiRelayMoveParseMoveLink({required String text}) =>
      MoveLinkInfo(
        vaultId: text.split('#').last,
        relayUrl: _notice.relayUrl,
        host: _notice.host,
        link: text,
      );
}

class _Move extends RelayMoveNotifier {
  _Move(this.calls, this.notice);
  final List<String> calls;
  final RelayMoveNotice? notice;

  @override
  RelayMoveView build() => RelayMoveView(notice: notice);

  @override
  Future<void> refresh() async {}

  @override
  Future<RelayMoveStatus> follow(String link) async {
    calls.add('follow $link');
    throw offlineError;
  }
}

void main() {
  setUpAll(() => RustLib.initMock(api: _Api()));
  setUp(() {
    SharedPreferences.setMockInitialValues({kNotificationsPrimedKey: true});
    FakeApi.held['2'] = const HeldIds(current: 'other', earlier: ['before']);
  });
  tearDown(FakeApi.held.clear);

  testWidgets('phone: the card opens the page; only Move there moves', (
    tester,
  ) async {
    final calls = <String>[];
    await pumpRoute(
      tester,
      location: '/home',
      size: const Size(600, 1600),
      routes: {
        '/home': (_) => HomeView(onRefresh: () async {}),
        '/vault-server/follow': (GoRouterState s) =>
            FollowMoveScreen(link: s.uri.queryParameters['link']!),
      },
      overrides: [
        ...vaultOverrides(items: const [], calls: calls),
        ...homeOverrides(),
        relayMoveProvider.overrideWith(() => _Move(calls, _notice)),
      ],
    );
    await settleTaps(tester);
    expect(find.text('Move'), findsNothing);
    await tester.tap(find.text('Review'));
    await settleTaps(tester);
    expect(find.byType(FollowMoveScreen), findsOneWidget);
    expect(shownText(tester), contains('relay.dao.org'));
    expect(calls, isEmpty);
    await tester.tap(find.text('Move').last);
    await settleTaps(tester);
    expect(calls, ['unlock', 'follow ${_notice.link}']);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('computer: the card opens the page', (tester) async {
    onLinux();
    addTearDown(tester.view.reset);
    try {
      final calls = <String>[];
      await pumpDesk(
        tester,
        size: const Size(1280, 900),
        overrides: [
          ...deskWith(calls: calls),
          relayMoveProvider.overrideWith(() => _Move(calls, _notice)),
        ],
      );
      expect(shownText(tester), contains('to relay.dao.org'));
      expect(find.text('Move'), findsNothing);
      await tester.tap(find.text('Review').first);
      await settleDesk(tester);
      expect(find.byType(FollowMoveScreen), findsOneWidget);
      expect(calls, isEmpty);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a link by an id the vault had or will have says which', (
    tester,
  ) async {
    FakeApi.held['1'] = const HeldIds(
      current: vaultId,
      earlier: ['before'],
      next: 'after',
    );
    for (final (id, says) in [
      ('before', 'from before the vault\'s signers changed'),
      ('after', 'Open this link again once the change is done'),
      ('elsewhere', 'for a vault that isn\'t open on this phone'),
      (vaultId, 'relay.dao.org'),
    ]) {
      await tester.pumpWidget(const SizedBox());
      await pumpRoute(
        tester,
        location: '/a',
        routes: {'/a': (_) => FollowMoveScreen(link: 'zafe.cash/move#$id')},
        overrides: [
          ...vaultOverrides(
            items: const [],
            calls: [],
            vault: TwoVaultsState(),
          ),
          relayMoveProvider.overrideWith(() => _Move([], null)),
        ],
      );
      await settleTaps(tester);
      expect(shownText(tester), contains(says), reason: id);
      expect(
        find.text('Move'),
        id == vaultId ? findsOneWidget : findsNothing,
        reason: id,
      );
    }
  });
}
