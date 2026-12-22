import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/device_lock_provider.dart';
import 'desktop_secrets.dart' show PasswordAuthenticator;

Future<bool> confirmUnlock(
  BuildContext context,
  WidgetRef ref, {
  required String reason,
  String action = 'Confirm',
}) async {
  PasswordAuthenticator.nextAction = action;
  final outcome = await ref
      .read(deviceAuthProvider)
      .unlock(required: true, reason: reason);
  return outcome.allowed;
}
