import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'setup_step.dart';
import 'vault_provider.dart';

class QuietChanges extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    final id = ref.watch(vaultProvider.select((v) => v.activeId));
    if (id != null) _load(id);
    return const {};
  }

  Future<void> _load(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getStringList(quietChangesKey(id)) ?? const [];
    if (ref.read(vaultProvider).activeId == id) {
      state = {...state, ...stored};
    }
  }

  Future<void> notNow(String changeId, String moment) async {
    final id = ref.read(vaultProvider).activeId;
    if (id == null) return;
    state = {
      for (final m in state)
        if (!m.startsWith('$changeId:')) m,
      moment,
    };
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(quietChangesKey(id), state.toList());
  }
}

final quietChangesProvider = NotifierProvider<QuietChanges, Set<String>>(
  QuietChanges.new,
);
