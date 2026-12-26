import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart' show Consumer;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/platform/instance_lock.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/onboarding/setup_screen.dart';
import 'package:zafe/src/features/signers/join_change_screen.dart';
import 'package:zafe/src/features/vaults/manage_vaults_screen.dart';
import 'package:zafe/src/features/vaults/vault_actions.dart';
import 'package:zafe/src/features/vaults/vault_switcher_sheet.dart';
import 'package:zafe/src/providers/setup_wait.dart';
import 'package:zafe/src/providers/vault_names_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/vault.dart' as rust;

import '../../test/support/desk_states.dart';
import '../../test/support/fakes.dart';
import '../../test/support/payments.dart';
import '../../test/support/setup.dart';
import 'desk_kit.dart';
import 'phone_kit.dart';

const _names = {
  vaultId: 'Grants',
  'treasury': 'Treasury',
  'family': 'Family savings',
  'festival': 'Summer festival',
};

final _calm = {
  'family': const SetupWait(missing: ['Maya', 'Ravi (c84d1e…\u2060e8d7)']),
  'festival': const SetupWait(),
};

final _calls = {
  'family': const SetupWait(joined: (2, 3)),
  'festival': const SetupWait(stage: SetupStage.words),
};

class _Names extends VaultNamesNotifier {
  @override
  Map<String, String> build() => _names;
}

List<StoredVault> _vaults() => [
  for (final (id, invite, material) in [
    (vaultId, 'zafe-invite-v4:00', [1]),
    ('treasury', 'zafe-invite-v4:00', [2]),
    ('family', 'zafe-invite-v4:00', null),
    ('festival', 'zafe-join-v2:00', null),
  ])
    StoredVault(
      id: id,
      identity: Uint8List(32),
      invite: invite,
      material: material == null ? null : Uint8List.fromList(material),
    ),
];

class _Open extends FakeVaultState {
  _Open(this.now0);
  final Map<String, SetupWait> now0;

  @override
  Map<String, SetupWait> get waits => now0;

  @override
  List<StoredVault> get vaults => _vaults();
}

class _Waiting extends SetupState {
  _Waiting(super.progress, {this.open = 'family', this.wait});
  final String open;

  final KeysWait? wait;

  @override
  KeysWait? get keysWait => wait;

  @override
  String get activeId => open;

  @override
  List<StoredVault> get vaults => _vaults();

  @override
  String? get invite => active?.invite;

  @override
  rust.InviteInfo? get inviteInfo => rust.InviteInfo(
    vaultId: 'family',
    name: 'Family savings',
    threshold: 2,
    members: 3,
    creatorHex: me,
    relayUrl: 'https://server.zafe.cash',
  );
}

class _WaitingVault extends SetupVault {
  _WaitingVault(this.state0) : super(state0.progress);
  final _Waiting state0;

  @override
  VaultState build() => state0;

  @override
  Future<bool> makeVault(String id) => Completer<bool>().future;

  @override
  Future<KeyStage?> keyStage(String id) async =>
      id == 'family' ? KeyStage.mayExist : KeyStage.unfinished;

  @override
  rust.InviteInfo? setupTerms(String id) => state0.inviteInfo;
}

class _OpenVault extends FakeVault {
  _OpenVault(super.fake);

  @override
  Future<KeyStage?> keyStage(String id) async =>
      id == 'family' ? KeyStage.mayExist : KeyStage.unfinished;
}

List<Override> _open(Map<String, SetupWait> waits) => [
  ...deskWith(notifier: () => _OpenVault(_Open(waits))),
  vaultNamesProvider.overrideWith(_Names.new),
];

final _full = setupProgress(
  members: const [me, maya, ravi],
  sealed: true,
  words: 'regular fancy about business',
);

List<Override> _waiting({
  rust.SetupProgress? progress,
  String open = 'family',
  KeysWait? wait,
}) => [
  ...deskWith(
    notifier: () => _WaitingVault(
      _Waiting(
        progress ?? setupProgress(members: const [me, maya]),
        open: open,
        wait: wait,
      ),
    ),
  ),
  vaultNamesProvider.overrideWith(_Names.new),
];

const _signed = KeysWait(vaultId: 'family', waitingFor: [maya], mayExist: true);

