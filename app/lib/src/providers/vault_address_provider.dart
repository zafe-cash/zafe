import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api/vault_ops.dart' as rust;
import 'proposals_provider.dart';
import 'vault_provider.dart';

final vaultAddressProvider = FutureProvider<String?>((ref) async {
  ref.watch(vaultProvider.select((v) => (v.activeId, v.hasVault)));
  final me = ref.watch(vaultProvider.select((v) => v.myKeyHex));
  ref.watch(proposalsProvider.select((p) => p.backedUp.contains(me)));
  final source = ref.read(vaultProvider).source;
  return source == null ? null : rust.vaultAddress(source: source);
}, retry: (_, _) => null);
