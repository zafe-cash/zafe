import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/storage/zafe_paths.dart';
import '../notifications/vault_watch.dart' show reregisterPush;
import '../rust/api/seat.dart' as seat_api;
import 'endpoints_provider.dart';
import 'proposals_provider.dart';
import 'vault_provider.dart';

final seatProvider = FutureProvider<seat_api.SeatInfo?>((ref) async {
  final id = ref.watch(
    vaultProvider.select((v) => v.hasVault ? v.activeId : null),
  );
  ref.watch(proposalsProvider.select((p) => p.refreshedAt));
  if (id == null) return null;
  final info = await seat_api.seatStatus(vaultId: id);
  return info.state == seat_api.SeatState.here ? null : info;
});

Future<void> useThisDeviceForSeat(WidgetRef ref) async {
  final vault = ref.read(vaultProvider);
  final paths = await ZafePaths.get();
  await seat_api.useThisDevice(
    relayUrl: ref.read(endpointsProvider).relayUrl,
    stateDir: await paths.stateDir(vault.activeId!),
    seeds: vault.identity!,
    material: vault.material!,
  );
  ref.invalidate(seatProvider);
  await ref.read(proposalsProvider.notifier).refreshFresh();
  unawaited(reregisterPush());
}
