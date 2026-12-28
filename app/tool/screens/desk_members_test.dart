import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/desktop/desk_activity.dart' show DeskSegmented;
import 'package:zafe/src/providers/setup_step.dart' show lastLookKey;
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import '../../test/support/desk_change.dart';
import '../../test/support/desk_states.dart';
import '../../test/support/fakes.dart';
import '../../test/support/payments.dart';
import 'desk_kit.dart';

Future<void> _press(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label).last);
  await tester.pump();
  await tester.tap(find.text(label).last);
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

Future<void> _words(WidgetTester tester) async {
  await _press(tester, 'I saved them');
  const list = [
    'abandon',
    'category',
    'disorder',
    'electric',
    'february',
    'general',
    'happy',
    'industry',
    'journey',
    'kangaroo',
    'language',
    'mushroom',
  ];
  final fields = find.byType(EditableText);
  for (var i = 0; i < 3; i++) {
    final label = tester
        .widgetList(find.textContaining(RegExp(r'^Word \d+$')))
        .elementAt(i);
    final n = int.parse('$label'.split('Word ')[1].split('"').first);
    await tester.enterText(fields.at(i), list[n - 1]);
    await tester.pump();
  }
}

class _WithInvite extends FakeVaultState {
  @override
  String? get invite => 'zafe-join-v1:abc';
}

