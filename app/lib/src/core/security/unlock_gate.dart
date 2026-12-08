import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/signers/keep_seat.dart' show keepMySeat, timeLeft;
import '../../providers/device_lock_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/vault_provider.dart';
import '../widgets/app_confirm.dart';
import 'desktop_secrets.dart' show PasswordAuthenticator, yourDevice;

Future<bool> confirmUnlock(
  BuildContext context,
  WidgetRef ref, {
  required String reason,
  String action = 'Confirm',
  bool checkSeat = true,
}) async {
  final pending = checkSeat
      ? ref
            .read(proposalsProvider)
            .myPendingSeat(ref.read(vaultProvider).myKeyHex)
      : null;
  if (pending != null && context.mounted) {
    final left = timeLeft(pending.completesAt);
    final keep = await showAppConfirm(
      context,
      title: 'Your seat is moving to a new device',
      body:
          'Your co-signers approved moving it${left == null ? '' : '; it moves in $left'}. '
          'If this is $yourDevice, keep your seat and call them.',
      confirmLabel: 'Keep my seat',
      cancelLabel: 'Not now',
      destructive: false,
    );
    if (keep && context.mounted) await keepMySeat(context, ref);
    if (!context.mounted) return false;
  }
  PasswordAuthenticator.nextAction = action;
  final outcome = await ref
      .read(deviceAuthProvider)
      .unlock(required: true, reason: reason);
  return outcome.allowed;
}
