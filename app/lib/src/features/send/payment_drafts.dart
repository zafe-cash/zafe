import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/formatting/payee_key.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/vault_ops.dart' as rust;

class PaymentDraft {
  const PaymentDraft({
    this.others = const [],
    this.address = '',
    this.amount = '',
    this.memo = '',
    this.at,
    this.isFolded = false,
  });

  final List<rust.PaymentInput> others;
  final String address;
  final String amount;
  final String memo;
  final int? at;
  final bool isFolded;

  bool get isTyped =>
      [address, amount, memo].any((text) => text.trim().isNotEmpty);

  bool get isEmpty => others.isEmpty && !isTyped;

  int get recipients => others.length + (isTyped ? 1 : 0);

  @override
  bool operator ==(Object other) =>
      other is PaymentDraft &&
      listEquals(other.others, others) &&
      other.address == address &&
      other.amount == amount &&
      other.memo == memo &&
      other.at == at &&
      other.isFolded == isFolded;

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(others), address, amount, memo, at, isFolded);
}

String recipientsText(int count) =>
    count == 1 ? '1 recipient' : '$count recipients';

List<String> _paid(Iterable<(String, BigInt)> payments) => [
  for (final (address, amount) in payments) '${PayeeKey.of(address)} $amount',
]..sort();

class SentToPhone {
  SentToPhone({
    required this.owner,
    required Iterable<rust.ProposalInfo> before,
    required List<rust.PaymentInput> payments,
  }) : _before = {for (final p in before) p.id},
       _payments = _paid([for (final p in payments) (p.address, p.amountZat)]);

  final String? owner;
  final Set<String> _before;
  final List<String> _payments;

  bool isProposedIn(Iterable<rust.ProposalInfo> items) => items.any(
    (p) =>
        !_before.contains(p.id) &&
        p.author == owner &&
        listEquals(
          _paid([for (final x in p.payments) (x.address, x.amountZat)]),
          _payments,
        ),
  );
}

class PaymentDrafts extends Notifier<Map<String, PaymentDraft>> {
  final _held = <String, PaymentDraft>{};
  final _sent = <String, SentToPhone>{};
  final _proposed = <String, PaymentDraft>{};

  @override
  Map<String, PaymentDraft> build() {
    ref.listen(
      vaultProvider.select((v) => [for (final x in v.vaults) x.id].join(',')),
      (_, ids) {
        final known = {...ids.split(',')};
        for (final id in [..._held.keys]) {
          if (!known.contains(id)) drop(id);
        }
      },
    );
    ref.listen(proposalsProvider.select((p) => p.items), (_, items) {
      final id = ref.read(vaultProvider).activeId;
      if (_sent[id]?.isProposedIn(items) ?? false) {
        _proposed[id!] = _held[id]!;
        drop(id);
      }
    });
    return {..._held};
  }

  PaymentDraft? held(String? vaultId) => _held[vaultId];

  void keep(String vaultId, PaymentDraft draft) {
    if (_held[vaultId] == draft || _proposed[vaultId] == draft) return;
    _proposed.remove(vaultId);
    if (draft.isEmpty) return drop(vaultId);
    _held[vaultId] = draft;
    _sent.remove(vaultId);
    _tell();
  }

  void noteSentToPhone(String vaultId, SentToPhone sent) {
    if (_held.containsKey(vaultId)) _sent[vaultId] = sent;
  }

  void drop(String? vaultId) {
    _sent.remove(vaultId);
    if (_held.remove(vaultId) != null) _tell();
  }

  void _tell() => scheduleMicrotask(() {
    if (ref.mounted) state = {..._held};
  });
}

final paymentDraftsProvider =
    NotifierProvider<PaymentDrafts, Map<String, PaymentDraft>>(
      PaymentDrafts.new,
    );
