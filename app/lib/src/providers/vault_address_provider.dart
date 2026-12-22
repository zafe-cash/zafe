import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api/vault_ops.dart' as rust;
import 'vault_provider.dart';

final vaultAddressProvider = FutureProvider<String?>((ref) async {
  ref.watch(vaultProvider.select((v) => (v.activeId, v.hasVault)));
  final source = ref.read(vaultProvider).source;
  return source == null ? null : rust.vaultAddress(source: source);
}, retry: (_, _) => null);
