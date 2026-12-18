import 'package:flutter_riverpod/flutter_riverpod.dart';

class SyncProgressNotifier extends Notifier<double?> {
  @override
  double? build() => null;

  void show(double? fraction) {
    if (fraction != state) state = fraction;
  }
}

final syncProgressProvider = NotifierProvider<SyncProgressNotifier, double?>(
  SyncProgressNotifier.new,
);

String syncingLabel({required bool firstSync, double? progress}) {
  if (progress == null) return firstSync ? 'First sync...' : 'Syncing...';
  final percent = (progress.clamp(0.0, 0.99) * 100).floor();
  return '$percent% Syncing...';
}
