import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api/vault.dart' as rust;
import 'vault_provider.dart';

final activeVaultRelayProvider = Provider<rust.VaultRelaySettings?>((ref) {
  final material = ref.watch(vaultProvider.select((v) => v.material));
  if (material == null) return null;
  try {
    return rust.vaultRelaySettings(material: material);
  } catch (_) {
    return null;
  }
});
