import '../../rust/api/payees.dart' as rust;
import '../config/network_config.dart';

extension type const PayeeKey._(String _key) {
  factory PayeeKey.of(String address) {
    final text = address.trim();
    if (_read[text] case final known?) return known;
    if (_read.length >= _most) _read.clear();
    return _read[text] = PayeeKey._(reader(text) ?? text);
  }

  static String? Function(String address) reader = readPayee;

  static void forget() => _read.clear();

  static String? readPayee(String address) =>
      rust.payeeKey(networkName: kZafeNetwork, address: address);

  static const _most = 500;
  static final _read = <String, PayeeKey>{};
}

bool isSamePayee(String one, String other) =>
    one == other || PayeeKey.of(one) == PayeeKey.of(other);
