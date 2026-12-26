import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/rust/api/vault.dart' show InviteInfo;
import 'package:zafe/src/core/config/network_config.dart';
import 'package:zafe/src/core/config/relay_presets.dart';
import 'package:zafe/src/core/errors/sync_failure.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/features/onboarding/join_vault_screen.dart'
    show inviteFacts;
import 'package:zafe/src/features/settings/relay_picker.dart';
import 'package:zafe/src/rust/api/endpoints.dart';

import 'support/payments.dart' show maya;

RelayCheck _check({bool tooOld = false, bool push = true}) => RelayCheck(
  tooOld: tooOld,
  relayApiVersion: tooOld ? 0 : 2,
  push: push,
  createTokenRequired: false,
  maxMembers: 64,
  deliveryRetentionDays: 30,
);

void main() {
  group('relay address input', () {
    test('a bare host gets https', () {
      final r = parseRelayInput('relay.dao.org', network: 'main');
      expect(r.url, 'https://relay.dao.org');
      expect(r.token, isNull);
    });

    test('a token after # is split off, never part of the URL', () {
      final r = parseRelayInput(' relay.dao.org#s3cret ', network: 'main');
      expect(r.url, 'https://relay.dao.org');
      expect(r.token, 's3cret');
      final full = parseRelayInput(
        'https://relay.dao.org:8443#t',
        network: 'main',
      );
      expect(full.url, 'https://relay.dao.org:8443');
      expect(full.token, 't');
      expect(parseRelayInput('relay.dao.org#', network: 'main').token, isNull);
    });

    test('paths and plain http are refused', () {
      expect(parseRelayInput('relay.dao.org/x', network: 'main').url, isNull);
      expect(
        parseRelayInput('http://relay.dao.org', network: 'main').url,
        isNull,
      );
      expect(parseRelayInput('', network: 'main').error, isNotNull);
    });

    test('the build relay is listed and recognised', () {
      if (!kZafeRelayIsPlaceholder) {
        expect(relayPresetFor(kZafeRelayUrl), isNotNull);
      }
      expect(relayPresetFor('https://relay.dao.org'), isNull);
      for (final p in kMainnetRelayPresets) {
        expect(p.operator, isNotEmpty);
        expect(p.url, startsWith('https://'));
      }
    });
  });

  test(
    'a relay check result is usable only when it answered and is current',
    () {
      expect(const RelayCheckResult.checking().usable, isFalse);
      expect(const RelayCheckResult.failed('x').usable, isFalse);
      expect(RelayCheckResult.ok(_check(tooOld: true)).usable, isFalse);
      expect(RelayCheckResult.ok(_check(tooOld: true)).tooOld, isTrue);
      expect(RelayCheckResult.ok(_check()).usable, isTrue);
    },
  );

  test('an invite names its size and its server in rows of their own', () {
    const name = 'Grants · 5 of 5 · relay.zafe.cash';
    const info = InviteInfo(
      vaultId: 'v',
      name: name,
      threshold: 2,
      members: 3,
      creatorHex: maya,
      relayUrl: 'https://relay.dao.org',
    );
    expect(inviteFacts(info), [
      ('To send', '2 of 3 signers'),
      ('Server', 'relay.dao.org'),
    ]);
    expect(inviteFacts(info, isToChange: true).last.$1, 'Invited by');
  });

  group('outage', () {
    final now = DateTime(2026, 10, 25, 15, 0);

    test('since: the time today, the date before', () {
      expect(formatSince(DateTime(2026, 10, 25, 9, 14), now: now), '09:14');
      expect(formatSince(DateTime(2026, 10, 24, 23, 59), now: now), 'Oct 24');
    });

    test('Home says the server is down; since when is on Status', () {
      const f = SyncFailure(kind: SyncFailureKind.relayUnreachable);
      expect(f.statusLabel, 'Can\'t reach server');
      expect(f.explanation, contains('funds are safe'));
      expect(f.explanation, contains('until the server is back'));
    });

    test('Unix seconds from Rust', () {
      expect(fromUnixSeconds(null), isNull);
      expect(
        fromUnixSeconds(BigInt.from(1761384840))!.millisecondsSinceEpoch,
        1761384840000,
      );
    });
  });

  group('picker', () {
    Future<List<RelayChoice?>> open(
      WidgetTester tester,
      String current, {
      Future<void>? answersAfter,
    }) async {
      final popped = <RelayChoice?>[];
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: AppTheme(
              data: AppThemeData.dark,
              child: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () async => popped.add(
                      await Navigator.of(context).push<RelayChoice>(
                        MaterialPageRoute(
                          builder: (_) => AppTheme(
                            data: AppThemeData.dark,
                            child: RelayPickerScreen(
                              title: 'Move to',
                              initialUrl: current,
                              currentUrl: current,
                              check: (_) async {
                                await answersAfter;
                                return RelayCheckResult.ok(_check());
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return popped;
    }

    testWidgets('the current server is shown but never chosen', (tester) async {
      final popped = await open(tester, 'https://relay-a.example.org');
      expect(find.text('Current'), findsOneWidget);
      await tester.tap(find.text('Use this server'));
      await tester.pumpAndSettle();
      expect(popped, isEmpty);
    });

    testWidgets('a typed address counts without the keyboard\'s Done', (
      tester,
    ) async {
      final popped = await open(tester, 'https://relay-a.example.org');
      await tester.enterText(find.byType(TextField), 'relay-b.example.org');
      await tester.pump();
      await tester.tap(find.text('Use this server'));
      await tester.pumpAndSettle();
      expect(popped.single?.url, 'https://relay-b.example.org');
    });

    testWidgets('a server picked during the check isn\'t taken by itself', (
      tester,
    ) async {
      final answer = Completer<void>();
      final popped = await open(
        tester,
        'https://relay-a.example.org',
        answersAfter: answer.future,
      );
      await tester.enterText(find.byType(TextField), 'relay-b.example.org');
      await tester.pump();
      await tester.tap(find.text('Use this server'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'relay-c.example.org');
      await tester.pump();
      answer.complete();
      await tester.pumpAndSettle();
      expect(popped, isEmpty);
    });
  });

  test('same relay URL', () {
    expect(
      sameRelayUrl('https://Relay.example.org', 'https://relay.example.org/'),
      isTrue,
    );
    expect(
      sameRelayUrl('http://127.0.0.1:18902', 'http://127.0.0.1:18903'),
      isFalse,
    );
    expect(
      sameRelayUrl('http://127.0.0.1:18902', 'https://127.0.0.1:18902'),
      isFalse,
    );
  });
}
