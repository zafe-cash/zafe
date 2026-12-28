import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show WidgetRef;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/diagnostics/crash_log.dart';
import 'package:zafe/src/providers/setup_wait.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/providers/vault_relay.dart';
import 'package:zafe/src/rust/api/link.dart' show LinkCodeInfo, LinkDevice;
import 'package:zafe/src/core/platform/desktop_window.dart' show quitBody;
import 'package:zafe/src/core/widgets/app_confirm.dart';
import 'package:zafe/src/features/onboarding/leave_setup.dart';
import 'package:zafe/src/features/send/payment_link.dart';
import 'package:zafe/src/features/vaults/vault_actions.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/features/settings/relay_picker.dart';
import 'package:zafe/src/providers/linked_computers_provider.dart';
import 'package:zafe/src/providers/relay_move_provider.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/rust/api/endpoints.dart' show RelayCheck;
import 'package:zafe/src/rust/api/relay_move.dart';
import 'package:zafe/src/rust/api/vault.dart' as rust;

import '../../test/support/desk_states.dart';
import '../../test/support/desktop.dart';
import '../../test/support/fakes.dart';
import '../../test/support/moves.dart';
import '../../test/support/payments.dart';
import 'desk_kit.dart';

class _Moves extends RelayMoveNotifier {
  _Moves(this.view);
  final RelayMoveView view;

  @override
  RelayMoveView build() => view;

  @override
  Future<void> refresh() async {}
}

class _Computers extends LinkedComputersNotifier {
  _Computers(this.view);
  final LinkedComputersState view;

  @override
  LinkedComputersState build() => view;

  @override
  Future<void> refresh({bool force = true}) async {}
}

class _ManyVaults extends FakeVaultState {
  _ManyVaults(this.count);
  final int count;

  @override
  List<StoredVault> get vaults => [
    for (final (i, id) in [vaultId, 'other', 'third'].take(count).indexed)
      StoredVault(
        id: id,
        identity: Uint8List(32),
        invite: 'zafe-invite-v4:abc',
        material: Uint8List.fromList([i + 1]),
      ),
  ];
}

class _NoVault extends FakeVaultState {
  @override
  Uint8List? get material => null;

  @override
  rust.VaultSummary? get summary => null;

  @override
  List<StoredVault> get vaults => const [];
}

class _WaitingVaults extends _ManyVaults {
  _WaitingVaults() : super(2);

  @override
  Map<String, SetupWait> get waits => const {
    'joining': SetupWait(stage: SetupStage.words),
  };

  @override
  List<StoredVault> get vaults => [
    ...super.vaults,
    StoredVault(
      id: 'joining',
      identity: Uint8List(32),
      invite: 'zafe-invite-v4:abc',
    ),
  ];
}

const _tooOld = RelayCheck(
  tooOld: true,
  relayApiVersion: 1,
  push: false,
  createTokenRequired: false,
  maxMembers: 10,
  deliveryRetentionDays: 30,
);

Future<void> Function(WidgetTester) _type(
  List<String> texts, {
  String? press,
}) => (tester) async {
  for (final (i, text) in texts.indexed) {
    await tester.enterText(find.byType(EditableText).at(i), text);
  }
  await settleDesk(tester);
  if (press != null) await _tap(press)(tester);
};

Future<void> Function(WidgetTester) _tap(String label, [String? then]) =>
    (tester) async {
      await tester.ensureVisible(find.text(label).last);
      await tester.tap(find.text(label).last);
      await settleDesk(tester);
      if (then != null) await _tap(then)(tester);
    };

Future<void> Function(WidgetTester) _asks(
  Future<void> Function(BuildContext context, WidgetRef ref) ask,
) => (tester) async {
  final host = find.byElementPredicate((e) => e is WidgetRef).evaluate();
  final at = host.last;
  unawaited(ask(at, at as WidgetRef));
  await settleDesk(tester);
};

Future<void> _finish(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await settleDesk(tester);
  }
}

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel('More').first);
  await settleDesk(tester);
}

const _answers = RelayCheck(
  tooOld: false,
  relayApiVersion: 2,
  push: true,
  createTokenRequired: false,
  maxMembers: 10,
  deliveryRetentionDays: 30,
);

const _wantsToken = RelayCheck(
  tooOld: false,
  relayApiVersion: 2,
  push: false,
  createTokenRequired: true,
  maxMembers: 10,
  deliveryRetentionDays: 30,
);

