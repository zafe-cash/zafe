import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/network/tor_setting.dart';
import 'package:zafe/src/desktop/desk_heights.dart';
import 'package:zafe/src/desktop/desk_home.dart' show kNothingWaits;
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/tor_provider.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'desk_pages_test.dart' show desk;
import 'support/desk_states.dart';
import 'support/desktop.dart';
import 'support/fakes.dart';
import 'support/payments.dart';

const _all = [
  'Ask a second server',
  'Pick another Zcash server',
  'Move the vault to another server',
  'Try again',
];

List<String> shown() => [
  for (final label in _all)
    if (find.text(label).evaluate().isNotEmpty) label,
];

void main() {
  for (final (name, check, buttons) in [
    ('all is well', rust.HeightCheck.fits, const <String>[]),
    ('a server too far ahead', rust.HeightCheck.ahead, ['Ask a second server']),
    (
      'clocks that don\'t match',
      rust.HeightCheck.wrongTime,
      ['Pick another Zcash server'],
    ),
  ]) {
    desk('Status offers only what helps with $name', (tester) async {
      await pumpDesk(
        tester,
        path: '/status',
        overrides: deskWith(items: sentTwo, serverClock: serverClock(check)),
      );
      expect(shown(), buttons);
      expect(find.text('Diagnostic report'), findsOneWidget);
      expect(find.textContaining('Its newest block'), findsNothing);
      expect(find.textContaining('at most'), findsNothing);
    });
  }

  desk('the diagnostic report carries the block numbers', (tester) async {
    await pumpDesk(
      tester,
      path: '/status',
      overrides: deskWith(
        items: sentTwo,
        serverClock: readUntil(
          3543000,
          3543405,
          lastFullCheck: DateTime(2026, 12, 18, 9, 5),
        ),
      ),
    );
    final said = deskBlockHeights(
      tester.element(find.text('Diagnostic report')),
    );
    expect(said, contains('Zcash server\'s newest block 3543405'));
    expect(said, contains('Expected '));
    expect(said, contains('Read up to block 3543000'));
    expect(said, isNot(contains('Synced to')));
    expect(said, contains('History last checked in full Dec'));
  });

  for (final (connection, claims) in [
    (TorConnection.connected, true),
    (TorConnection.connecting, false),
    (TorConnection.failed, false),
  ]) {
    desk('Status claims Tor only when it is ${connection.name}', (
      tester,
    ) async {
      await pumpDesk(
        tester,
        path: '/status',
        overrides: [
          ...deskWith(),
          torProvider.overrideWith(() => _Tor(connection)),
        ],
      );
      expect(
        find.text('Connected through Tor'),
        claims ? findsOneWidget : findsNothing,
      );
    });
  }

  desk('Home says nothing waits only once activity is read', (tester) async {
    await pumpDesk(tester, overrides: deskWith());
    expect(find.text(kNothingWaits), findsOneWidget);
    (containerOf(tester).read(proposalsProvider.notifier) as RecordingProposals)
        .unload();
    await settleDesk(tester);
    expect(find.text(kNothingWaits), findsNothing);
    expect(find.text('Loading activity...'), findsOneWidget);
  });
}

class _Tor extends TorNotifier {
  _Tor(this.connection);

  final TorConnection connection;

  @override
  TorSetting build() => TorSetting(enabled: true, connection: connection);
}