Future<void> _match(WidgetTester tester) async {
  final yes = find.textContaining('They match');
  for (var i = 0; i < 20 && yes.evaluate().isEmpty; i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
    await tester.pump();
  }
  await tester.ensureVisible(yes.last);
  await tester.pump();
  await tester.tap(yes.last);
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

Widget _asks({required Future<void> Function(BuildContext) then}) => Builder(
  builder: (context) => Center(
    child: TextButton(onPressed: () => then(context), child: const Text('Go')),
  ),
);

Future<void> _go(WidgetTester tester) async {
  await tester.tap(find.text('Go'));
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

Widget _after(SetupLeft left) => Consumer(
  builder: (context, ref, _) => _asks(
    then: (context) => afterRemoving(
      context,
      ref,
      left,
      vaultId: 'family',
      name: 'Family savings',
    ),
  ),
);

Widget _fails() => Consumer(
  builder: (context, ref, _) => _asks(
    then: (context) => removeAsTold(
      context,
      ref,
      vaultId: 'family',
      name: 'Family savings',
      remove: () async => throw StateError('no room'),
    ),
  ),
);

Future<void> _delete(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel('More').first);
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
  await tester.tap(find.textContaining('Remove from this'));
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  setUp(emptyPreferences);

  testWidgets('phone', (tester) async {
    await shootPhone(tester, 'waiting-vaults-phone', {
      '1-home-calm': (
        () => _open(_calm),
        HomeView(onRefresh: () async {}),
        null,
      ),
      '2-home-calls': (
        () => _open(_calls),
        HomeView(onRefresh: () async {}),
        null,
      ),
      '3-switcher': (() => _open(_calls), _asks(then: showVaultSwitcher), _go),
      '4-manage': (() => _open(_calm), const ManageVaultsScreen(), null),
      '5-setup': (_waiting, const SetupScreen(vaultId: 'family'), null),
      '6-words': (
        () => _waiting(progress: _full),
        const SetupScreen(vaultId: 'family'),
        null,
      ),
      '7-keys': (
        () => _waiting(progress: _full, wait: _signed),
        const SetupScreen(vaultId: 'family'),
        _match,
      ),
      '8-join': (
        () => _waiting(open: 'festival'),
        const JoinChangeScreen(),
        null,
      ),
      '9-delete': (
        () => _waiting(progress: _full, wait: _signed),
        const ManageVaultsScreen(),
        _delete,
      ),
      '10-remove-without-backup': (
        () => _open(_calm),
        const ManageVaultsScreen(),
        _delete,
      ),
      '11-unchecked': (() => _open(_calm), _after(SetupLeft.unchecked), _go),
      '12-unsaved': (() => _open(_calm), _after(SetupLeft.unsaved), _go),
      '13-not-removed': (() => _open(_calm), _fails(), _go),
      '14-keys-unreadable': (
        () => _open(_calm),
        StartNotice(title: kKeysUnreadable, line: keysUnreadableLine),
        null,
      ),
    });
  });

  testWidgets('computer', (tester) async {
    await shootDesk(tester, 'waiting-vaults', [
      DeskShot('1-home-calm', () => _open(_calm)),
      DeskShot('2-home-calls', () => _open(_calls)),
      DeskShot(
        '3-switcher',
        () => _open(_calls),
        act: (tester) async {
          await tester.tap(find.bySemanticsLabel(RegExp('switch vault')).first);
          await tester.pump(const Duration(seconds: 1));
        },
      ),
      DeskShot('4-manage', () => _open(_calm), path: '/vaults'),
      const DeskShot('5-setup', _waiting, path: '/setup'),
      DeskShot('6-words', () => _waiting(progress: _full), path: '/setup'),
      DeskShot(
        '7-keys',
        () => _waiting(progress: _full, wait: _signed),
        path: '/setup',
        act: _match,
      ),
      DeskShot('8-join', () => _waiting(open: 'festival'), path: '/setup'),
      DeskShot(
        '9-manage-from-setup',
        () => _waiting(progress: _full, wait: _signed),
        path: '/vaults',
      ),
      DeskShot(
        '10-delete',
        () => _waiting(progress: _full, wait: _signed),
        path: '/vaults',
        act: _delete,
      ),
      DeskShot(
        '11-remove-without-backup',
        () => _open(_calm),
        path: '/vaults',
        act: _delete,
      ),
    ]);
  });
}
