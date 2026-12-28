import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import '../../test/support/desk_change.dart';
import '../../test/support/desk_states.dart';
import '../../test/support/fakes.dart';
import '../../test/support/payments.dart';
import 'desk_kit.dart';

Future<void> _wait(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 700));
  }
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label).last);
  await tester.pump();
  await tester.tap(find.text(label).last);
  await _wait(tester);
}

Future<void> _cancel(WidgetTester tester) async {
  await _tap(tester, 'Cancel for everyone');
  await pressSeen(tester, 'Cancel for everyone');
}

Future<void> _open(WidgetTester tester, String line) async {
  await _tap(tester, line);
}

void main() {
  setUpAll(() {
    for (final channel in ['xyz.zafe/clipboard']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(channel), (_) async => null);
    }
  });

  testWidgets('computer: states of the seventh review', (tester) async {
    await shootDesk(tester, 'news', [
      for (final (name, answer) in [
        ('01-cancel-not-taken', notTaken),
        ('02-cancel-refused', refusedByNetwork),
      ])
        DeskShot(
          name,
          path: '/proposal/w',
          act: _cancel,
          () => deskWith(
            items: [waiting],
            failCancel: answer,
            after: (_) => [cancelRefused],
          ),
        ),
      DeskShot(
        '03-cancel-refused-home',
        act: _cancel,
        () => deskWith(items: [waiting], failCancel: refusedByNetwork),
      ),
      DeskShot(
        '04-expired-counted',
        path: '/proposal/w',
        () => deskWith(items: [countedExpired], policy: policyNow()),
      ),
      DeskShot(
        '05-expired-linked',
        path: '/proposal/w',
        () => linkedHome(items: [countedExpired]),
      ),
      for (final (name, path) in [
        ('06-busy-home', '/home'),
        ('07-busy-status', '/status'),
        ('08-busy-activity', '/activity'),
        ('09-busy-signers', '/signers'),
        ('10-busy-change', '/signers/change/c1'),
        ('11-busy-payment', '/proposal/a'),
      ])
        DeskShot(
          name,
          path: path,
          () => deskWith(
            items: [asked, waiting, ...sentTwo],
            changes: [if (path.startsWith('/signers')) changeApprove],
            relayError: relayBusyError,
          ),
        ),
      DeskShot(
        '12-aside',
        path: '/activity',
        () => deskWith(items: sentTwo, aside: threeAside),
      ),
      DeskShot(
        '13-aside-open',
        path: '/activity',
        act: (t) => _open(t, '3 transactions aren\'t shown'),
        () => deskWith(items: sentTwo, aside: threeAside),
      ),
      DeskShot(
        '14-aside-many',
        path: '/activity',
        act: (t) => _open(t, '300 transactions aren\'t shown'),
        () => deskWith(aside: manyAside),
      ),
      DeskShot(
        '15-aside-only',
        path: '/activity',
        () => deskWith(aside: threeAside.take(1).toList()),
      ),
      for (final (name, path) in [
        ('17-linked-aside', '/activity'),
        ('18-linked-busy', '/status'),
      ])
        DeskShot(
          name,
          path: path,
          () => deskWith(
            items: sentTwo,
            aside: threeAside,
            vault: LinkedVaultState(),
            relayError: path == '/status' ? relayBusyError : null,
          ),
        ),
      DeskShot(
        '16-times-dont-match',
        path: '/status',
        () => deskWith(serverClock: serverClock(rust.HeightCheck.wrongTime)),
      ),
    ]);
  });
}
