import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/network/tor_setting.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/desktop/desktop_lock.dart';
import 'package:zafe/src/features/onboarding/setup_screen.dart';
import 'package:zafe/src/features/signers/safety_words.dart';
import 'package:zafe/src/providers/tor_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/vault.dart' as rust;

import '../../test/support/desk_states.dart';
import '../../test/support/desktop.dart';
import '../../test/support/fakes.dart';
import '../../test/support/payments.dart';
import '../../test/support/setup.dart';
import 'desk_kit.dart';

const _spoken = 'regular fancy about business';
const _notice = 'zafe-invite-v4:abc';

class _NoVault extends FakeVaultState {
  _NoVault({this.adding = false});

  final bool adding;

  @override
  String? get returnTo => adding ? vaultId : null;

  @override
  Uint8List? get material => null;

  @override
  rust.VaultSummary? get summary => null;

  @override
  List<StoredVault> get vaults => const [];
}

class _Reading extends FakeVaultState {
  _Reading({this.isFirst = false});

  final bool isFirst;

  @override
  bool get syncing => true;

  @override
  bool get firstSync => isFirst;
}

class _Setup extends SetupState {
  _Setup(super.progress, {this.wait});

  final KeysWait? wait;

  @override
  KeysWait? get keysWait => wait;
}

class _SetupVault extends SetupVault {
  _SetupVault(super.progress, {this.fails, this.make, KeysWait? wait})
    : _shown = _Setup(progress, wait: wait);

  final _Setup _shown;
  final Object? fails;
  final Future<bool> Function()? make;

  @override
  VaultState get fake => _shown;

  @override
  Future<rust.SetupProgress> setupStep() async {
    if (fails case final error?) throw error;
    return _shown.progress;
  }

  @override
  Future<bool> hasConfirmedWords(String id) async => false;

  @override
  bool isUnsaved(String id) => false;

  @override
  Future<bool> makeVault(String id) => make?.call() ?? Completer<bool>().future;
}

class _Refusing extends FakeVault {
  _Refusing() : super(_NoVault());

  @override
  Future<void> createVault({
    required String name,
    required int threshold,
    required int members,
    int expiryDays = 7,
    String myName = '',
    String? relayUrl,
    String? createToken,
    rust.SpendingPolicy? policy,
  }) => Future.error(_down);
}

class _Tor extends TorNotifier {
  _Tor(this.connection);

  final TorConnection connection;

  @override
  TorSetting build() => TorSetting(
    enabled: true,
    connection: connection,
    error: connection == TorConnection.failed ? 'no route' : null,
  );
}

const _down = ZafeError(
  kind: ZafeErrorKind.network,
  message: 'connection refused',
  endpoint: ZafeEndpoint.relay,
);

ZafeError _error(ZafeErrorKind kind, ZafeEndpoint endpoint) =>
    ZafeError(kind: kind, message: 'detail', endpoint: endpoint);

DeskShot _setup(
  String name,
  rust.SetupProgress progress, {
  Object? fails,
  Future<bool> Function()? make,
  KeysWait? wait,
  Future<void> Function(WidgetTester)? act,
}) => DeskShot(
  name,
  () => deskWith(
    notifier: () => _SetupVault(progress, fails: fails, make: make, wait: wait),
  ),
  path: '/setup',
  act: act,
);

List<Override> _none() => deskWith(vault: _NoVault());

Future<void> Function(WidgetTester) _type(
  Map<int, String> texts, {
  List<String> press = const [],
}) => (tester) async {
  for (final MapEntry(key: i, value: text) in texts.entries) {
    await tester.enterText(find.byType(EditableText).at(i), text);
  }
  await settleDesk(tester);
  await _press(press)(tester);
};

Future<void> Function(WidgetTester) _press(List<String> labels) =>
    (tester) async {
      for (final label in labels) {
        await tester.ensureVisible(find.text(label).last);
        await settleDesk(tester);
        await tester.tap(find.text(label).last);
        await settleDesk(tester);
      }
    };

Future<void> Function(WidgetTester) _over(Widget child) => (tester) async {
  final context = tester.element(find.byType(EditableText).first);
  unawaited(
    Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => child,
        transitionDuration: Duration.zero,
      ),
    ),
  );
  await settleDesk(tester);
};

