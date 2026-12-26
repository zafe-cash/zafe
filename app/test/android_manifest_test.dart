import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a link another app opens lands in the one open Zafe', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final activities = RegExp(
      r'<activity\s[^>]*>',
    ).allMatches(manifest).map((m) => m.group(0)!).toList();
    expect(activities, hasLength(1));
    expect(activities.single, contains('android:launchMode="singleTask"'));
    expect(activities.single, contains('android:taskAffinity=""'));
  });
}
