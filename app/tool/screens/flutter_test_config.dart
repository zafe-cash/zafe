import 'dart:async';

import 'package:zafe/src/core/formatting/payee_key.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  PayeeKey.reader = (_) => null;
  await testMain();
}
