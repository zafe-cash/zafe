import '../core/config/endpoints.dart';
import '../core/storage/zafe_paths.dart';
import '../rust/api/vault.dart' as rust;

String expiryDaysKey(String vaultId) => 'zafe_vault_${vaultId}_expiryDays';

Future<rust.SetupProgress> stepSetup({
  required ZafeEndpoints endpoints,
  required String vaultId,
  required List<int> seeds,
  required String invite,
}) async => rust.setupStep(
  relayUrl: endpoints.relayUrl,
  seeds: seeds,
  invite: invite,
  stateDir: await (await ZafePaths.get()).stateDir(vaultId),
);
