import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'ui3_kit.dart';
import 'ui3_payments.dart';
import 'ui3_policy.dart';
import 'ui3_signers.dart';

void main() {
  testWidgets('ui3 screens', (tester) async {
    final problems = <String>[
      ...await renderShots(tester, homeShots(), folder: '1-home'),
      ...await renderShots(tester, paymentShots(), folder: '2-payment'),
      ...await renderShots(tester, policyShots(), folder: '3-policy'),
      ...await renderShots(tester, setupShots(), folder: '4-setup'),
      ...await renderShots(tester, signerShots(), folder: '5-signers'),
    ];
    stdout.writeln(problems.join('\n'));
    expect(problems, isEmpty);
  });
}
