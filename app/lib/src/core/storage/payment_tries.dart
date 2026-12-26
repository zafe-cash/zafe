import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../errors/zafe_error_copy.dart' show describeError;
import '../formatting/payee_key.dart';
import 'zafe_secure_store.dart';

typedef PaidTo = (String address, BigInt amountZat, String memo);

class PaymentTry {
  const PaymentTry({required this.since, required this.payments});

  final int since;
  final List<PaidTo> payments;

  bool pays(List<PaidTo> others) {
    if (others.length != payments.length) return false;
    final left = [for (final other in others) _keyed(other)];
    return payments.every((one) => left.remove(_keyed(one)));
  }

  static (PayeeKey, BigInt, String) _keyed(PaidTo to) =>
      (PayeeKey.of(to.$1), to.$2, to.$3);

  Map<String, Object> _toJson() => {
    'since': since,
    'payments': [
      for (final (address, amount, memo) in payments)
        [address, '$amount', memo],
    ],
  };

  static PaymentTry? _fromJson(Object? raw) => switch (raw) {
    {'since': final int since, 'payments': final List<Object?> payments} =>
      PaymentTry(
        since: since,
        payments: [
          for (final to in payments)
            if (to case [
              final String address,
              final String amount,
              final String memo,
            ])
              (address, BigInt.parse(amount), memo),
        ],
      ),
    _ => null,
  };
}

abstract final class PaymentTries {
  static const _most = 20;

  static final _known = <String, List<PaymentTry>>{};

  @visibleForTesting
  static void forgetWhatIsInMemory() => _known.clear();

  static Future<List<PaymentTry>> _read(String vaultId) async {
    if (_known[vaultId] case final known?) return known;
    final raw = await ZafeSecureStore.instance.readTries(vaultId);
    if (raw == null) return const [];
    try {
      return [
        for (final one in jsonDecode(raw) as List) ?PaymentTry._fromJson(one),
      ];
    } catch (e) {
      debugPrint('payment tries unreadable: ${describeError(e)}');
      return const [];
    }
  }

  static Future<PaymentTry?> unsettled(
    String vaultId,
    List<PaidTo> payments,
  ) async {
    for (final one in await _read(vaultId)) {
      if (one.pays(payments)) return one;
    }
    return null;
  }

  static Future<void> _write(String vaultId, List<PaymentTry> tries) async {
    _known[vaultId] = tries;
    await ZafeSecureStore.instance.writeTries(
      vaultId,
      tries.isEmpty
          ? null
          : jsonEncode([for (final one in tries) one._toJson()]),
    );
  }

  static Future<void> keep(String vaultId, PaymentTry started) async {
    final all = [...await _read(vaultId), started];
    await _write(
      vaultId,
      all.length > _most ? all.sublist(all.length - _most) : all,
    );
  }

  static Future<void> settle(String vaultId, List<PaidTo> payments) async {
    final all = await _read(vaultId);
    final left = [
      for (final one in all)
        if (!one.pays(payments)) one,
    ];
    if (left.length != all.length) await _write(vaultId, left);
  }

  static void forget(String vaultId) => _known.remove(vaultId);
}
