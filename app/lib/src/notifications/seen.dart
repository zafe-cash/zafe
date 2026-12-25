import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/device_lock_provider.dart';
import 'notices.dart';
import 'vault_watch.dart' show recordSeen;

bool appInView(Ref ref) =>
    WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
    !ref.read(appLockedProvider);

final isLookingProvider = Provider<bool Function()>(
  (ref) =>
      () => appInView(ref),
);

void markSeen(Ref ref, String vaultId, VaultFacts facts) {
  if (appInView(ref)) unawaited(recordSeen(vaultId, facts));
}
