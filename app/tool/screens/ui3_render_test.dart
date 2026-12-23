import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'ui3_kit.dart';
import 'ui3_payments.dart';
import 'ui3_policy.dart';
import 'ui3_signers.dart';

void main() {
  testWidgets('ui3 screens', timeout: const Timeout(Duration(minutes: 45)), (
    tester,
  ) async {
    final folder = Platform.environment['UI3_FOLDER'];
    final problems = <String>[];
    for (final (name, shots) in [
      ('1-home', homeShots()),
      ('2-payment', paymentShots()),
      ('3-policy', policyShots()),
      ('4-setup', setupShots()),
      ('5-signers', signerShots()),
    ]) {
      if (folder != null && folder != name) continue;
      problems.addAll(await renderShots(tester, shots, folder: name));
    }
    stdout.writeln(problems.join('\n'));
    expect(problems, isEmpty);
  });
}
