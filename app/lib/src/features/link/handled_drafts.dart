import 'package:shared_preferences/shared_preferences.dart';

import '../../rust/api/link.dart' show LinkDraft;

String handledDraftsKey(String vaultId) => 'zafe_handled_drafts_$vaultId';

extension HandledDraftKey on LinkDraft {
  String get _handledKey => '$expiresAt:$cursor';
}

abstract final class HandledDrafts {
  static Future<void> add(
    String vaultId, {
    required BigInt cursor,
    required DateTime expiresAt,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final all = {
      for (final key in _read(prefs, vaultId))
        if (_expiry(key) > now) key,
      '${expiresAt.millisecondsSinceEpoch ~/ 1000}:$cursor',
    };
    await prefs.setStringList(handledDraftsKey(vaultId), [...all]);
  }

  static Future<({List<LinkDraft> open, List<LinkDraft> handled})> split(
    String vaultId,
    List<LinkDraft> drafts,
  ) async {
    final known = _read(await SharedPreferences.getInstance(), vaultId);
    return (
      open: [
        for (final d in drafts)
          if (!known.contains(d._handledKey)) d,
      ],
      handled: [
        for (final d in drafts)
          if (known.contains(d._handledKey)) d,
      ],
    );
  }

  static Set<String> _read(SharedPreferences prefs, String vaultId) => {
    ...?prefs.getStringList(handledDraftsKey(vaultId)),
  };

  static int _expiry(String key) => int.tryParse(key.split(':').first) ?? 0;
}
