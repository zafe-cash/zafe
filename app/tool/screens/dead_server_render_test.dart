import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/home/sync_status_screen.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/features/relay_move/move_link_screens.dart';
import 'package:zafe/src/features/relay_move/relay_move_screen.dart';
import 'package:zafe/src/features/settings/vault_server_screen.dart';
import 'package:zafe/src/providers/relay_move_provider.dart';
import 'package:zafe/src/providers/server_down_provider.dart';
import 'package:zafe/src/core/security/desktop_secrets.dart';
import 'package:zafe/src/rust/api/endpoints.dart' show RelayCheck;
import 'package:zafe/src/rust/api/relay_move.dart' show RelayMoveStatus;

import '../../test/support/desk_states.dart';
import '../../test/support/fakes.dart';
import '../../test/support/moves.dart';
import '../../test/support/payments.dart';
import 'desk_kit.dart';
import 'phone_kit.dart';

const _old = 'relay.dao.org';
const _new = 'relay.guild.org';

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

final _dead = serverDownProvider.overrideWith(_Dead.new);

final _payment = pay('p', author: maya, approvals: [maya]);

List<Override> _moves(RelayMoveStatus? on, {String host = _old}) => [
  serverOf(host),
  relayMoveProvider.overrideWith(() => FakeMoves([], status: on)),
];

List<Override> _phone({RelayMoveStatus? on, bool isDown = true}) => [
  ...vaultOverrides(
    items: [_payment],
    calls: [],
    notifier: SwitchingVault.new,
    relayError: isDown ? relayDownError : null,
  ),
  ...homeOverrides(),
  ..._moves(on, host: isDown ? _old : _new),
];

List<Override> _desk({RelayMoveStatus? on, bool isDown = true}) => [
  ...deskWith(
    items: [_payment],
    notifier: SwitchingVault.new,
    relayError: isDown ? relayDownError : null,
  ),
  ..._moves(on, host: isDown ? _old : _new),
];

final _mine = moveStatus(host: _new);
final _switched = moveStatus(host: _new, isSwitched: true, arrived: [me, maya]);

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(EditableText).first, text);
  await tester.pump(const Duration(milliseconds: 300));
}

const _answers = RelayCheck(
  tooOld: false,
  relayApiVersion: 2,
  push: true,
  createTokenRequired: false,
  maxMembers: 15,
  deliveryRetentionDays: 30,
);

List<Override> _moved() {
  FakeApi.relayAnswers = _answers;
  return isDesktopPlatform
      ? _desk(on: _switched, isDown: false)
      : _phone(on: _switched, isDown: false);
}

void main() {
  setUp(emptyPreferences);
  setUp(
    () => FakeApi.relayReached = BigInt.from(
      _since.millisecondsSinceEpoch ~/ 1000,
    ),
  );
  setUp(() => FakeApi.relayDownSince = FakeApi.relayReached);
  tearDown(() => FakeApi.relayDownSince = null);
  tearDown(() => FakeApi.relayAnswers = null);

  testWidgets('phone: the server is dead', (tester) async {
    await shootPhone(tester, 'dead-phone', {
      '01-home': (_phone, HomeView(onRefresh: () async {}), null),
      '02-status': (_phone, const SyncStatusScreen(), null),
      '02b-status-dead': (
        () => [..._phone(), _dead],
        const SyncStatusScreen(),
        null,
      ),
      '03-server': (_phone, const VaultServerScreen(), null),
      '04-waiting': (() => _phone(on: _mine), const VaultServerScreen(), null),
      '05-waiting-end': (
        () => _phone(on: _mine),
        const VaultServerScreen(),
        (t) async {
          await t.drag(find.byType(Scrollable).first, const Offset(0, -2000));
          await t.pump();
        },
      ),
      '06-home-moving': (
        () => _phone(on: _mine),
        HomeView(onRefresh: () async {}),
        null,
      ),
      '07-status-moving': (
        () => _phone(on: _mine),
        const SyncStatusScreen(),
        null,
      ),
      '08-link': (_phone, const EnterMoveLinkScreen(), null),
      '09-link-bad': (
        _phone,
        const EnterMoveLinkScreen(),
        (t) => _type(t, 'https://zafe.cash/move-ser'),
      ),
      '10-follow': (
        _phone,
        FollowMoveScreen(link: moveLinkTo(vaultId, host: _new)),
        null,
      ),
      '11-follow-own': (
        () => _phone(on: moveStatus(host: 'other.example')),
        FollowMoveScreen(link: moveLinkTo(vaultId, host: _new)),
        null,
      ),
      '12-server-after': (_moved, const VaultServerScreen(), null),
      '13-link-after': (_moved, const VaultMovedScreen(), null),
      '14-request': (_phone, const ProposalScreen(id: 'p'), null),
      '15-request-moving': (
        () => _phone(on: _mine),
        const ProposalScreen(id: 'p'),
        null,
      ),
      '16-link-again': (
        _moved,
        FollowMoveScreen(link: moveLinkTo(vaultId, host: _new)),
        null,
      ),
      '17-home-after': (_moved, HomeView(onRefresh: () async {}), null),
      '18-request-after': (_moved, const ProposalScreen(id: 'p'), null),
    });
  });

  testWidgets('computer: the server is dead', (tester) async {
    final follow = followMovePath(moveLinkTo(vaultId, host: _new));
    await shootDesk(tester, 'dead', [
      DeskShot('01-home', _desk),
      DeskShot('02-status', path: '/status', _desk),
      DeskShot('02b-status-dead', path: '/status', () => [..._desk(), _dead]),
      DeskShot('03-server', path: '/vault-server', _desk),
      DeskShot('04-waiting', path: '/vault-server', () => _desk(on: _mine)),
      DeskShot('06-home-moving', () => _desk(on: _mine)),
      DeskShot('07-status-moving', path: '/status', () => _desk(on: _mine)),
      DeskShot('08-link', path: '/vault-server/link', _desk),
      DeskShot(
        '09-link-bad',
        path: '/vault-server/link',
        act: (t) => _type(t, 'https://zafe.cash/move-ser'),
        _desk,
      ),
      DeskShot('10-follow', path: follow, _desk),
      DeskShot('12-server-after', path: '/vault-server', _moved),
      DeskShot('14-request', path: '/proposal/p', _desk),
      DeskShot(
        '15-request-moving',
        path: '/proposal/p',
        () => _desk(on: _mine),
      ),
      DeskShot('18-home-after', _moved),
      DeskShot('19-request-after', path: '/proposal/p', _moved),
      DeskShot(
        '16-linked-home',
        () => [
          ...deskWith(vault: LinkedVaultState(), relayError: relayDownError),
          serverOf(_old),
          _dead,
        ],
      ),
      DeskShot(
        '17-linked-status',
        path: '/status',
        () => [
          ...deskWith(vault: LinkedVaultState(), relayError: relayDownError),
          serverOf(_old),
          _dead,
        ],
      ),
    ]);
  });
}
