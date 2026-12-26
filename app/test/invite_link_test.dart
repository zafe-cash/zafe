import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/features/onboarding/invite_link.dart';

void main() {
  const invite = 'zafe-invite-v5:0a1b2c3d4e5f60718293a4b5c6d7e8f9';

  group('inviteLink', () {
    test('embeds a URL-safe invite as is', () {
      expect(inviteLink(invite), 'cash.zafe.app://invite?invite=$invite');
    });

    test('percent-encodes anything else and round-trips', () {
      const odd = 'zafe-invite-v5:a b&c=d/e+f';
      final link = inviteLink(odd);
      expect(link, isNot(contains(' ')));
      expect(link, isNot(contains('&c')));
      expect(inviteFromLink(Uri.parse(link)), odd);
    });

    test('trims the invite', () {
      expect(
        inviteLink('  $invite\n'),
        'cash.zafe.app://invite?invite=$invite',
      );
    });
  });

  group('inviteFromLink', () {
    String? from(String s) => inviteFromLink(Uri.parse(s));

    test('round-trips', () {
      expect(from(inviteLink(invite)), invite);
    });

    test('accepts an encoded colon and upper-case scheme/host', () {
      expect(
        from(
          'cash.zafe.app://invite?invite=${invite.replaceFirst(':', '%3A')}',
        ),
        invite,
      );
      expect(from('CASH.ZAFE.APP://INVITE?invite=$invite'), invite);
      expect(from('cash.zafe.app://invite/?invite=$invite'), invite);
      expect(from('cash.zafe.app.testnet://invite?invite=$invite'), invite);
    });

    test('rejects other schemes', () {
      expect(from('https://join?invite=$invite'), isNull);
      expect(from('http://zafe.xyz/join?invite=$invite'), isNull);
      expect(from('zcash://join?invite=$invite'), isNull);
      expect(from('zafe-invite-v5:abcd'), isNull);
    });

    test('rejects other hosts and paths', () {
      expect(from('cash.zafe.app://pay?invite=$invite'), isNull);
      expect(
        from('cash.zafe.app://invite.evil.example?invite=$invite'),
        isNull,
      );
      expect(from('cash.zafe.app://invite/other?invite=$invite'), isNull);
      expect(from('cash.zafe.app:invite?invite=$invite'), isNull);
    });

    test('rejects missing, empty, repeated or foreign invites', () {
      expect(from('cash.zafe.app://invite'), isNull);
      expect(from('cash.zafe.app://invite?invite='), isNull);
      expect(from('cash.zafe.app://invite?other=$invite'), isNull);
      expect(
        from('cash.zafe.app://invite?invite=$invite&invite=$invite'),
        isNull,
      );
      expect(from('cash.zafe.app://invite?invite=hello'), isNull);
      expect(from('cash.zafe.app://invite?invite=zafe-backup-v1:abcd'), isNull);
    });

    test('rejects bad percent-encoding', () {
      expect(
        inviteFromLink(Uri.parse('cash.zafe.app://invite?invite=%zz')),
        isNull,
      );
    });
  });

  group('extractInvite', () {
    test('accepts a raw invite or a link', () {
      expect(extractInvite(invite), invite);
      expect(extractInvite('  $invite \n'), invite);
      expect(extractInvite(inviteLink(invite)), invite);
    });

    test('finds the invite inside a shared message', () {
      expect(
        extractInvite('Join "Ops fund" on Zafe: ${inviteLink(invite)}'),
        invite,
      );
      expect(extractInvite('here:\n$invite\nthanks'), invite);
    });

    test('rejects everything else', () {
      expect(extractInvite(''), isNull);
      expect(extractInvite('   '), isNull);
      expect(extractInvite('hello world'), isNull);
      expect(extractInvite('https://example.com/join?invite=$invite'), isNull);
      expect(extractInvite('cash.zafe.app://pay?invite=$invite'), isNull);
      expect(extractInvite('zafe-backup-v1:abcd'), isNull);
    });
  });

  group('https links (ZAFE_LINK_HOST set)', () {
    const host = 'zafe.example';
    String link(String i) => inviteLink(i, linkHost: host);
    String? from(String s) => inviteFromLink(Uri.parse(s), linkHost: host);

    test('puts the invite in the fragment on the invite path', () {
      expect(link(invite), 'https://zafe.example/invite#$invite');
      expect(link('  $invite\n'), 'https://zafe.example/invite#$invite');
      expect(inviteLink(invite, linkHost: 'Zafe.Example'), link(invite));
    });

    test('round-trips, also when the invite needs encoding', () {
      expect(from(link(invite)), invite);
      const odd = 'zafe-invite-v5:a b#c?d/e+f%';
      final encoded = link(odd);
      expect(Uri.parse(encoded).hasQuery, isFalse);
      expect(from(encoded), odd);
    });

    test('accepts a trailing slash, upper-case host and an encoded colon', () {
      expect(from('https://zafe.example/invite/#$invite'), invite);
      expect(from('HTTPS://ZAFE.EXAMPLE/invite#$invite'), invite);
      expect(from('https://zafe.example:443/invite#$invite'), invite);
      expect(
        from('https://zafe.example/invite#${invite.replaceFirst(':', '%3A')}'),
        invite,
      );
    });

    test('rejects other hosts, schemes, ports and user info', () {
      expect(from('https://evil.example/invite#$invite'), isNull);
      expect(from('https://zafe.example.evil.example/invite#$invite'), isNull);
      expect(from('https://sub.zafe.example/invite#$invite'), isNull);
      expect(from('http://zafe.example/invite#$invite'), isNull);
      expect(from('https://zafe.example:8443/invite#$invite'), isNull);
      expect(from('https://user@zafe.example/invite#$invite'), isNull);
    });

    test('rejects other paths, a query, and missing or foreign fragments', () {
      expect(from('https://zafe.example/#$invite'), isNull);
      expect(from('https://zafe.example/invite/x#$invite'), isNull);
      expect(from('https://zafe.example/invitex#$invite'), isNull);
      expect(from('https://zafe.example/invite?invite=$invite'), isNull);
      expect(from('https://zafe.example/invite?x=1#$invite'), isNull);
      expect(from('https://zafe.example/invite'), isNull);
      expect(from('https://zafe.example/invite#'), isNull);
      expect(from('https://zafe.example/invite#hello'), isNull);
      expect(from('https://zafe.example/invite#zafe-backup-v1:abcd'), isNull);
      expect(from('https://zafe.example/invite#%zz'), isNull);
    });

    test('scheme links keep working', () {
      expect(from('cash.zafe.app://invite?invite=$invite'), invite);
    });

    test('isInviteLink recognises both forms, valid or not', () {
      bool isLink(String s) => isInviteLink(Uri.parse(s), linkHost: host);
      expect(isLink('https://zafe.example/invite#hello'), isTrue);
      expect(isLink('cash.zafe.app://invite'), isTrue);
      expect(isLink('https://evil.example/invite#$invite'), isFalse);
      expect(
        isInviteLink(Uri.parse('https://zafe.example/invite#$invite')),
        isFalse,
      );
    });

    test('extractInvite finds an https link in a message', () {
      expect(
        extractInvite('Join on Zafe: ${link(invite)} thanks', linkHost: host),
        invite,
      );
      expect(
        extractInvite('https://evil.example/invite#$invite', linkHost: host),
        isNull,
      );
    });
  });

  test('links of the old app are never this app\'s', () {
    const host = 'zafe.example';
    for (final link in [
      'zafe://join?invite=$invite',
      'zafe-testnet://join?invite=$invite',
      'https://zafe.example/join#$invite',
      'https://zafe.example/move#00ff',
    ]) {
      final uri = Uri.parse(link);
      expect(isInviteLink(uri, linkHost: host), isFalse, reason: link);
      expect(inviteFromLink(uri, linkHost: host), isNull, reason: link);
      expect(extractInvite(link, linkHost: host), isNull, reason: link);
    }
  });

  test('without a link host, https links are never invites', () {
    expect(
      inviteFromLink(Uri.parse('https://zafe.example/invite#$invite')),
      isNull,
    );
    expect(extractInvite('https://zafe.example/invite#$invite'), isNull);
  });
}
