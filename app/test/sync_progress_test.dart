import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/providers/sync_progress_provider.dart';

void main() {
  test('the label shows whole percents and never 100', () {
    expect(syncingLabel(firstSync: false), 'Syncing...');
    expect(syncingLabel(firstSync: true), 'First sync...');
    expect(syncingLabel(firstSync: true, progress: 0), '0% Syncing...');
    expect(syncingLabel(firstSync: false, progress: 0.427), '42% Syncing...');
    expect(syncingLabel(firstSync: false, progress: 1), '99% Syncing...');
  });
}
