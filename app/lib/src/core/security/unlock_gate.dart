import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/device_lock_provider.dart';
import '../../providers/vault_provider.dart';
import 'desktop_secrets.dart' show PasswordAuthenticator, isDesktopPlatform;
import 'unlock_act.dart';

Future<bool> confirmUnlock(
  BuildContext context,
  WidgetRef ref, {
  required String reason,
  String action = 'Confirm',
  UnlockAct? act,
}) async {
  PasswordAuthenticator.nextAction = action;
  PasswordAuthenticator.nextAct = act;
  final app = ProviderScope.containerOf(context, listen: false);
  final openVault = app.read(vaultProvider).activeId;
  final outcome = await ref
      .read(deviceAuthProvider)
      .unlock(
        required: true,
        reason: act == null || !isDesktopPlatform ? reason : act.spoken,
      );
  return outcome.allowed && app.read(vaultProvider).activeId == openVault;
}
