import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors/sync_failure.dart' show fromUnixSeconds;
import '../../core/errors/zafe_error_copy.dart';
import '../../core/security/desktop_secrets.dart'
    show isDesktopPlatform, thisDevice, thisDeviceTitle;
import '../../core/security/unlock_gate.dart';
import '../../providers/seat_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/seat.dart' as seat_api;
import '../signers/keep_seat.dart' show dayOf;
import '../vaults/vault_actions.dart' show confirmRemoveVault;

class SeatCopy {
  const SeatCopy({
    required this.who,
    required this.memo,
    required this.meta,
    required this.short,
  });

  final String who;
  final String memo;
  final String meta;
  final String short;
}

String? seatNoticed(BigInt at, {DateTime? now}) {
  if (at == BigInt.zero) return null;
  final t = fromUnixSeconds(at)!;
  final today = now ?? DateTime.now();
  final hh = t.hour.toString().padLeft(2, '0');
  final mm = t.minute.toString().padLeft(2, '0');
  final sameDay =
      t.year == today.year && t.month == today.month && t.day == today.day;
  return sameDay ? 'at $hh:$mm' : 'on ${dayOf(at)} at $hh:$mm';
}

SeatCopy seatCopy(seat_api.SeatInfo info, String vaultName, {DateTime? now}) {
  final vault = vaultName.isEmpty ? 'this vault' : vaultName;
  if (info.state == seat_api.SeatState.unchecked) {
    return SeatCopy(
      who: '$thisDeviceTitle can\'t check your seat',
      memo:
          'Its record of what it signed in $vault can\'t be read, so signing is paused here.',
      meta:
          'If your seat may be on another device, call your co-signers first.',
      short: 'Its signing record can\'t be read · signing is paused',
    );
  }
  final when = seatNoticed(info.at, now: now);
  return SeatCopy(
    who: 'Your seat is in use on another device',
    memo: when == null
        ? 'Another device signed for you in $vault. Signing is paused here so the two don\'t get in each other\'s way.'
        : 'Another device signed for you in $vault, noticed $when. Signing is paused here so the two don\'t get in each other\'s way.',
    meta: 'If that wasn\'t you, call your co-signers.',
    short: when == null
        ? 'Another device signed for you · signing is paused'
        : 'Another device signed for you, noticed $when · signing is paused',
  );
}

String get useThisDeviceLabel =>
    isDesktopPlatform ? 'Use this computer' : 'Use this phone';

String get removeFromThisDeviceLabel =>
    isDesktopPlatform ? 'Remove from this computer' : 'Remove from this phone';

Future<String?> useThisDeviceTapped(BuildContext context, WidgetRef ref) async {
  if (!await confirmUnlock(
    context,
    ref,
    reason: 'Use $thisDevice for your seat',
    action: 'Use',
    checkSeat: false,
  )) {
    return null;
  }
  try {
    await useThisDeviceForSeat(ref);
    return null;
  } catch (e) {
    return zafeErrorMessage(
      e,
      fallback: 'Couldn\'t switch your seat to $thisDevice. Try again.',
    );
  }
}

Future<void> removeSeatHere(BuildContext context, WidgetRef ref) {
  final vault = ref.read(vaultProvider);
  return confirmRemoveVault(
    context,
    ref,
    vaultId: vault.activeId!,
    name: vault.summary?.name ?? 'this vault',
    threshold: vault.summary?.threshold,
  );
}
