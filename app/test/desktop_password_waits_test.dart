import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/security/desktop_secrets.dart';

void main() {
  test('five wrong passwords are free, then the wait doubles from 5 s', () {
    var now = DateTime(2026, 12, 6, 12);
    final waits = PasswordWaits(now: () => now);
    for (var i = 0; i < PasswordWaits.freeTries - 1; i++) {
      waits.failed();
      expect(waits.remaining(), Duration.zero);
    }
    waits.failed();
    expect(waits.remaining(), const Duration(seconds: 5));
    now = now.add(const Duration(seconds: 5));
    expect(waits.remaining(), Duration.zero);
    waits.failed();
    expect(waits.remaining(), const Duration(seconds: 10));
    waits.failed();
    expect(waits.remaining(), const Duration(seconds: 20));
  });
}
