import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'setup_step.dart';
import 'vault_provider.dart';

typedef WordsWith = (String room, String member);

const kJoinRoom = 'join';

class WordsDiffer extends Notifier<Set<WordsWith>> {
  @override
  Set<WordsWith> build() {
    final id = ref.watch(vaultProvider.select((v) => v.activeId));
    if (id != null) _load(id);
    return const {};
  }

  Future<void> _load(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getStringList(wordsDifferKey(id)) ?? const [];
    if (ref.read(vaultProvider).activeId != id) return;
    state = {
      ...state,
      for (final line in stored)
        if (line.split(' ') case [final room, final member]) (room, member),
    };
  }

  Future<void> differ(String room, String member) =>
      _keep({...state, (room, member)});

  Future<void> again(String room, String member) => _keep({
    for (final pair in state)
      if (pair != (room, member)) pair,
  });

  Future<void> _keep(Set<WordsWith> pairs) async {
    final id = ref.read(vaultProvider).activeId;
    if (id == null) return;
    state = pairs;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(wordsDifferKey(id), [
      for (final (room, member) in pairs) '$room $member',
    ]);
  }
}

final wordsDifferProvider = NotifierProvider<WordsDiffer, Set<WordsWith>>(
  WordsDiffer.new,
);
