import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/storage/vault_summaries.dart';

const kLockHintLabel = 'Lock screen says when something needs you';
const kLockHintKey = 'zafe_lock_hint';

Future<bool> lockHintIsOn() async =>
    (await SharedPreferences.getInstance()).getBool(kLockHintKey) ?? true;

Future<bool> shouldHintOnLock() async =>
    await lockHintIsOn() && await VaultSummaries.anyWaitingHere();

class LockHintNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() => lockHintIsOn();

  Future<void> set(bool on) async {
    state = AsyncData(on);
    await (await SharedPreferences.getInstance()).setBool(kLockHintKey, on);
  }
}

final lockHintProvider = AsyncNotifierProvider<LockHintNotifier, bool>(
  LockHintNotifier.new,
);
