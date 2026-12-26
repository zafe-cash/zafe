import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/features/send/send_screen.dart';

import '../../test/support/desk_states.dart';
import '../../test/support/fakes.dart';
import '../../test/support/payments.dart';
import 'desk_kit.dart';
import 'desk_pay_test.dart' show paying, quoted;
import 'phone_kit.dart';

final _twin = pay(
  'twin',
  author: me,
  approvals: [me],
  amount: 12.5,
  asked: now.subtract(const Duration(hours: 5)),
);

void main() {
  testWidgets('phone: the same payment again', (tester) async {
    await shootPhone(tester, 'twin-phone', {
      'review': (
        () => vaultOverrides(items: [_twin], calls: [], quote: quoted()),
        SendScreen(prefill: paying(12.5, to: payee)),
        null,
      ),
      'opened': (
        () => vaultOverrides(items: [_twin], calls: []),
        const ProposalScreen(id: 'twin', wasProposedBefore: true),
        null,
      ),
    });
  });

  testWidgets('computer: the same payment again', (tester) async {
    await shootDesk(tester, 'twin', [
      DeskShot(
        'review',
        path: '/send',
        extra: paying(12.5, to: payee),
        () => deskWith(items: [_twin], quote: quoted()),
      ),
      DeskShot(
        'opened',
        path: '/proposal/twin?again=1',
        () => deskWith(items: [_twin]),
      ),
    ]);
  });
}
