import '../core/storage/zafe_paths.dart';
import '../rust/api/vault.dart' as rust;

String expiryDaysKey(String vaultId) => 'zafe_vault_${vaultId}_expiryDays';

Future<rust.SetupProgress> stepSetup({
  required String vaultId,
  required List<int> seeds,
  required String invite,
}) async => rust.setupStep(
  seeds: seeds,
  invite: invite,
  stateDir: await (await ZafePaths.get()).stateDir(vaultId),
);

String pushRoomsKey(String vaultId) => 'zafe_vault_${vaultId}_pushRooms';

String seenCancelsKey(String vaultId) => 'zafe_vault_${vaultId}_seenCancels';

String quietSilenceKey(String vaultId) => 'zafe_vault_${vaultId}_quietSilence';

String quietChangesKey(String vaultId) => 'zafe_vault_${vaultId}_quietChanges';

String lastLookKey(String vaultId) => 'zafe_vault_${vaultId}_lastLook';

String wordsDifferKey(String vaultId) => 'zafe_vault_${vaultId}_wordsDiffer';
