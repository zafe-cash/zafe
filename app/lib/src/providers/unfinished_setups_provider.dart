import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'vault_provider.dart';

const _lookEvery = Duration(minutes: 1);

final unfinishedSetupsProvider = Provider<void>((ref) {
  void look() => unawaited(ref.read(vaultProvider.notifier).lookForFinished());
  Future.microtask(look);
  final timer = Timer.periodic(_lookEvery, (_) => look());
  final listener = AppLifecycleListener(onResume: look);
  ref.onDispose(() {
    timer.cancel();
    listener.dispose();
  });
});
