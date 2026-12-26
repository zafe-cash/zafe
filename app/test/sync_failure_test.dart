import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/errors/sync_failure.dart';
import 'package:zafe/src/rust/api/error.dart';

ZafeError err(
  ZafeErrorKind kind, [
  ZafeEndpoint endpoint = ZafeEndpoint.none,
]) => ZafeError(kind: kind, message: 'detail', endpoint: endpoint);

void main() {
  group('classifySyncFailure', () {
    test('unreachable servers are told apart by endpoint', () {
      expect(
        classifySyncFailure(
          err(ZafeErrorKind.network, ZafeEndpoint.lightwalletd),
        ).kind,
        SyncFailureKind.lightwalletdUnreachable,
      );
      expect(
        classifySyncFailure(
          err(ZafeErrorKind.network, ZafeEndpoint.relay),
        ).kind,
        SyncFailureKind.relayUnreachable,
      );
      expect(
        classifySyncFailure(
          err(ZafeErrorKind.network),
          fallback: SyncEndpoint.relay,
        ).kind,
        SyncFailureKind.relayUnreachable,
      );
      expect(
        classifySyncFailure(err(ZafeErrorKind.network)).kind,
        SyncFailureKind.offline,
      );
    });

    test('typed kinds map one to one and keep the endpoint', () {
      final cases = {
        ZafeErrorKind.tls: SyncFailureKind.tls,
        ZafeErrorKind.networkTimeout: SyncFailureKind.timeout,
        ZafeErrorKind.serverBehind: SyncFailureKind.serverBehind,
        ZafeErrorKind.stillReading: SyncFailureKind.stillReading,
        ZafeErrorKind.wrongNetwork: SyncFailureKind.wrongNetwork,
        ZafeErrorKind.relayOutdated: SyncFailureKind.relayOutdated,
        ZafeErrorKind.relayRolledBack: SyncFailureKind.relayRolledBack,
        ZafeErrorKind.relayLostVault: SyncFailureKind.relayLostVault,
        ZafeErrorKind.relayForked: SyncFailureKind.relayForked,
        ZafeErrorKind.logCopyInvalid: SyncFailureKind.logCopyInvalid,
        ZafeErrorKind.relayMembership: SyncFailureKind.relayMembership,
        ZafeErrorKind.relayOtherAddress: SyncFailureKind.relayOtherAddress,
      };
      cases.forEach((kind, expected) {
        final f = classifySyncFailure(err(kind, ZafeEndpoint.lightwalletd));
        expect(f.kind, expected, reason: '$kind');
        expect(f.endpoint, SyncEndpoint.lightwalletd, reason: '$kind');
        expect(f.detail, 'detail');
      });
    });

    test('an unavailable balance never hides a server problem', () {
      final both = homeSyncFailure(
        syncError: err(ZafeErrorKind.notAvailableYet),
        relayError: err(ZafeErrorKind.network, ZafeEndpoint.relay),
      );
      expect(both!.kind, SyncFailureKind.relayUnreachable);
      final alone = homeSyncFailure(
        syncError: err(ZafeErrorKind.notAvailableYet),
      );
      expect(alone!.statusLabel, 'Not available yet');
    });

    test('device and app problems name no server', () {
      final db = classifySyncFailure(
        err(ZafeErrorKind.notAvailableYet),
        fallback: SyncEndpoint.lightwalletd,
      );
      expect(db.kind, SyncFailureKind.notAvailableYet);
      expect(db.endpoint, isNull);
      final update = classifySyncFailure(
        err(ZafeErrorKind.updateRequired, ZafeEndpoint.relay),
      );
      expect(update.kind, SyncFailureKind.updateRequired);
      expect(update.endpoint, isNull);
    });

    test('anything else is "other", including non-Zafe errors', () {
      expect(
        classifySyncFailure(err(ZafeErrorKind.verification)).kind,
        SyncFailureKind.other,
      );
      final f = classifySyncFailure(
        StateError('boom'),
        fallback: SyncEndpoint.lightwalletd,
      );
      expect(f.kind, SyncFailureKind.other);
      expect(f.endpoint, SyncEndpoint.lightwalletd);
    });

    test('every kind has short status copy', () {
      for (final kind in SyncFailureKind.values) {
        final f = SyncFailure(kind: kind);
        expect(f.statusLabel.length, lessThanOrEqualTo(24), reason: '$kind');
        expect(f.title, isNotEmpty);
        expect(f.explanation, isNotEmpty);
      }
    });
  });

  test('a server whose history doesn\'t add up leads to another one', () {
    final failure = classifySyncFailure(
      const ZafeError(
        kind: ZafeErrorKind.badChainData,
        message: 'hidden coin',
        endpoint: ZafeEndpoint.lightwalletd,
      ),
    );
    expect(failure.kind, SyncFailureKind.badChainData);
    expect(failure.needsAnotherZcashServer, isTrue);
    expect(failure.explanation, contains('Pick another Zcash server'));
  });

  test(
    'a vault server that hangs or can\'t be verified is away, not yet dead',
    () {
      for (final kind in [
        ZafeErrorKind.network,
        ZafeErrorKind.networkTimeout,
        ZafeErrorKind.tls,
      ]) {
        final relay = classifySyncFailure(err(kind, ZafeEndpoint.relay));
        expect(relay.isVaultServerAway, isTrue, reason: '$kind');
        expect(relay.canMoveRelay, isFalse, reason: '$kind');
        expect(relay.explanation, contains('Check your connection'));
        final zcash = classifySyncFailure(err(kind, ZafeEndpoint.lightwalletd));
        expect(zcash.isVaultServerAway, isFalse, reason: '$kind');
        expect(zcash.canMoveRelay, isFalse, reason: '$kind');
      }
    },
  );

  test('a busy server is said as such, never as a failure', () {
    final f = classifySyncFailure(
      err(ZafeErrorKind.serverBusy, ZafeEndpoint.relay),
    );
    expect(f.kind, SyncFailureKind.serverBusy);
    expect(f.statusLabel, 'Server busy');
    expect(f.isTransient, isTrue);
    expect(f.canMoveRelay, isFalse);
    expect(f.suggestsSettings, isFalse);
  });

  group('homeSyncFailure', () {
    test('nothing failed', () {
      expect(homeSyncFailure(), isNull);
    });

    test('both servers unreachable reads as offline', () {
      final f = homeSyncFailure(
        syncError: err(ZafeErrorKind.network, ZafeEndpoint.lightwalletd),
        relayError: err(ZafeErrorKind.network, ZafeEndpoint.relay),
      );
      expect(f!.kind, SyncFailureKind.offline);
      expect(f.endpoint, isNull);
    });

    test('a Wi-Fi sign-in page in front of both reads as offline', () {
      for (final (zcash, vault) in [
        (ZafeErrorKind.tls, ZafeErrorKind.tls),
        (ZafeErrorKind.networkTimeout, ZafeErrorKind.networkTimeout),
        (ZafeErrorKind.tls, ZafeErrorKind.network),
      ]) {
        final f = homeSyncFailure(
          syncError: err(zcash, ZafeEndpoint.lightwalletd),
          relayError: err(vault, ZafeEndpoint.relay),
        )!;
        expect(f.kind, SyncFailureKind.offline);
        expect(f.canMoveRelay, isFalse);
      }
    });

    test('the wallet sync failure comes first, then the relay', () {
      expect(
        homeSyncFailure(
          syncError: err(ZafeErrorKind.wrongNetwork, ZafeEndpoint.lightwalletd),
          relayError: err(ZafeErrorKind.network, ZafeEndpoint.relay),
        )!.kind,
        SyncFailureKind.wrongNetwork,
      );
      final relayOnly = homeSyncFailure(
        relayError: err(ZafeErrorKind.networkTimeout),
      )!;
      expect(relayOnly.kind, SyncFailureKind.timeout);
      expect(relayOnly.endpoint, SyncEndpoint.relay);
    });
  });

  test('formatLastSuccess', () {
    final now = DateTime(2026, 9, 30, 14, 0);
    expect(formatLastSuccess(null, now: now), 'Not yet');
    expect(formatLastSuccess(now, now: now), 'Just now');
    expect(
      formatLastSuccess(now.subtract(const Duration(minutes: 5)), now: now),
      '5 min ago',
    );
    expect(
      formatLastSuccess(now.subtract(const Duration(hours: 3)), now: now),
      '3 h ago',
    );
    expect(
      formatLastSuccess(DateTime(2026, 9, 28, 9, 5), now: now),
      'Sep 28, 09:05',
    );
  });

  test(
    'only a rolled back or lost relay can be restored, on the same relay',
    () {
      for (final k in SyncFailureKind.values) {
        final f = SyncFailure(kind: k);
        final restorable =
            k == SyncFailureKind.relayRolledBack ||
            k == SyncFailureKind.relayLostVault;
        expect(f.canRestoreRelay, restorable, reason: '$k');
        expect(f.explanation.toLowerCase(), isNot(contains('another relay')));
      }
    },
  );

  test('a server that goes by another address leads to the server screen', () {
    const failure = SyncFailure(kind: SyncFailureKind.relayOtherAddress);
    expect(failure.canMoveRelay, isTrue);
    expect(failure.explanation, contains('server address'));
    expect(failure.explanation, isNot(contains('ZAFE_')));
  });

  test('only a fork offers to follow the server, a damaged copy a new one', () {
    for (final k in SyncFailureKind.values) {
      expect(
        SyncFailure(kind: k).canFollowRelay,
        k == SyncFailureKind.relayForked,
        reason: '$k',
      );
      expect(
        SyncFailure(kind: k).canReloadHistory,
        k == SyncFailureKind.logCopyInvalid,
        reason: '$k',
      );
    }
    expect(followRelayWarning, contains('lost'));
    expect(followRelayWarning, contains('other signers'));
    expect(followRelayWarning.toLowerCase(), contains('funds are not touched'));
    expect(followRelayDone(0), isNot(contains('dropped')));
    expect(followRelayDone(3), contains('3 entries'));
  });

  test('a relay with other members is not trusted and points to Settings', () {
    const f = SyncFailure(kind: SyncFailureKind.relayMembership);
    expect(f.explanation, contains('funds are safe'));
    expect(f.suggestsSettings, isTrue);
    expect(f.canRestoreRelay, isFalse);
    final c = classifySyncFailure(
      ZafeError(
        kind: ZafeErrorKind.relayMembership,
        message: 'x',
        endpoint: ZafeEndpoint.relay,
      ),
    );
    expect(c.kind, SyncFailureKind.relayMembership);
  });
}
