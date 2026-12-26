import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/formatting/payee_key.dart';
import 'package:zafe/src/core/storage/payment_tries.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/features/home/home_model.dart';
import 'package:zafe/src/features/payments/payment_page_model.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/features/send/payment_drafts.dart';
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/fakes.dart';
import 'support/fonts.dart';
import 'support/payments.dart';

const _unified = 'uone';
const _shorter = 'utwo';

rust.ProposedAgainInfo _again({String author = ravi, bool approved = false}) =>
    rust.ProposedAgainInfo(id: 'new', author: author, iApproved: approved);

final _refused = reviewRefused(
  rust.RefusalReason.over,
  detail: rust.RefusalDetail.maySendTwice,
  rival: 'gone',
);

void main() {
  setUpAll(() async {
    mockBridge();
    await loadAppFonts();
  });

  group('a request that would pay the same address twice', () {
    test('says why and offers to propose it again', () {
      final model = requestModel(inputOf(pay('a')), review: _refused);
      expect(model.kind, RequestKind.over);
      expect(model.asksToApprove, isFalse);
      expect(model.pill, 'Can\'t be approved as it is');
      expect(
        model.line,
        'An earlier payment to this address may still go out. '
        'Propose this one again, so only one of them can.',
      );
      expect(model.again?.act, PageAct.proposeAgain);
    });

    test('names the earlier payment when this device lists it', () {
      final gone = pay(
        'gone',
        amount: 3,
        author: ravi,
        stage: rust.ProposalStage.cancelled,
      );
      final model = requestModel(
        inputOf(pay('a'), all: [gone]),
        review: _refused,
      );
      expect(
        model.line!.replaceAll('\u00a0', ' '),
        startsWith('Ravi\'s 3 TAZ pays the same address and may still go out.'),
      );
    });

    test('with no free coin gives the day, and no button', () {
      final model = requestModel(
        inputOf(pay('a'), maySendTwiceUntil: tipHeight + 1152),
        review: _refused,
      );
      expect(model.again, isNull);
      expect(model.pill, 'Can\'t be approved yet');
      expect(model.line, contains('This one can be approved after '));
      expect(model.line, isNot(contains('propose')));
    });

    test('points at the new one once somebody proposed it again', () {
      final model = requestModel(
        inputOf(pay('a', again: _again())),
        review: _refused,
      );
      expect(model.pill, 'Ravi proposed it again');
      expect(model.line, 'Approve that one. $kOnlyOneGoesOut');
      expect((model.opens, model.again), ('new', null));
      final mine = requestModel(
        inputOf(pay('a', again: _again(author: me, approved: true))),
        review: _refused,
      );
      expect(mine.pill, 'You proposed it again');
      expect(mine.line, kOnlyOneGoesOut);
    });
  });

  group('the page of whoever proposed the first one', () {
    rust.ProposalInfo hers({
      rust.ProposalStage stage = rust.ProposalStage.open,
      List<String> rejections = const [],
      bool waits = false,
      rust.ProposedAgainInfo? again,
    }) => pay(
      'a',
      author: me,
      approvals: [me],
      rejections: rejections,
      waits: waits,
      stage: stage,
      again: again,
    );

    test('opens the new one and offers nothing that competes with it', () {
      for (final stage in [
        rust.ProposalStage.open,
        rust.ProposalStage.rejected,
        rust.ProposalStage.notApproved,
      ]) {
        final model = paymentPage(inputOf(hers(stage: stage, again: _again())));
        expect(model.alert!.title, 'Ravi proposed it again');
        expect(model.alert!.body, 'Approve that one. $kOnlyOneGoesOut');
        expect((model.alert!.opens, model.alert!.isFirst), ('new', true));
        expect((model.nextBody, model.note), (null, null));
        expect(
          model.buttons.map((b) => b.act),
          isNot(
            anyOf(contains(PageAct.proposeAgain), contains(PageAct.tellThem)),
          ),
        );
      }
    });

    test('after some hours without an answer says to ask', () {
      for (final waits in [true, false]) {
        final p = hers(waits: waits);
        PaymentPageModel after(Duration time) =>
            paymentPage(inputOf(p, clock: clockAt(proposedAt.add(time))));
        expect(after(const Duration(hours: 3)).note, isNull);
        expect(
          after(const Duration(hours: 5)).note,
          'Nobody else has approved it yet. Ask Maya or Ravi what Zafe shows them.',
        );
      }
    });

    test('once its time is over says to ask before proposing again', () {
      final model = paymentPage(
        inputOf(hers(stage: rust.ProposalStage.notApproved)),
      );
      expect(
        model.note,
        startsWith(
          'Nobody else approved it. Ask Maya or Ravi why before '
          'you propose it again.',
        ),
      );
      final short = pay(
        'a',
        author: me,
        approvals: [me, ravi],
        threshold: 3,
        stage: rust.ProposalStage.notApproved,
      );
      expect(
        paymentPage(inputOf(short)).note ?? '',
        isNot(contains('Nobody else')),
      );
    });

    test('after a decline says to ask why first', () {
      final model = paymentPage(
        inputOf(hers(stage: rust.ProposalStage.rejected, rejections: [ravi])),
      );
      expect(
        model.note,
        startsWith('Ask Ravi why before you propose it again.'),
      );
    });
  });

  test(
    'the old one leaves Needs you once this device approved the new one',
    () {
      expect(needsMe(pay('a'), clockAt()), isTrue);
      expect(needsMe(pay('a', again: _again()), clockAt()), isTrue);
      expect(
        needsMe(pay('a', again: _again(author: me, approved: true)), clockAt()),
        isFalse,
      );
    },
  );

  group('one payee written in two ways', () {
    setUp(() {
      PayeeKey.forget();
      PayeeKey.reader = (address) =>
          address == _unified || address == _shorter ? 'same' : null;
    });
    tearDown(() {
      PayeeKey.forget();
      PayeeKey.reader = (_) => null;
    });

    test('is the same payment for a retry', () {
      final first = PaymentTry(since: 0, payments: [(_unified, zat(1), '')]);
      expect(first.pays([(_shorter, zat(1), '')]), isTrue);
      expect(first.pays([(_shorter, zat(2), '')]), isFalse);
      expect(first.pays([('other', zat(1), '')]), isFalse);
    });

    test('is no first payment and is listed once', () {
      rust.ProposalInfo sent(String id, String address) => pay(
        id,
        stage: rust.ProposalStage.sent,
        settled: proposedAt,
        payments: [
          rust.PaymentInfo(address: address, amountZat: zat(1), memo: ''),
        ],
      );
      final all = [sent('x', _unified), sent('y', _shorter)];
      expect(firstPaymentTo(_shorter, [all.first]), isFalse);
      expect(firstPaymentTo('other', all), isTrue);
      expect(paidBefore(all).single.times, 2);
    });

    test('is found when a phone proposes what a computer sent', () {
      final sent = SentToPhone(
        owner: maya,
        before: const [],
        payments: [
          rust.PaymentInput(address: _unified, amountZat: zat(1), memo: ''),
        ],
      );
      final p = pay(
        'a',
        payments: [
          rust.PaymentInfo(address: _shorter, amountZat: zat(1), memo: ''),
        ],
      );
      expect(sent.isProposedIn([p]), isTrue);
    });
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.linux]) {
    for (final scale in [1.0, if (platform == TargetPlatform.android) 2.0]) {
      testWidgets('proposing again opens the review with the same payment, '
          '$platform text $scale', (tester) async {
        Object? opened;
        await pumpRoute(
          tester,
          location: '/proposal/a',
          routes: {
            '/proposal/:id': (s) => ProposalScreen(id: s.pathParameters['id']!),
            '/send': (s) {
              opened = s.extra;
              return const SizedBox();
            },
          },
          size: platform == TargetPlatform.android
              ? const Size(360, 640)
              : const Size(1280, 800),
          textScale: scale,
          overrides: vaultOverrides(
            items: [pay('a')],
            calls: [],
            review: _refused,
          ),
        );
        expect(find.textContaining('may still go out.'), findsOneWidget);
        expect(find.widgetWithText(AppButton, 'Approve'), findsNothing);
        await tester.tap(find.text('Propose again').hitTestable());
        await tester.pumpAndSettle();
        final to = (opened! as SendPrefill).payments.single;
        expect(
          (to.address, to.amountZat, to.memo),
          (payee, zat(80), 'Q1 grants'),
        );
      }, variant: TargetPlatformVariant.only(platform));
    }
  }
}