RelayMoveNotice _notice({bool moved = false}) => RelayMoveNotice(
  relayUrl: 'https://relay.dao.org',
  host: 'relay.dao.org',
  link: moveLinkTo(vaultId),
  moverHex: maya,
  arrived: moved ? 2 : 1,
  needed: 2,
  members: 3,
  moved: moved,
);

ComputerRow _computer(
  String reader,
  String name, {
  bool unknown = false,
  bool revoked = false,
}) => ComputerRow(
  reader: reader,
  name: name,
  linkedDay: DateTime(2026, 12, 3),
  lastSeenDay: 20800,
  unknown: unknown,
  revoked: revoked,
);

List<Override> Function() _vault({
  RelayCheck? answers = _answers,
  RelayMoveView view = const RelayMoveView(),
  LinkedComputersState computers = const LinkedComputersState(loaded: true),
  int vaults = 1,
  Object? relayError,
  String host = 'server.zafe.cash',
  VaultState? state,
  bool hasRelay = true,
  String zcashServer = FakeEndpoints.usual,
}) => () {
  FakeApi.relayAnswers = answers;
  FakeEndpoints.zcashServer = zcashServer;
  return [
    ...deskWith(vault: state ?? _ManyVaults(vaults), relayError: relayError),
    if (hasRelay)
      serverOf(host)
    else
      activeVaultRelayProvider.overrideWithValue(null),
    relayMoveProvider.overrideWith(() => _Moves(view)),
    linkedComputersProvider.overrideWith(() => _Computers(computers)),
  ];
};

const _pick = RelayPickerArgs(
  title: 'Move to',
  selectedUrl: 'https://relay.dao.org',
  currentUrl: 'https://server.zafe.cash',
);

PendingPaymentLink _draft(Duration left) => PendingPaymentLink(
  'zcash:$fullAddress?amount=12.5',
  now,
  draft: LinkedDraft(
    id: 'd',
    cursor: BigInt.one,
    vaultId: vaultId,
    expiresAt: DateTime.now().add(left),
    from: 'Drafted on Windows computer',
  ),
);

PendingPaymentLink _link(String raw) => PendingPaymentLink(raw, now);

