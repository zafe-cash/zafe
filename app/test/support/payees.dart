import 'dart:math' as math;

import 'package:zafe/src/rust/api/payees.dart' as rust;

import 'payments.dart';

const poisoned =
    'u1l8xun4qpz07rw3m9g6tkd2hsaf8yv5jc3xne7lw0uqr9h4gt2md6zsk8pfv7ay3c5jx0nel9wru4qg6h2tmdz7s8kfpv3y5acj9xl0nwe6rqu4h8g2tdm7zskf5pvy3caj0xl9new6u4rq8hg2mtd7zksf5v3prhukz2';

final paidOn = DateTime(2026, 12, 18, 11);

rust.BookedPayee booked(
  String address, {
  rust.PayeeStanding standing = rust.PayeeStanding.paid,
  int times = 1,
  DateTime? at,
  String? payment,
}) => rust.BookedPayee(
  address: address,
  standing: standing,
  times: standing == rust.PayeeStanding.paid ? times : 0,
  lastPaidSecs: standing == rust.PayeeStanding.paid ? secs(at ?? paidOn) : null,
  payment: payment,
);

List<rust.AddressPiece> _pieces(String here, String there) {
  final pieces = <rust.AddressPiece>[];
  for (var i = 0; i < math.min(here.length, there.length); i++) {
    final same = here[i] == there[i];
    if (pieces.isNotEmpty && pieces.last.isSame == same) {
      final last = pieces.removeLast();
      pieces.add(
        rust.AddressPiece(
          here: last.here + here[i],
          there: last.there + there[i],
          isSame: same,
        ),
      );
    } else {
      pieces.add(
        rust.AddressPiece(here: here[i], there: there[i], isSame: same),
      );
    }
  }
  return pieces;
}

rust.PayeeCheck looksLike(
  String here,
  String there, {
  rust.BookedPayee? known,
  int? recipient,
}) => rust.PayeeCheck(
  lookalike: rust.LookalikeInfo(
    known: known,
    recipient: recipient,
    beginningHere: 'u1',
    beginningThere: 'u1',
    start: _pieces(here.substring(2, 12), there.substring(2, 12)),
    end: _pieces(
      here.substring(here.length - 10),
      there.substring(there.length - 10),
    ),
  ),
);

const nothing = rust.PayeeCheck();

rust.PayeeCheck isKnown(rust.BookedPayee known) =>
    rust.PayeeCheck(known: known);
