import 'zafe_secure_store.dart';

const kJoinInvitePrefix = 'zafe-join-v';

bool isJoinInvite(String? invite) =>
    invite != null && invite.trim().startsWith(kJoinInvitePrefix);

class SeatInEffect {
  static String _key(String vaultId) => 'zafe_join_${vaultId}_in_effect';

  static Future<bool> read(String vaultId) async =>
      await ZafeSecureStore.instance.readNote(_key(vaultId)) != null;

  static Future<void> write(String vaultId) =>
      ZafeSecureStore.instance.writeNote(_key(vaultId), '1');
}

class JoinWords {
  static String _key(String vaultId) => 'zafe_join_${vaultId}_words';

  static Future<String> read(String vaultId) async =>
      await ZafeSecureStore.instance.readNote(_key(vaultId)) ?? '';

  static Future<void> write(String vaultId, String? words) =>
      ZafeSecureStore.instance.writeNote(_key(vaultId), words);
}

String joinPendingKey(String vaultId) => 'zafe_join_${vaultId}_pending';