Future<void> _files(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _make(WidgetTester tester) async {
  await _press(tester, 'Create backup');
  await _files(tester);
}

List<Override> _away() {
  final overrides = _busy();
  keptPreferences({
    lastLookKey(FakeVaultState().activeId!): DateTime(
      2026,
      12,
      16,
      18,
      30,
    ).toIso8601String(),
  });
  return overrides;
}

List<Override> _busy({bool linked = false}) => signersWith(
  vault: linked ? LinkedVaultState() : null,
  items: [...fourPayments, ...sentTwo],
  changes: [changeOthers],
  policy: policyNow(changes: [limitChange('p1', policy: policyOf(200))]),
  before: sentBeforeTheChange,
  past: MemoryPastChanges(),
  received: [
    _received('r1', 25, now.subtract(const Duration(hours: 3)), 'Donation'),
    _received('r2', 5, now.subtract(const Duration(days: 4)), ''),
  ],
);

rust.ReceivedInfo _received(
  String txid,
  double amount,
  DateTime at,
  String memo,
) => rust.ReceivedInfo(
  txid: txid,
  amountZat: zat(amount),
  minedHeight: heightAt(at),
  blockTimeSecs: secs(at).toInt(),
  confirmations: 9,
  memo: memo,
  isCoinbase: false,
);

final _quietOnes = rust.ContactInfo(
  readAt: secs(now),
  others: [
    rust.HeardFrom(
      signer: ravi,
      lastHeardAt: secs(now.subtract(const Duration(days: 40))),
      knowsOtherEntries: false,
    ),
    rust.HeardFrom(
      signer: maya,
      lastHeardAt: secs(now),
      knowsOtherEntries: false,
    ),
  ],
);

void main() {
  final support = Directory.systemTemp.createTempSync('zafe-desk-members');
  setUpAll(() {
    for (final (channel, answer) in [
      ('plugins.flutter.io/path_provider', support.path),
      ('xyz.zafe/clipboard', null),
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            MethodChannel(channel),
            (_) async => answer,
          );
    }
  });
  tearDownAll(() => support.deleteSync(recursive: true));

  testWidgets('computer signers page', (tester) async {
    await shootDesk(tester, 'signers', [
      const DeskShot('01-signers', signersWith, path: '/signers'),
      DeskShot(
        '02-menu',
        signersWith,
        path: '/signers',
        act: (t) => _press(t, 'Ravi'),
      ),
      DeskShot(
        '03-no-backup-not-seen',
        () => signersWith(
          backups: {maya},
          isBackedUp: false,
          contact: _quietOnes,
        ),
        path: '/signers',
      ),
      for (final (name, c) in [
        ('04-change-waits', changeOthers),
        ('05-change-moving', changeMoving),
        ('06-moved', changeMoved),
      ])
        DeskShot(name, () => signersWith(changes: [c]), path: '/signers'),
      DeskShot(
        '07-rename',
        signersWith,
        path: '/signers',
        act: (t) async {
          await _press(t, 'Ravi');
          await _press(t, 'Rename');
        },
      ),
      DeskShot(
        '08-my-name',
        signersWith,
        path: '/signers',
        act: (t) => _press(t, 'You'),
      ),
      DeskShot(
        '09-nine',
        () => signersWith(vault: NineVaultState(), named: longNames),
        path: '/signers',
      ),
      DeskShot(
        '10-newcomer',
        () => signersWith(vault: JoinedVaultState(total: 0), inEffect: false),
        path: '/signers',
      ),
    ]);
  });

  testWidgets('computer receive', (tester) async {
    await shootDesk(tester, 'receive', [
      const DeskShot('01-receive', signersWith, path: '/receive'),
      DeskShot(
        '02-before-the-move',
        () => signersWith(changes: [changeMoving]),
        path: '/receive',
      ),
      DeskShot(
        '03-before-the-move-stuck',
        () => signersWith(changes: [strandsMoving]),
        path: '/receive',
      ),
      DeskShot(
        '04-moved-soon',
        () => signersWith(changes: [movedSoon]),
        path: '/receive',
      ),
      DeskShot(
        '05-moved-switch',
        () => signersWith(changes: [changeMoved]),
        path: '/receive',
      ),
      DeskShot(
        '06-left',
        () => signersWith(changes: [changeLeft]),
        path: '/receive',
      ),
      DeskShot(
        '07-needs-backup',
        () => signersWith(
          isBackedUp: false,
          noAddress: const ZafeError(
            kind: ZafeErrorKind.backupFirst,
            message: 'backup',
            endpoint: ZafeEndpoint.none,
          ),
        ),
        path: '/receive',
      ),
      DeskShot(
        '08-offline',
        () => signersWith(noAddress: offlineError),
        path: '/receive',
      ),
      DeskShot(
        '09-newcomer',
        () => signersWith(vault: JoinedVaultState(total: 0), inEffect: false),
        path: '/receive',
      ),
      DeskShot(
        '10-request',
        signersWith,
        path: '/receive',
        act: (t) => _press(t, 'Request an amount'),
      ),
    ]);
  });

  testWidgets('computer activity', (tester) async {
    Future<void> pick(WidgetTester t, String label) async {
      await t.tap(
        find
            .descendant(
              of: find.byWidgetPredicate((w) => w is DeskSegmented),
              matching: find.text(label),
            )
            .last,
      );
      await t.pump(const Duration(seconds: 1));
    }

    await shootDesk(tester, 'activity', [
      const DeskShot('01-all', _busy, path: '/activity'),
      const DeskShot('02-since-you-looked', _away, path: '/activity'),
      DeskShot(
        '03-since-lower',
        _away,
        path: '/activity',
        act: (t) async {
          await t.dragFrom(const Offset(600, 300), const Offset(0, -330));
        },
      ),
      DeskShot(
        '04-needs-you',
        _busy,
        path: '/activity',
        act: (t) => pick(t, 'Needs you'),
      ),
      DeskShot(
        '05-sent',
        _busy,
        path: '/activity',
        act: (t) => pick(t, 'Sent'),
      ),
      DeskShot(
        '06-received',
        _busy,
        path: '/activity',
        act: (t) => pick(t, 'Received'),
      ),
      DeskShot(
        '07-nothing-needs-you',
        () => signersWith(items: sentTwo),
        path: '/activity',
        act: (t) => pick(t, 'Needs you'),
      ),
      const DeskShot('08-empty', signersWith, path: '/activity'),
      const DeskShot('09-before-a-change', _busy, path: '/left/gone'),
      const DeskShot('10-not-found', _busy, path: '/left/nope'),
    ]);
  });

  testWidgets('computer backup', (tester) async {
    await shootDesk(tester, 'backup', [
      const DeskShot('01-words', signersWith, path: '/export'),
      DeskShot(
        '02-check',
        signersWith,
        path: '/export',
        act: (t) => _press(t, 'I saved them'),
      ),
      const DeskShot('03-checked', signersWith, path: '/export', act: _words),
      DeskShot(
        '04-password',
        () => signersWith(asksPassword: true),
        path: '/export',
        act: (t) async {
          await _words(t);
          await _press(t, 'Create backup');
        },
      ),
      DeskShot(
        '05-ready',
        () => signersWith(vault: _WithInvite()),
        path: '/export',
        act: (t) async {
          await _words(t);
          await _make(t);
        },
      ),
      DeskShot(
        '06-copied',
        () => signersWith(vault: _WithInvite()),
        path: '/export',
        act: (t) async {
          await _words(t);
          await _make(t);
          await _press(t, 'Copy as text');
          await _files(t);
        },
      ),
      DeskShot(
        '07-leave-without',
        () => signersWith(vault: _WithInvite()),
        path: '/export',
        act: (t) async {
          await _words(t);
          await _make(t);
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pump(const Duration(seconds: 1));
        },
      ),
      DeskShot(
        '08-from-a-change',
        () => signersWith(changes: [changeBackup]),
        path: '/signers/change/c1',
        act: (t) => _press(t, 'Back up now'),
      ),
    ]);
  });

  testWidgets('computer that is linked', (tester) async {
    final linked = LinkedVaultState();
    await shootDesk(tester, 'linked', [
      DeskShot(
        '01-signers',
        () => signersWith(vault: linked),
        path: '/signers',
      ),
      DeskShot(
        '02-signers-changing',
        () => signersWith(vault: linked, changes: [watched(changeMoving)]),
        path: '/signers',
      ),
      for (final (name, c) in [
        ('03-waiting-to-join', changeInvited),
        ('04-words', changeWords),
        ('04b-backup', changeBackup),
        ('05-approve', changeApprove),
        ('06-blocked', inTheWay),
        ('07-moving', changeMoving),
        ('08-moved', changeMoved),
        ('09-lapsed', changeLapsed),
        ('10-left', changeLeft),
      ])
        DeskShot(
          name,
          () => signersWith(
            vault: linked,
            changes: [watched(c)],
            items: [if (c == inTheWay) waiting],
            relayError: c == changeMoved
                ? const ZafeError(
                    kind: ZafeErrorKind.linkedVaultChanged,
                    message: 'changed',
                    endpoint: ZafeEndpoint.none,
                  )
                : null,
          ),
          path: '/signers/change/c1',
        ),
      DeskShot(
        '11-receive',
        () => signersWith(vault: linked),
        path: '/receive',
      ),
      DeskShot(
        '11b-receive-needs-backup',
        () => signersWith(
          vault: linked,
          noAddress: const ZafeError(
            kind: ZafeErrorKind.backupFirst,
            message: 'backup',
            endpoint: ZafeEndpoint.none,
          ),
        ),
        path: '/receive',
      ),
      DeskShot(
        '12-receive-replaced',
        () => signersWith(vault: linked, changes: [watched(changeMoving)]),
        path: '/receive',
      ),
      DeskShot(
        '13a-receive-phone-first',
        () => signersWith(
          vault: linked,
          relayError: const ZafeError(
            kind: ZafeErrorKind.linkedVaultPhoneFirst,
            message: 'changed',
            endpoint: ZafeEndpoint.none,
          ),
          noAddress: const ZafeError(
            kind: ZafeErrorKind.linkedVaultPhoneFirst,
            message: 'changed',
            endpoint: ZafeEndpoint.none,
          ),
        ),
        path: '/receive',
      ),
      DeskShot(
        '13-receive-moved',
        () => signersWith(
          vault: linked,
          relayError: const ZafeError(
            kind: ZafeErrorKind.linkedVaultChanged,
            message: 'changed',
            endpoint: ZafeEndpoint.none,
          ),
          noAddress: const ZafeError(
            kind: ZafeErrorKind.linkedVaultChanged,
            message: 'changed',
            endpoint: ZafeEndpoint.none,
          ),
        ),
        path: '/receive',
      ),
      DeskShot(
        '13d-receive-server-moved',
        () => signersWith(
          vault: linked,
          relayError: const ZafeError(
            kind: ZafeErrorKind.linkedVaultMoved,
            message: 'moved',
            endpoint: ZafeEndpoint.none,
          ),
          noAddress: const ZafeError(
            kind: ZafeErrorKind.linkedVaultMoved,
            message: 'moved',
            endpoint: ZafeEndpoint.none,
          ),
        ),
        path: '/receive',
      ),
      DeskShot(
        '13b-receive-left',
        () => signersWith(
          vault: linked,
          changes: [watched(changeLeft)],
          noAddress: const ZafeError(
            kind: ZafeErrorKind.linkedVaultChanged,
            message: 'changed',
            endpoint: ZafeEndpoint.none,
          ),
        ),
        path: '/receive',
      ),
      DeskShot(
        '13c-home-left',
        () => signersWith(vault: linked, changes: [watched(changeLeft)]),
      ),
      DeskShot('14-activity', () => _busy(linked: true), path: '/activity'),
    ]);
  });
}
