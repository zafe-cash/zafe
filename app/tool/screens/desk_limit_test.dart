import 'package:flutter/widgets.dart' show EditableText;
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/rust/api/vault.dart' show SpendingPolicy;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import '../../test/support/desk_states.dart';
import '../../test/support/desktop.dart';
import '../../test/support/fakes.dart';
import '../../test/support/payments.dart';
import 'desk_kit.dart';

DeskShot limit(
  String name,
  rust.PolicyInfo policy, {
  String path = '/spending-policy',
  bool password = false,
  Future<void> Function(WidgetTester tester)? act,
}) => DeskShot(
  name,
  path: path,
  act: act,
  () => deskWith(policy: policy, asksPassword: password),
);

DeskShot changing(
  String name,
  rust.PolicyChangeInfo change, {
  bool set = false,
}) => limit(
  name,
  policyNow(changes: [change], scheduled: set),
  path: '/spending-policy/change/${change.id}',
);

Future<void> type(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(EditableText).first, text);
  await tester.pump(const Duration(milliseconds: 400));
  await settleDesk(tester);
}

Future<void> press(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label).last);
  await settleDesk(tester);
  await tester.tap(find.text(label).last);
  await settleDesk(tester);
}

void main() {
  testWidgets('computer spending limit', (tester) async {
    final raise = limitChange('p1', policy: policyOf(200));
    final setIt = limitChange(
      'p2',
      policy: policyOf(200),
      accepted: true,
      mine: true,
    );
    const edit = '/spending-policy/edit';
    await shootDesk(tester, 'limit', [
      limit('00-off', policyNow(off: true)),
      limit('01-on', policyNow()),
      limit('02-waiting-for-others', policyNow(changes: [raise])),
      limit('03-scheduled', policyNow(changes: [setIt], scheduled: true)),
      limit(
        '04-cancelling-change',
        policyNow(
          changes: [
            setIt,
            limitChange('p3', policy: policy50, waits: false, mine: true),
          ],
          scheduled: true,
        ),
      ),
      limit(
        '05-enforced',
        policyNow(),
        act: (t) => press(t, 'How it\'s enforced'),
      ),
      limit(
        '05b-enforced-end',
        policyNow(),
        act: (t) async {
          await press(t, 'How it\'s enforced');
          await t.ensureVisible(find.text('Open Signers'));
        },
      ),
      limit('06-first-empty', policyNow(off: true), path: edit),
      limit(
        '07-first-typed',
        policyNow(off: true),
        path: edit,
        act: (t) => type(t, '50'),
      ),
      limit('08-raise', policyNow(), path: edit, act: (t) => type(t, '200')),
      limit('09-lower', policyNow(), path: edit, act: (t) => type(t, '20')),
      limit('10-turn-off', policyNow(), path: '$edit?off=1'),
      changing('11-asked-raise', raise),
      changing(
        '11b-declined',
        limitChange('p9', policy: policyOf(200), declined: [ravi]),
      ),
      changing(
        '11c-you-declined',
        limitChange('p10', policy: policyOf(200), declined: [me]),
      ),
      changing(
        '12-asked-lower',
        limitChange('p4', policy: policyOf(20), waits: false),
      ),
      changing('13-asked-off', limitChange('p5')),
      changing(
        '14-asked-three-parts',
        limitChange('p6', policy: policyOf(200, period: 1, delay: 3)),
      ),
      changing(
        '15-asked-keep',
        limitChange('p7', policy: policy50, waits: false),
        set: true,
      ),
      changing('16-approved', setIt, set: true),
      changing(
        '17-lapsed',
        limitChange('p8', policy: policyOf(200), lapsed: true),
      ),
      limit('18-over', policyNow(), path: '/spending-policy/change/none'),
      limit(
        '19-password',
        policyNow(changes: [raise]),
        path: '/spending-policy/change/p1',
        password: true,
        act: (t) => pressSeen(t, 'Approve raising the limit'),
      ),
      limit(
        '20-big',
        rust.PolicyInfo(
          height: tipHeight,
          now: SpendingPolicy(
            limitZat: zat(bigAmount),
            periodDays: 30,
            delayDays: 7,
          ),
          countedZat: zat(234567.12345678),
          changes: const [],
        ),
      ),
      DeskShot('21-linked', path: '/spending-policy', () => linkedHome()),
    ]);
  });
}
