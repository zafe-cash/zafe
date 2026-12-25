import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/notifications/vault_watch.dart';
import 'package:zafe/src/rust/api/error.dart';

import 'support/old_phone.dart';
import 'support/payments.dart' show spent;

const _fork = ZafeError(
  kind: ZafeErrorKind.relayForked,
  message: 'another history',
  endpoint: ZafeEndpoint.relay,
);

void main() {
  late OldPhone phone;

  setUpAll(() async => phone = await OldPhone.start());
  tearDownAll(() => phone.dispose());

  Future<void> check({List<String> spends = const [], Object? logError}) async {
    phone.api
      ..unapproved = [for (final txid in spends) spent(txid)]
      ..logError = logError;
    phone.notified.clear();
    await checkVaultAndNotify();
  }

  test('money leaving unapproved is told when the history fails', () async {
    await phone.updatedFrom0131(vaults: [], active: 'new', alsoNew: true);
    await check();
    expect(phone.notified, isEmpty);
    await check(spends: ['ab'], logError: _fork);
    expect(phone.notified, hasLength(1));
    await check(spends: ['ab'], logError: _fork);
    expect(phone.notified, isEmpty);
  });

  test('the system log never names a vault', () async {
    final said = <String>[];
    final before = debugPrint;
    debugPrint = (message, {wrapWidth}) => said.add('$message');
    try {
      await phone.updatedFrom0131(vaults: [], active: 'new', alsoNew: true);
      await check();
      await check(logError: _fork);
    } finally {
      debugPrint = before;
    }
    expect(said, isNotEmpty);
    for (final line in said) {
      expect(line, isNot(contains('New fund')));
      expect(line, isNot(contains(newVaultId)));
    }
  });
}
