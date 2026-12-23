import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'vault_provider.dart';

String _key(String vaultId) => 'zafe_vault_${vaultId}_seenCancels';

class SeenCancels extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    final id = ref.watch(vaultProvider.select((v) => v.activeId));
    if (id != null) _load(id);
    return const {};
  }

  Future<void> _load(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getStringList(_key(id)) ?? const [];
    if (ref.read(vaultProvider).activeId == id) {
      state = {...state, ...stored};
    }
  }

  Future<void> markSeen(String proposalId) async {
    if (state.contains(proposalId)) return;
    state = {...state, proposalId};
    final id = ref.read(vaultProvider).activeId;
    if (id == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key(id), state.toList());
  }
}

final seenCancelsProvider = NotifierProvider<SeenCancels, Set<String>>(
  SeenCancels.new,
);