KeysWait _keys({
  List<String> waitingFor = const [],
  List<String> wrong = const [],
  bool mayExist = false,
  bool isGone = false,
  Object? problem,
}) => KeysWait(
  vaultId: vaultId,
  waitingFor: waitingFor,
  wrong: wrong,
  mayExist: mayExist,
  isGone: isGone,
  problem: problem,
);

final _licenses = [
  for (final name in [
    'abseil-cpp',
    'cupertino_ui',
    'flutter',
    'flutter',
    'go_router',
    'material_ui',
    'riverpod',
  ])
    LicenseEntryWithLineBreaks(
      [name],
      'Copyright 2013 The Authors. All rights reserved.\n\n${'Redistribution and use in source and binary forms, with or without modification, are permitted. ' * 4}\n\n   * Neither the name of the holder nor the names of its contributors may be used to endorse products.',
    ),
];

void main() {
  testWidgets('computer: first run and setup', (tester) async {
    FakeApi.answers['BackupWordCompletion'] = (_) => null;
    FakeApi.answers['ImportVaultBackup'] = (_) => Future<Never>.error(
      const ZafeError(
        kind: ZafeErrorKind.wrongPassword,
        message: 'wrong password',
        endpoint: ZafeEndpoint.relay,
      ),
    );
    var clipboard = 'nonsense';
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? {'text': clipboard} : null,
    );
    addTearDown(FakeApi.answers.clear);
    final full = setupProgress(members: members3, sealed: true, words: _spoken);
    final joinedTwo = setupProgress(members: [me, maya]);
    final confirm = _press([kAllReadAndMatch(3)]);
    Future<void> slow(WidgetTester tester) async {
      await confirm(tester);
      await tester.pump(const Duration(seconds: 11));
    }

    await shootDesk(tester, 'first', [
      DeskShot('01-welcome', _none, path: '/welcome'),
      DeskShot(
        '01-welcome-adding',
        () => deskWith(vault: _NoVault(adding: true)),
        path: '/welcome',
      ),
      DeskShot('02-create', _none, path: '/create'),
      DeskShot(
        '02-create-more',
        _none,
        path: '/create',
        act: _type({0: 'Grants', 1: 'Sam'}, press: ['More options']),
      ),
      DeskShot(
        '02-create-limit',
        _none,
        path: '/create',
        act: (tester) async {
          await _type({0: 'Grants', 1: 'Sam'})(tester);
          await tester.ensureVisible(
            find.bySemanticsLabel('Spending limit').last,
          );
          await tester.tap(find.bySemanticsLabel('Spending limit').last);
          await settleDesk(tester);
          await tester.enterText(find.byType(EditableText).at(2), '50');
          await settleDesk(tester);
        },
      ),
      DeskShot(
        '02-create-all-sign',
        _none,
        path: '/create',
        act: (tester) async {
          await _type({0: 'International Shielded Grants Committee'})(tester);
          final more = find.bySemanticsLabel('More').last;
          await tester.ensureVisible(more);
          await tester.tap(more);
          await settleDesk(tester);
        },
      ),
      DeskShot(
        '02-create-failed',
        () => deskWith(notifier: _Refusing.new),
        path: '/create',
        act: _type({0: 'Grants', 1: 'Sam'}, press: ['Create vault']),
      ),
      DeskShot('03-join', _none, path: '/join'),
      DeskShot(
        '03-join-bad',
        _none,
        path: '/join',
        act: _type({0: 'hello there'}),
      ),
      DeskShot(
        '03-join-invite',
        _none,
        path: '/join',
        act: _type({0: _notice}),
      ),
      DeskShot('03-join-link', _none, path: '/join?invite=$_notice'),
      DeskShot('03-scan-invite', _none, path: '/scan-invite'),
      DeskShot('04-restore', _none, path: '/restore'),
      DeskShot(
        '04-restore-paste-bad',
        _none,
        path: '/restore',
        act: (tester) async {
          clipboard = 'nonsense';
          await _press(['paste the backup text'])(tester);
        },
      ),
      DeskShot(
        '04-restore-pasted',
        _none,
        path: '/restore',
        act: (tester) async {
          clipboard = 'zafe-backup-v1:AAAAAAAAAAAAAAAAAAAAAAAA';
          await _press(['paste the backup text'])(tester);
          await tester.enterText(
            find.byType(EditableText).first,
            FakeApi.backupWords,
          );
          await settleDesk(tester);
        },
      ),
      DeskShot(
        '04-restore-wrong-words',
        _none,
        path: '/restore',
        act: (tester) async {
          clipboard = 'zafe-backup-v1:AAAAAAAAAAAAAAAAAAAAAAAA';
          await _press(['paste the backup text'])(tester);
          await tester.enterText(
            find.byType(EditableText).first,
            FakeApi.backupWords,
          );
          await settleDesk(tester);
          await _press(['Restore vault'])(tester);
        },
      ),
      DeskShot(
        '04-restore-passphrase',
        _none,
        path: '/restore',
        act: _press(['Use a passphrase instead']),
      ),
      _setup('05-invite-alone', setupProgress()),
      _setup(
        '05-invite-joiner',
        setupProgress(isCreator: false, members: [me]),
      ),
      _setup('05-invite-offline', joinedTwo, fails: _down),
      _setup(
        '05-invite-gone',
        joinedTwo,
        fails: _error(ZafeErrorKind.vaultNotOnRelay, ZafeEndpoint.relay),
      ),
      _setup(
        '05-invite-cancelled',
        setupProgress(isCreator: false, members: [me, maya]),
        fails: _error(ZafeErrorKind.vaultNotOnRelay, ZafeEndpoint.relay),
      ),
      _setup('05-invite-cancel', joinedTwo, act: _press(['Cancel setup'])),
      _setup(
        '05-invite-leave',
        setupProgress(isCreator: false, members: [me, maya]),
        act: _press([kLeaveThisSetup]),
      ),
      _setup(
        '06-words-waiting',
        setupProgress(members: members3, sealed: true, waitingFor: [maya]),
      ),
      _setup('06-words-offline', full, fails: _down),
      _setup(
        '06-words-changed',
        full,
        fails: _error(ZafeErrorKind.verification, ZafeEndpoint.relay),
      ),
      _setup('07-keys', full, act: confirm),
      _setup(
        '07-keys-slow',
        full,
        wait: _keys(waitingFor: [maya]),
        act: slow,
      ),
      _setup(
        '07-keys-wrong',
        full,
        wait: _keys(wrong: [maya], waitingFor: [maya]),
        act: slow,
      ),
      _setup('07-keys-gone', full, wait: _keys(isGone: true), act: slow),
      _setup(
        '07-keys-may-exist',
        full,
        wait: _keys(waitingFor: [maya], mayExist: true),
        act: slow,
      ),
      _setup(
        '07-keys-offline',
        full,
        wait: _keys(problem: _down),
        act: slow,
      ),
      _setup(
        '07-keys-failed',
        full,
        make: () => Future<bool>.error(_down),
        act: confirm,
      ),
      _setup('07-keys-ready', full, make: () async => true, act: confirm),
      DeskShot(
        '08-locked',
        _none,
        path: '/join',
        act: _over(
          DeskLockScreen(check: (_) async => (UnlockResult.wrong, null)),
        ),
      ),
      DeskShot(
        '08-locked-wrong',
        _none,
        path: '/join',
        act: (tester) async {
          await _over(
            DeskLockScreen(check: (_) async => (UnlockResult.wrong, null)),
          )(tester);
          await _type({0: 'guess'}, press: ['Unlock'])(tester);
        },
      ),
    ]);
  });

  testWidgets('computer: settings, status and menus', (tester) async {
    LicenseRegistry.addLicense(() => Stream.fromIterable(_licenses));
    addTearDown(() {
      FakeApi.relayDownSince = null;
      FakeApi.relayReached = null;
    });
    const relay = ZafeEndpoint.relay;
    const chain = ZafeEndpoint.lightwalletd;
    DeskShot status(String name, ZafeErrorKind kind, ZafeEndpoint at) =>
        DeskShot(
          '20-status-$name',
          () => at == relay
              ? deskWith(relayError: _error(kind, at))
              : deskWith(vault: FakeVaultState(error: _error(kind, at))),
          path: '/status',
        );
    DeskShot tor(String name, TorConnection connection) => DeskShot(
      '10-settings-tor-$name',
      () => [...deskWith(), torProvider.overrideWith(() => _Tor(connection))],
      path: '/settings',
    );
    Future<void> toEnd(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Open-source licenses'));
      await settleDesk(tester);
    }

    await shootDesk(tester, 'rest', [
      const DeskShot('10-settings', deskWith, path: '/settings'),
      DeskShot('10-settings-end', deskWith, path: '/settings', act: toEnd),
      DeskShot(
        '10-settings-not-backed-up',
        () => deskWith(isBackedUp: false),
        path: '/settings',
      ),
      DeskShot(
        '10-settings-lock-menu',
        deskWith,
        path: '/settings',
        act: _press(['Lock app']),
      ),
      tor('connecting', TorConnection.connecting),
      tor('on', TorConnection.connected),
      tor('failed', TorConnection.failed),
      DeskShot('10-settings-linked', linkedHome, path: '/settings'),
      DeskShot(
        '10-settings-unlink',
        linkedHome,
        path: '/settings',
        act: _press(['Unlink this computer']),
      ),
      DeskShot(
        '11-licenses',
        deskWith,
        path: '/settings',
        act: (tester) async {
          await _press(['Open-source licenses'])(tester);
          for (var i = 0; i < 6; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 100)),
            );
            await settleDesk(tester);
          }
        },
      ),
      DeskShot(
        '11-licenses-one',
        deskWith,
        path: '/settings',
        act: (tester) async {
          await _press(['Open-source licenses'])(tester);
          for (var i = 0; i < 6; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 100)),
            );
            await settleDesk(tester);
          }
          await _press(['go_router'])(tester);
        },
      ),
      const DeskShot('20-status', deskWith, path: '/status'),
      DeskShot(
        '20-status-reading',
        () => deskWith(vault: _Reading()),
        path: '/status',
      ),
      DeskShot(
        '20-status-first',
        () => deskWith(vault: _Reading(isFirst: true)),
        path: '/status',
      ),
      DeskShot('20-status-linked', linkedHome, path: '/status'),
      status('vault-server-away', ZafeErrorKind.network, relay),
      status('zcash-server-away', ZafeErrorKind.network, chain),
      DeskShot(
        '20-status-offline',
        () => deskWith(
          vault: FakeVaultState(error: _error(ZafeErrorKind.network, chain)),
          relayError: _error(ZafeErrorKind.network, relay),
        ),
        path: '/status',
      ),
      status('tls', ZafeErrorKind.tls, chain),
      status('timeout', ZafeErrorKind.networkTimeout, chain),
      status('behind', ZafeErrorKind.serverBehind, chain),
      status('still-reading', ZafeErrorKind.stillReading, chain),
      status('bad-data', ZafeErrorKind.badChainData, chain),
      status('wrong-network', ZafeErrorKind.wrongNetwork, chain),
      status('update', ZafeErrorKind.updateRequired, chain),
      status('outdated', ZafeErrorKind.relayOutdated, relay),
      status('rolled-back', ZafeErrorKind.relayRolledBack, relay),
      status('lost', ZafeErrorKind.relayLostVault, relay),
      status('forked', ZafeErrorKind.relayForked, relay),
      status('copy-damaged', ZafeErrorKind.logCopyInvalid, relay),
      status('membership', ZafeErrorKind.relayMembership, relay),
      status('address', ZafeErrorKind.relayOtherAddress, relay),
      status('tor-connecting', ZafeErrorKind.torConnecting, relay),
      status('tor-failed', ZafeErrorKind.torFailed, relay),
      status('other', ZafeErrorKind.other, relay),
      DeskShot('20-status-away-days', () {
        FakeApi.relayDownSince = BigInt.from(
          DateTime.now()
                  .subtract(const Duration(days: 9))
                  .millisecondsSinceEpoch ~/
              1000,
        );
        return deskWith(relayError: _down);
      }, path: '/status'),
    ]);
  });
}