void main() {
  testWidgets('computer: routes that had no layout of their own', (
    tester,
  ) async {
    FakeApi.answers['VaultVaultSummary'] = (call) {
      final material =
          call.namedArguments[const Symbol('material')] as List<int>;
      return rust.VaultSummary(
        vaultId: vaultId,
        name: switch (material.first) {
          2 => 'Operations',
          3 => 'International Shielded Grants Committee',
          _ => 'Grants',
        },
        network: 'main',
        threshold: 2,
        members: members3,
      );
    };
    FakeApi.answers['CheckLightwalletd'] = (_) => Future.value(tipHeight);
    FakeApi.answers['StorePasswordProblem'] = (_) => null;
    FakeApi.answers['ParseLinkCode'] = (call) {
      final text = call.namedArguments[const Symbol('text')] as String;
      if (text == 'nonsense') throw StateError('not a code');
      return LinkCodeInfo(
        readerHex: text,
        server: 'server.zafe.cash',
        device: LinkDevice.windows,
        expiresAt: BigInt.from(
          DateTime.now().millisecondsSinceEpoch ~/ 1000 +
              (text == 'expired' ? -10 : 500),
        ),
      );
    };
    FakeApi.answers['LinkGrant'] = (call) =>
        call.namedArguments[const Symbol('code')] == 'failed'
        ? Future<void>.error(StateError('no answer'))
        : Future<void>.value();
    FakeApi.answers['LinkWords'] = (call) => Future<String?>.value(
      call.namedArguments[const Symbol('code')] == 'words'
          ? 'lamp river onion quiz'
          : null,
    );
    FakeApi.answers['LinkRefuse'] = (_) => Future<void>.value();
    final support = Directory.systemTemp.createTempSync('zafe-desk-routes');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => support.path,
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? {'text': 'nonsense'} : null,
    );
    addTearDown(() {
      support.deleteSync(recursive: true);
      FakeApi.answers.clear();
      FakeApi.relayAnswers = null;
      CrashLog.instance = null;
      FakeEndpoints.zcashServer = FakeEndpoints.usual;
    });
    final follow =
        '/vault-server/follow?link=${Uri.encodeQueryComponent(moveLinkTo(vaultId))}';
    await shootDesk(tester, 'routes', [
      DeskShot('01-backup-prompt', _vault(), path: '/backup-prompt'),
      DeskShot('02-no-backup', _vault(state: _NoVault()), path: '/no-backup'),
      DeskShot('03-password', _vault(), path: '/computer-password'),
      DeskShot('04-protection', _vault(), path: '/vault-protection'),
      DeskShot('05-vaults-one', _vault(), path: '/vaults'),
      DeskShot('05-vaults-three', _vault(vaults: 3), path: '/vaults'),
      DeskShot('06-server', _vault(), path: '/vault-server'),
      DeskShot('06-server-down', _vault(answers: null), path: '/vault-server'),
      DeskShot(
        '06-server-token',
        _vault(answers: _wantsToken),
        path: '/vault-server',
      ),
      DeskShot(
        '06-server-two-moves',
        _vault(view: const RelayMoveView(twoMoves: true)),
        path: '/vault-server',
      ),
      DeskShot(
        '07-moving-mine',
        _vault(view: RelayMoveView(status: moveStatus())),
        path: '/vault-server',
      ),
      DeskShot(
        '07-moving-theirs',
        _vault(
          view: RelayMoveView(
            status: moveStatus(mine: false, arrived: const [me, maya]),
          ),
        ),
        path: '/vault-server',
      ),
      DeskShot(
        '08-follow',
        _vault(view: RelayMoveView(notice: _notice())),
        path: follow,
      ),
      DeskShot(
        '08-follow-moved',
        _vault(view: RelayMoveView(notice: _notice(moved: true))),
        path: follow,
      ),
      DeskShot(
        '08-follow-bad',
        _vault(),
        path: '/vault-server/follow?link=nothing',
      ),
      DeskShot('09-move-link', _vault(), path: '/vault-server/link'),
      DeskShot(
        '10-moved',
        _vault(view: RelayMoveView(status: moveStatus(isSwitched: true))),
        path: '/vault-server/moved',
      ),
      DeskShot('10-moved-unknown', _vault(), path: '/vault-server/moved'),
      DeskShot('11-zcash-server', _vault(), path: '/zcash-server'),
      for (final (name, answers) in [
        ('ok', _answers),
        ('down', null),
        ('token', _wantsToken),
      ])
        DeskShot(
          '12-pick-server-$name',
          _vault(answers: answers),
          path: '/pick-server',
          extra: const RelayPickerArgs(
            title: 'Move to',
            selectedUrl: 'https://relay.dao.org',
            currentUrl: 'https://server.zafe.cash',
          ),
        ),
      DeskShot(
        '13-payment-request',
        _vault(vaults: 3),
        path: '/payment-request',
        extra: _link('zcash:$fullAddress?amount=12.5'),
      ),
      DeskShot(
        '13-payment-request-bad',
        _vault(),
        path: '/payment-request',
        extra: _link('zcash:broken'),
      ),
      DeskShot('13-payment-request-none', _vault(), path: '/payment-request'),
      DeskShot(
        '14-unapproved-two',
        () => deskWith(
          items: sentTwo,
          left: [spent('x'), spent('y', left: 1.5, hidden: true)],
          policy: policyNow(),
        ),
        path: '/unapproved',
      ),
      DeskShot('15-diagnostics', _vault(), path: '/diagnostics'),
      DeskShot('16-link-intro', _vault(), path: '/linked-computers'),
      DeskShot(
        '16-linked',
        _vault(
          computers: LinkedComputersState(
            loaded: true,
            rows: [
              _computer('a', 'Computer', unknown: true),
              _computer('b', 'Windows computer'),
            ],
          ),
        ),
        path: '/linked-computers',
      ),
      DeskShot('17-scan-link', _vault(), path: '/scan-link'),
      DeskShot('18-link-check-none', _vault(), path: '/link-check'),
      DeskShot(
        '03-password-differ',
        _vault(),
        path: '/computer-password',
        act: _type(['old', 'maple candle orbit', 'maple cabin']),
      ),
      DeskShot(
        '03-password-ready',
        _vault(),
        path: '/computer-password',
        act: _type(['old', 'maple candle orbit', 'maple candle orbit']),
      ),
      DeskShot(
        '03-password-wrong',
        _vault(),
        path: '/computer-password',
        act: _type([
          'old',
          'maple candle orbit',
          'maple candle orbit',
        ], press: 'Change password'),
      ),
      DeskShot(
        '05-vaults-menu',
        _vault(vaults: 3),
        path: '/vaults',
        act: _openMenu,
      ),
      DeskShot(
        '05-vaults-waiting',
        _vault(state: _WaitingVaults()),
        path: '/vaults',
      ),
      DeskShot(
        '05-vaults-remove',
        _vault(vaults: 3),
        path: '/vaults',
        act: (tester) async {
          await _openMenu(tester);
          await _tap('Remove from this computer')(tester);
          await _finish(tester);
        },
      ),
      DeskShot(
        '05-vaults-rename',
        _vault(vaults: 3),
        path: '/vaults',
        act: (tester) async {
          await _openMenu(tester);
          await _tap('Rename')(tester);
        },
      ),
      DeskShot(
        '06-server-too-old',
        _vault(answers: _tooOld),
        path: '/vault-server',
      ),
      DeskShot(
        '06-server-unknown',
        _vault(hasRelay: false),
        path: '/vault-server',
      ),
      DeskShot(
        '06-server-long',
        _vault(host: 'shielded-coordination.international-grants.example.org'),
        path: '/vault-server',
      ),
      DeskShot(
        '06-server-away',
        _vault(answers: null, relayError: relayDownError),
        path: '/vault-server',
      ),
      DeskShot(
        '07-moving-away',
        _vault(
          view: RelayMoveView(status: moveStatus()),
          relayError: relayDownError,
        ),
        path: '/vault-server',
      ),
      DeskShot('08-follow-link-only', _vault(), path: follow),
      DeskShot(
        '08-follow-already',
        _vault(host: 'relay.dao.org'),
        path: follow,
      ),
      DeskShot(
        '08-follow-leaves',
        _vault(
          view: RelayMoveView(status: moveStatus(host: 'other.example.org')),
        ),
        path: follow,
      ),
      DeskShot(
        '08-follow-other-vault',
        _vault(),
        path:
            '/vault-server/follow?link=${Uri.encodeQueryComponent(moveLinkTo('other'))}',
      ),
      DeskShot(
        '09-move-link-bad',
        _vault(),
        path: '/vault-server/link',
        act: _type(['nonsense']),
      ),
      DeskShot(
        '09-move-link-good',
        _vault(),
        path: '/vault-server/link',
        act: _type([moveLinkTo(vaultId)]),
      ),
      DeskShot(
        '11-zcash-custom',
        _vault(zcashServer: 'https://node.dao.org:443'),
        path: '/zcash-server',
      ),
      DeskShot(
        '11-zcash-custom-bad',
        _vault(),
        path: '/zcash-server',
        act: (tester) async {
          await _tap('Custom server')(tester);
          await _type(['not an address'], press: 'Test and save')(tester);
        },
      ),
      DeskShot(
        '11-zcash-no-vault',
        _vault(state: _NoVault()),
        path: '/zcash-server',
      ),
      DeskShot(
        '12-pick-server-old',
        _vault(answers: _tooOld),
        path: '/pick-server',
        extra: _pick,
      ),
      DeskShot(
        '12-pick-server-current',
        _vault(),
        path: '/pick-server',
        extra: const RelayPickerArgs(
          title: 'Move to',
          selectedUrl: 'https://server.zafe.cash',
          currentUrl: 'https://server.zafe.cash',
        ),
      ),
      DeskShot(
        '12-pick-server-bad',
        _vault(),
        path: '/pick-server',
        extra: _pick,
        act: _type(['relay.dao.org/x'], press: 'Use this server'),
      ),
      DeskShot(
        '12-pick-server-no-vault',
        _vault(state: _NoVault()),
        path: '/pick-server',
        extra: _pick,
      ),
      DeskShot('12-pick-server-blank', _vault(), path: '/pick-server'),
      DeskShot(
        '13-payment-request-checked',
        _vault(vaults: 3),
        path: '/payment-request',
        extra: _link('zcash:$fullAddress?amount=12.5'),
        act: _tap(
          'I know who sent this, and the address and amount are what I expect',
        ),
      ),
      DeskShot(
        '13-payment-request-pick',
        _vault(vaults: 3),
        path: '/payment-request',
        extra: _link('zcash:$fullAddress?amount=12.5'),
        act: _tap('Change'),
      ),
      DeskShot(
        '13-payment-request-draft',
        _vault(),
        path: '/payment-request',
        extra: _draft(const Duration(minutes: 8)),
      ),
      DeskShot(
        '13-payment-request-draft-old',
        _vault(),
        path: '/payment-request',
        extra: _draft(const Duration(days: -3000)),
      ),
      DeskShot(
        '14-unapproved-one',
        () => deskWith(items: sentTwo, left: [spent('x' * 64)]),
        path: '/unapproved',
      ),
      DeskShot('14-unapproved-none', _vault(), path: '/unapproved'),
      DeskShot(
        '15-diagnostics-long',
        () {
          final file = File('${support.path}/zafe-desk-shot.log')
            ..writeAsStringSync(
              [
                for (var i = 0; i < 40; i++)
                  '2026-12-2${i % 9} 14:03 sync: the server did not answer in '
                      'time, trying again in ${i + 1} s',
              ].join('\n'),
            );
          CrashLog.instance = CrashLog(file);
          return _vault()();
        },
        path: '/diagnostics',
        act: _finish,
      ),
      DeskShot(
        '16-link-intro-unchecked',
        _vault(
          computers: const LinkedComputersState(loaded: true, error: 'down'),
        ),
        path: '/linked-computers',
      ),
      DeskShot(
        '16-linked-revoked',
        _vault(
          computers: LinkedComputersState(
            loaded: true,
            error: 'down',
            rows: [
              _computer('b', 'Windows computer'),
              _computer('c', 'Linux computer', revoked: true),
            ],
          ),
        ),
        path: '/linked-computers',
      ),
      DeskShot(
        '16-linked-unlink',
        _vault(
          computers: LinkedComputersState(
            loaded: true,
            rows: [_computer('b', 'Windows computer')],
          ),
        ),
        path: '/linked-computers',
        act: _tap('Unlink'),
      ),
      DeskShot(
        '17-scan-link-rejected',
        _vault(),
        path: '/scan-link',
        act: (tester) async {
          await _tap('Paste link')(tester);
          await _finish(tester);
        },
      ),
      for (final (name, code) in [
        ('waiting', 'wait'),
        ('words', 'words'),
        ('expired', 'expired'),
        ('failed', 'failed'),
      ])
        DeskShot(
          '18-link-check-$name',
          _vault(),
          path: '/link-check',
          extra: code,
          act: _finish,
        ),
    ]);
  });
  testWidgets('computer popovers and questions', (tester) async {
    Future<void> leftover(
      BuildContext context,
      WidgetRef ref,
      SetupLeft left,
    ) => afterRemoving(context, ref, left, vaultId: vaultId, name: 'Grants');
    await shootDesk(tester, 'menus', [
      DeskShot('01-switcher-one', _vault(), act: _tap('Grants')),
      DeskShot('01-switcher-three', _vault(vaults: 3), act: _tap('Grants')),
      DeskShot(
        '01-switcher-waiting',
        _vault(state: _WaitingVaults()),
        act: _tap('Grants'),
      ),
      DeskShot('02-sync', _vault(), act: _tap('Synced')),
      DeskShot(
        '02-sync-server-away',
        _vault(
          relayError: const ZafeError(
            kind: ZafeErrorKind.network,
            message: 'relay',
            endpoint: ZafeEndpoint.relay,
          ),
        ),
        act: (tester) async {
          await tester.tap(find.textContaining('server').last);
          await settleDesk(tester);
        },
      ),
      DeskShot(
        '03-follow-server',
        _vault(
          relayError: const ZafeError(
            kind: ZafeErrorKind.relayForked,
            message: 'relay',
            endpoint: ZafeEndpoint.relay,
          ),
        ),
        path: '/status',
        act: _tap('Follow the server instead'),
      ),
      DeskShot(
        '04-keep-running',
        _vault(),
        act: _asks(
          (context, _) => showAppConfirm(
            context,
            title: 'Keep Zafe running?',
            body: quitBody(canSign: true),
            confirmLabel: 'Keep running',
            cancelLabel: 'Quit',
            destructive: false,
          ),
        ),
      ),
      DeskShot(
        '05-already-in-a-vault',
        _vault(state: _NoVault()),
        path: '/welcome',
        act: _tap('Get back into a vault'),
      ),
      DeskShot(
        '06-unfinished',
        _vault(),
        act: _asks((c, ref) => offerUnfinished(c, ref, vaultId)),
      ),
      for (final left in [SetupLeft.unsaved, SetupLeft.unchecked])
        DeskShot(
          '07-remove-${left.name}',
          _vault(vaults: 3),
          path: '/vaults',
          act: _asks((c, ref) => leftover(c, ref, left)),
        ),
      DeskShot(
        '07-remove-signed',
        _vault(vaults: 3),
        path: '/vaults',
        act: _asks((c, ref) => leftover(c, ref, SetupLeft.mayExist)),
      ),
      DeskShot(
        '07-remove-failed',
        _vault(vaults: 3),
        path: '/vaults',
        act: _asks(
          (c, ref) => removeAsTold(
            c,
            ref,
            vaultId: vaultId,
            name: 'Grants',
            remove: () async => throw StateError('disk'),
          ),
        ),
      ),
    ]);
  });
}
