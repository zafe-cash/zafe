import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/errors/zafe_error_copy.dart';
import 'package:zafe/src/providers/proposals_provider.dart' show SendState;
import 'package:zafe/src/rust/api/error.dart';

void main() {
  test(
    'relay trust errors have their own copy, none says to switch relays',
    () {
      for (final kind in [
        ZafeErrorKind.relayRolledBack,
        ZafeErrorKind.relayLostVault,
        ZafeErrorKind.relayForked,
        ZafeErrorKind.relayMembership,
        ZafeErrorKind.relayOtherAddress,
      ]) {
        final text = zafeErrorMessage(
          ZafeError(kind: kind, message: 'x', endpoint: ZafeEndpoint.relay),
          fallback: 'FALLBACK',
        );
        expect(text, isNot('FALLBACK'), reason: '$kind');
        expect(text.toLowerCase(), isNot(contains('another relay')));
      }
    },
  );

  test('a send that fails says why and never that nothing was sent', () {
    ZafeError at(ZafeErrorKind kind) => ZafeError(
      kind: kind,
      message: 'x',
      endpoint: ZafeEndpoint.lightwalletd,
    );
    final dropped = SendState.failed(at(ZafeErrorKind.network));
    expect(dropped.problem, 'The payment hasn\'t gone through');
    expect(
      dropped.error,
      'Can\'t reach the Zcash server. Check your connection and try again.',
    );
    final refused = SendState.failed(at(ZafeErrorKind.sendRefused));
    expect(refused.error, contains('The Zcash server refused it.'));
    final spent = SendState.failed(at(ZafeErrorKind.coinsMayBeSpent));
    expect(spent.problem, 'Checking whether it already went out');
    for (final state in [dropped, refused, spent]) {
      expect(state.running, isFalse);
      expect(state.error, isNot(contains('othing was sent')));
    }
  });
}
