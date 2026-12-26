import 'package:flutter/foundation.dart';

import '../errors/zafe_error_copy.dart';
import 'vault_summaries.dart';
import 'zafe_secure_store.dart';

abstract final class NextBackup {
  static String _key(String changeId) => 'zafe_change_${changeId}_backup';

  static Future<void> markSaved(String changeId) =>
      ZafeSecureStore.instance.writeNote(_key(changeId), '1');

  static Future<bool> isSaved(String vaultId, String changeId) async =>
      (await VaultSummaries.read(vaultId)).backedUp &&
      await ZafeSecureStore.instance.readNote(_key(changeId)) != null;

  static Future<Set<String>> savedAmong(
    String vaultId,
    Iterable<String> changeIds,
  ) async {
    try {
      return {
        for (final id in changeIds)
          if (await isSaved(vaultId, id)) id,
      };
    } catch (e) {
      debugPrint('saved backups not read: ${describeError(e)}');
      return const {};
    }
  }
}
