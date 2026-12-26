import 'package:flutter/foundation.dart';

import '../core/config/lightwalletd_presets.dart';
import '../core/errors/zafe_error_copy.dart';
import '../rust/api/vault_ops.dart' as rust;

Future<bool> askASecondServer(
  rust.VaultSource source, {
  required String lightwalletdUrl,
}) async {
  final second = secondServerFor(lightwalletdUrl);
  if (second == null) return false;
  try {
    return await rust.askSecondServer(
      source: source,
      lightwalletdUrl: lightwalletdUrl,
      secondUrl: second,
    );
  } catch (e) {
    debugPrint('second Zcash server not asked: ${describeError(e)}');
    return false;
  }
}
