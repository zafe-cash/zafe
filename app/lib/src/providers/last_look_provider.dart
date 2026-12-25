import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chain_clock_provider.dart';
import 'setup_step.dart';
import 'vault_provider.dart';

final lastLookProvider = FutureProvider.autoDispose<DateTime?>((ref) async {
  final id = ref.watch(vaultProvider.select((v) => v.activeId));
  if (id == null) return null;
  final now = ref.read(nowProvider)();
  final prefs = await SharedPreferences.getInstance();
  final last = DateTime.tryParse(prefs.getString(lastLookKey(id)) ?? '');
  await prefs.setString(lastLookKey(id), now.toIso8601String());
  if (last == null || !last.isBefore(DateTime(now.year, now.month, now.day))) {
    return null;
  }
  return last;
});
