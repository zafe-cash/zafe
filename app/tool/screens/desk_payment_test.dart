import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import '../../test/support/desk_states.dart';
import '../../test/support/fakes.dart';
import '../../test/support/payments.dart';
import 'desk_kit.dart';

DeskShot page(
  String name,
  rust.ProposalInfo p, {
  List<rust.ProposalInfo> more = const [],
  rust.ReviewInfo? review,
  rust.PolicyInfo? policy,
  Map<String, SendState> sends = const {},
  Future<void> Function(WidgetTester tester)? act,
}) => DeskShot(
  name,
  path: '/proposal/${p.id}',
  act: act,
  () => deskWith(
    items: [p, ...more],
    review: review,
    policy: policy ?? policyNow(),
    sends: sends,
  ),
);

Future<void> click(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).last);
  await settleShot(tester);
}

Future<void> settleShot(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('computer payment', (tester) async {
    final small = pay(
      'small',
      amount: 38.25,
      memo: 'Travel',
      steps: [bothApproved.first],
    );
    final now = pay(
      'now',
      amount: 4.25,
      memo: 'Hosting',
      waits: false,
      steps: [bothApproved.first],
    );
    await shootDesk(tester, 'payment', [
      page('00-request', askedInFull, more: sentTwo),
      page('01-request-now', now),
      page('02-paid-before', asked, more: paidPayee),
      page('03-counted', small, policy: policyNow(counted: 41)),
      page(
        '05-refused',
        askedInFull,
        more: sentTwo,
        review: reviewRefused(rust.RefusalReason.dontApprove),
      ),
      page(
        '06-over',
        asked,
        review: reviewRefused(
          rust.RefusalReason.over,
          detail: rust.RefusalDetail.overTheLimit,
        ),
      ),
      page(
        '07-cant-check',
        asked,
        review: reviewRefused(
          rust.RefusalReason.cantJudge,
          detail: rust.RefusalDetail.clock,
        ),
      ),
      page(
        '07b-same-payee',
        now,
        review: reviewRefused(
          rust.RefusalReason.over,
          detail: rust.RefusalDetail.maySendTwice,
          rival: 'gone',
        ),
      ),
      page(
        '07c-proposed-again',
        pay(
          'now',
          amount: 4.25,
          memo: 'Hosting',
          author: me,
          approvals: [me],
          waits: false,
          again: const rust.ProposedAgainInfo(
            id: 'n',
            author: ravi,
            iApproved: false,
          ),
        ),
      ),
      page('08-long', longAsk, more: sentTwo),
      page('09-many', manyAsk, more: sentTwo),
      page(
        '10-only-one',
        pay(
          'a',
          amount: 12.5,
          competesWith: ['w'],
          steps: [bothApproved.first],
        ),
        more: [waiting],
      ),
      page('11-collecting', collecting, more: sentTwo),
      page('12-declined-by-me', declinedByMe),
      page('13-waiting', waitingInFull),
      page(
        '14-cancel-dialog',
        waitingInFull,
        act: (t) => click(t, 'Cancel for everyone'),
      ),
      page('15-cancelling', cancelling),
      page('16-cancelled', cancelled),
      page('17-ready', ready),
      page('18-sending', ready, sends: const {'r': SendState()}),
      page(
        '19-send-failed',
        ready,
        sends: const {
          'r': SendState(
            error:
                'Can\'t reach the Zcash server. Check your connection and try again.',
          ),
        },
      ),
      page('20-sent', sentTwo.first),
      page('21-expired', expired),
      DeskShot(
        '21b-cant-tell',
        path: '/proposal/u',
        () => deskWith(
          items: [cantTell],
          serverClock: readUntil(3543000, 3543405),
        ),
      ),
      page('22-declined', declinedByAll),
      page('23-not-approved', notApproved),
      page('24-lost', lost, more: [sentTwo.first]),
      page('25-left', leftWithout),
      page('26-nobody-asked', nobodyAsked),
      page('27-old-address', atOld(waiting)),
      DeskShot('28-missing', path: '/proposal/gone', () => deskWith()),
      DeskShot(
        '29-before-change',
        path: '/proposal/${sentBeforeTheChange.payments[1].proposal.id}',
        () => deskWith(before: sentBeforeTheChange),
      ),
      DeskShot(
        '30-linked',
        path: '/proposal/w',
        () => linkedHome(items: [waiting]),
      ),
      DeskShot(
        '30b-linked-again',
        path: '/proposal/a',
        () => linkedHome(
          items: [
            pay(
              'a',
              waits: false,
              again: const rust.ProposedAgainInfo(
                id: 'n',
                author: ravi,
                iApproved: false,
              ),
            ),
          ],
        ),
      ),
      DeskShot('31-big', path: '/proposal/big', () => bigHome()),
      DeskShot('32-five-of-nine', path: '/proposal/n2', () => nineHome()),
      DeskShot(
        '33-password',
        path: '/proposal/a',
        act: (t) => pressSeen(t, 'Approve'),
        () => deskWith(items: [askedInFull], asksPassword: true),
      ),
    ]);
  });
}
