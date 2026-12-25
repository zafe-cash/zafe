import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'setup_step.dart';
import 'vault_provider.dart';

class QuietSilence extends Notifier<int?> {
  @override
  int? build() {
    ref.watch(vaultProvider.select((v) => v.vaultKey));
    final id = ref.read(vaultProvider).activeId;
    if (id != null) _load(id);
    return null;
  }

  Future<void> _load(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getInt(quietSilenceKey(id));
    if (stored != null && ref.read(vaultProvider).activeId == id) {
      state ??= stored;
    }
  }

  Future<void> putAway(DateTime since) async {
    final id = ref.read(vaultProvider).activeId;
    if (id == null) return;
    final spell = since.millisecondsSinceEpoch;
    state = spell;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(quietSilenceKey(id), spell);
  }
}

final quietSilenceProvider = NotifierProvider<QuietSilence, int?>(
  QuietSilence.new,
);
