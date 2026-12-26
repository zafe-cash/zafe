import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/features/onboarding/invite_link.dart';
import 'package:zafe/src/features/relay_move/move_link.dart';

const _oldAppClaims = {
  'zafe://join',
  'zafe://move',
  'zafe-testnet://join',
  'zafe-testnet://move',
  'https://zafe.cash/join',
  'https://zafe.cash/join/',
  'https://zafe.cash/move',
  'https://zafe.cash/move/',
  'https://testnet.zafe.cash/join',
  'https://testnet.zafe.cash/join/',
  'https://testnet.zafe.cash/move',
  'https://testnet.zafe.cash/move/',
};

const _builds = [
  (id: 'cash.zafe.app', host: 'zafe.cash'),
  (id: 'cash.zafe.app.testnet', host: 'testnet.zafe.cash'),
];

Set<String> _claims(String manifest) {
  final claims = <String>{};
  for (final filter in RegExp(
    r'<intent-filter[^>]*>(.*?)</intent-filter>',
    dotAll: true,
  ).allMatches(manifest)) {
    Iterable<String> all(String name) => RegExp(
      'android:$name="([^"]*)"',
    ).allMatches(filter.group(1)!).map((m) => m.group(1)!);
    for (final scheme in all('scheme')) {
      final hosts = all('host');
      if (hosts.isEmpty) claims.add('$scheme:');
      for (final host in hosts) {
        final paths = all('path');
        if (paths.isEmpty) claims.add('$scheme://$host');
        for (final path in paths) {
          claims.add('$scheme://$host$path');
        }
      }
    }
  }
  return claims;
}

void main() {
  final manifest = File(
    'android/app/src/main/AndroidManifest.xml',
  ).readAsStringSync();

  test('a link another app opens lands in the one open Zafe', () {
    final activities = RegExp(
      r'<activity\s[^>]*>',
    ).allMatches(manifest).map((m) => m.group(0)!).toList();
    expect(activities, hasLength(1));
    expect(activities.single, contains('android:launchMode="singleTask"'));
    expect(activities.single, contains('android:taskAffinity=""'));
  });

  test('no link is claimed by both this app and the old one', () {
    for (final build in _builds) {
      final claims = _claims(
        manifest
            .replaceAll(r'${applicationId}', build.id)
            .replaceAll(r'${zafeLinkHost}', build.host),
      );
      expect(claims, {
        'zcash:',
        '${build.id}://invite',
        'https://${build.host}/invite',
        'https://${build.host}/invite/',
        '${build.id}://move-server',
        'https://${build.host}/move-server',
        'https://${build.host}/move-server/',
      });
      expect(claims.intersection(_oldAppClaims), isEmpty);
    }
  });

  test('the invites this app makes are links it claims', () {
    const invite = 'zafe-invite-v5:00ff';
    expect(
      inviteLink(invite, linkHost: 'zafe.cash'),
      'https://zafe.cash/invite#$invite',
    );
    expect(inviteLink(invite), 'cash.zafe.app://invite?invite=$invite');
  });

  test('the move links this app makes are links it claims and reads', () {
    const fromCore = 'https://zafe.cash/move-server#0100ab';
    expect(sharedMoveLink(fromCore, linkHost: 'zafe.cash'), fromCore);
    expect(
      sharedMoveLink(fromCore, linkHost: 'testnet.zafe.cash'),
      'https://testnet.zafe.cash/move-server#0100ab',
    );
    expect(
      sharedMoveLink(fromCore, linkHost: ''),
      'cash.zafe.app://move-server#0100ab',
    );
    for (final host in ['', 'zafe.cash', 'testnet.zafe.cash']) {
      final link = Uri.parse(sharedMoveLink(fromCore, linkHost: host));
      expect(isMoveLink(link, linkHost: host), isTrue, reason: '$link');
      expect(isInviteLink(link, linkHost: host), isFalse, reason: '$link');
    }
  });

  test('only move links are read as move links', () {
    bool isMove(String link) =>
        isMoveLink(Uri.parse(link), linkHost: 'testnet.zafe.cash');
    expect(isMove('https://ZAFE.cash/move-server/#0100ab'), isTrue);
    expect(isMove('cash.zafe.app.testnet://move-server#0100ab'), isTrue);
    for (final other in [
      'https://zafe.cash/move#0100ab',
      'https://zafe.cash/invite#zafe-invite-v5:00',
      'https://evil.example/move-server#0100ab',
      'cash.zafe.app://invite?invite=zafe-invite-v5:00',
      'zcash:u1abc?amount=1',
    ]) {
      expect(isMove(other), isFalse, reason: other);
    }
  });
}
