import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/platform/desktop_window.dart' show kKeepRunningKey;

class KeepRunningNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async =>
      (await SharedPreferences.getInstance()).getBool(kKeepRunningKey) ?? false;

  Future<void> set(bool keep) async {
    state = AsyncData(keep);
    await (await SharedPreferences.getInstance()).setBool(
      kKeepRunningKey,
      keep,
    );
  }
}

final keepRunningProvider = AsyncNotifierProvider<KeepRunningNotifier, bool>(
  KeepRunningNotifier.new,
);
