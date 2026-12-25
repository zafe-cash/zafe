import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/features/signers/join_change_screen.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/vault_address_provider.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/fakes.dart';
import 'support/payments.dart';

void main() {
  setUpAll(() {
    mockBridge();
    emptyPreferences();
    FlutterSecureStorage.setMockInitialValues({});
  });

  tearDown(() {
    FakeApi.seat = null;
    FakeApi.quoteNow = null;
    FakeApi.proposed = 0;
  });

  Future<RecordingProposals> openReview(WidgetTester tester) async {
    await pumpRoute(
      tester,
      location: '/send',
      routes: {
        '/send': (_) => SendScreen(
          prefill: SendPrefill(
            payments: [
              rust.PaymentInput(address: payee, amountZat: zat(8), memo: ''),
            ],
          ),
        ),
      },
      size: const Size(600, 2400),
      overrides: [
        ...vaultOverrides(
          items: [
            atOld(
              pay(
                'old',
                approvals: [maya],
                stage: rust.ProposalStage.cancelling,
                cancelSigners: [maya],
              ),
            ),
          ],
          calls: [],
          quote: quoteOf(),
        ),
        vaultAddressProvider.overrideWithBuild(
          (_, _) => const AsyncData('t3own'),
        ),
      ],
    );
    await settleTaps(tester);
    return ProviderScope.containerOf(
          tester.element(find.byType(SendScreen)),
        ).read(proposalsProvider.notifier)
        as RecordingProposals;
  }

  testWidgets(
    'a cancel at the old address holds a payment only when core says so',
    (tester) async {
      final proposals = await openReview(tester);
      expect(shownText(tester), isNot(contains('Waiting for a cancel')));
      final shown = quoteOf(replaces: ['r1']);
      proposals.nextQuote = shown;
      await tester.tap(find.text('Propose and approve'));
      await settleTaps(tester);
      expect(proposals.calls, contains('propose 1'));
      expect(proposals.quoted, quoteOf());
    },
  );

  testWidgets('a payment that changed is shown again, and only then goes', (
    tester,
  ) async {
    final proposals = await openReview(tester);
    final now = quoteOf(fee: 20000, sendsAt: heightAt(goesOut));
    proposals
      ..nextQuote = now
      ..refusePropose = const ZafeError(
        kind: ZafeErrorKind.quoteChanged,
        message: 'quote changed',
        endpoint: ZafeEndpoint.none,
      );
    await tester.tap(find.text('Propose and approve'));
    await settleTaps(tester);
    final shown = shownText(tester);
    expect(shown, contains('This payment changed'));
    expect(shown, contains('is 0.0002 TAZ now, not 0.0001 TAZ.'));
    expect(shown, contains('It waits until'));
    expect(proposals.calls.where((c) => c == 'propose 1'), hasLength(1));
    proposals.refusePropose = null;
    await tester.tap(find.text('Propose and approve'));
    await settleTaps(tester);
    expect(proposals.quoted, now);
  });

  testWidgets('Home asks again by itself when the seat check failed', (
    tester,
  ) async {
    var asked = 0;
    FakeApi.seat = () async {
      asked++;
      if (asked == 1) throw offlineError;
      return true;
    };
    await pumpRoute(
      tester,
      location: '/home',
      routes: {'/home': (_) => const HomeScreen()},
      size: const Size(600, 2400),
      overrides: [
        ...vaultOverrides(
          items: const [],
          calls: [],
          vault: JoinedVaultState(total: 5),
        ),
        ...homeOverrides(),
        joinPendingProvider.overrideWith((ref) async => false),
      ],
    );
    await tester.pump();
    await tester.pump();
    expect(shownText(tester), contains(kSeatUnknown));
    expect(find.text('Receive'), findsNothing);
    await tester.pump(const Duration(seconds: 12));
    await settleTaps(tester);
    expect(asked, 2);
    expect(shownText(tester), isNot(contains(kSeatUnknown)));
    expect(find.text('Receive'), findsOneWidget);
  });

  testWidgets('Propose again comes on when the other cancel confirms', (
    tester,
  ) async {
    final mine = pay(
      'a',
      author: me,
      approvals: [me],
      waits: false,
      stage: rust.ProposalStage.stopped,
    );
    rust.ProposalInfo other(rust.ProposalStage stage) => pay(
      'b',
      author: ravi,
      approvals: [maya, me],
      stage: stage,
      cancelSigners: [me, maya],
    );
    await pumpRoute(
      tester,
      location: '/proposal/a',
      routes: {'/proposal/:id': (_) => const ProposalScreen(id: 'a')},
      size: const Size(600, 2400),
      overrides: vaultOverrides(
        items: [mine, other(rust.ProposalStage.cancelling)],
        calls: [],
        quote: quoteOf(cancelFirst: 'b'),
        realAgain: true,
      ),
    );
    await settleTaps(tester);
    AppButton button() =>
        tester.widget(find.widgetWithText(AppButton, 'Propose again'));
    expect(button().onPressed, isNull);
    expect(shownText(tester), contains('once that confirms'));
    final proposals =
        ProviderScope.containerOf(
              tester.element(find.byType(ProposalScreen)),
            ).read(proposalsProvider.notifier)
            as RecordingProposals;
    proposals
      ..nextQuote = quoteOf()
      ..show([mine, other(rust.ProposalStage.cancelled)]);
    await settleTaps(tester);
    expect(button().onPressed, isNotNull);
    expect(shownText(tester), isNot(contains('once that confirms')));
  });

  testWidgets('a refusal at the tap says what it waits for, not an error', (
    tester,
  ) async {
    final proposals = await openReview(tester);
    proposals
      ..nextQuote = quoteOf(cancelFirst: 'c1')
      ..refusePropose = const ZafeError(
        kind: ZafeErrorKind.paymentRefused,
        message: 'cancel first',
        endpoint: ZafeEndpoint.none,
        blockingPayment: 'c1',
      );
    await tester.tap(find.text('Propose and approve'));
    await settleTaps(tester);
    final shown = shownText(tester);
    expect(shown, contains('Waiting for a cancel to confirm'));
    expect(shown, isNot(contains('failed the check')));
  });
}
