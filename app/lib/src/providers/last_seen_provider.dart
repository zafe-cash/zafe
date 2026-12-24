import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api/vault_ops.dart' as rust;

typedef LastSeenVault = ({String vaultKey, rust.LastSeen seen});

class LastSeenNotifier extends Notifier<LastSeenVault?> {
  @override
  LastSeenVault? build() => null;

  void show(String vaultKey, rust.LastSeen seen) =>
      state = (vaultKey: vaultKey, seen: seen);

  void forget(String vaultId) {
    if (state?.vaultKey.split('/').first == vaultId) state = null;
  }
}

final lastSeenProvider = NotifierProvider<LastSeenNotifier, LastSeenVault?>(
  LastSeenNotifier.new,
);
