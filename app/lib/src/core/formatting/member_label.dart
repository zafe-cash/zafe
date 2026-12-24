import 'dart:math' as math;

import '../storage/member_names.dart';

String memberLabel(String keyHex, {String? me, SignerNames? names}) {
  if (keyHex == me) return 'You';
  final n = names ?? SignerNames.none;
  final name = n.nameOf(keyHex);
  if (name == null) return shortKey(keyHex);
  return n.isClaim(keyHex) ? '$name (${shortKey(keyHex)})' : name;
}

String shortKey(String keyHex) {
  if (keyHex.length < 14) return keyHex;
  return '${keyHex.substring(0, 6)}...${keyHex.substring(keyHex.length - 4)}';
}

String compactAddress(String address) {
  if (address.length <= 18) return address;
  return '${address.substring(0, 7)} .... ${address.substring(address.length - 7)}';
}

String rowAddress(String address) =>
    compactAddress(address).replaceAll(' .... ', '...');

String groupedAddress(String address) {
  final groups = [
    for (var i = 0; i < address.length; i += 8)
      address.substring(i, math.min(i + 8, address.length)),
  ];
  if (groups.length > 1 && groups.last.length < 4) {
    final tail = groups.removeLast();
    groups[groups.length - 1] += tail;
  }
  return groups.join(' ');
}
