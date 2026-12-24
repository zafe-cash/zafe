import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api/vault_ops.dart' as rust;

typedef LastSeenVault = ({String vaultId, rust.LastSeen seen});

class LastSeenNotifier extends Notifier<LastSeenVault?> {
  @override
  LastSeenVault? build() => null;

  void show(String vaultId, rust.LastSeen seen) =>
      state = (vaultId: vaultId, seen: seen);

  void forget(String vaultId) {
    if (state?.vaultId == vaultId) state = null;
  }
}

final lastSeenProvider = NotifierProvider<LastSeenNotifier, LastSeenVault?>(
  LastSeenNotifier.new,
);
