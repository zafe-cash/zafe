import '../core/storage/join_invite.dart';
import '../core/storage/zafe_paths.dart';
import '../core/storage/zafe_secure_store.dart';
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

Future<rust.KeysProgress?> stepKeys(StoredVault v) async {
  final seeds = v.identity, invite = v.invite;
  if (seeds == null || invite == null || v.usable || isJoinInvite(invite)) {
    return null;
  }
  final words = await JoinWords.read(v.id);
  if (words.isEmpty) return null;
  return rust.makeKeysStep(
    seeds: seeds,
    invite: invite,
    stateDir: await (await ZafePaths.get()).stateDir(v.id),
    confirmedWords: words,
    createToken: await ZafeSecureStore.instance.setupCreateToken(v.id),
  );
}

Future<bool> vaultMayExist(String id) async =>
    rust.vaultMayExist(stateDir: await (await ZafePaths.get()).stateDir(id));

String pushRoomsKey(String vaultId) => 'zafe_vault_${vaultId}_pushRooms';

String seenCancelsKey(String vaultId) => 'zafe_vault_${vaultId}_seenCancels';

String quietSilenceKey(String vaultId) => 'zafe_vault_${vaultId}_quietSilence';

String lastLookKey(String vaultId) => 'zafe_vault_${vaultId}_lastLook';

String haveVaultKey(String vaultId) => 'zafe_vault_${vaultId}_haveVault';

String wordsDifferKey(String vaultId) => 'zafe_vault_${vaultId}_wordsDiffer';
