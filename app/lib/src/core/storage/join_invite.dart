import 'zafe_secure_store.dart';

const kJoinInvitePrefix = 'zafe-join-v';

bool isJoinInvite(String? invite) =>
    invite != null && invite.trim().startsWith(kJoinInvitePrefix);

class JoinWords {
  static String _key(String vaultId) => 'zafe_join_${vaultId}_words';

  static Future<String> read(String vaultId) async =>
      await ZafeSecureStore.instance.readNote(_key(vaultId)) ?? '';

  static Future<void> write(String vaultId, String? words) =>
      ZafeSecureStore.instance.writeNote(_key(vaultId), words);
}
