import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:go_router/go_router.dart';
import 'package:zafe/src/desktop/desktop_kit.dart' show GroupedAddress;
import 'package:zafe/src/features/home/home_model.dart' show kReceiveFirst;
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/features/signers/safety_words.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/desk_change.dart';
import 'support/desk_states.dart';
import 'support/desktop.dart';
import 'support/fakes.dart';
import 'support/fonts.dart';
import 'support/payments.dart';
import 'support/setup.dart';

const _change = '/signers/change/c1';

void desk(String what, Future<void> Function(WidgetTester tester) body) =>
    testWidgets(what, (tester) async {
      onLinux();
      addTearDown(tester.view.reset);
      try {
        await body(tester);
      } finally {
        offLinux();
      }
    });

String _where(GoRouter router) => router.state.uri.toString();

void main() {
  setUpAll(() async {
    await loadAppFonts();
    mockBridge();
    emptyPreferences();
  });

  desk('money left without approval: Receive warns and leads to what to do', (
    tester,
  ) async {
    final router = await pumpDesk(
      tester,
      overrides: signersWith(left: [spent('x')]),
      path: '/receive',
    );
    expect(find.text('Don\'t receive here'), findsOneWidget);
    expect(find.byType(PrettyQrView), findsNothing);
    expect(find.textContaining('Copy'), findsNothing);
    expect(find.byType(GroupedAddress), findsNothing);
    await tester.tap(find.text('See what to do'));
    await settleDesk(tester);
    expect(_where(router), '/unapproved');
    expect(find.text('Call Maya and Ravi'), findsOneWidget);
  });

  desk('a lost or new device is planned as the same person\'s', (tester) async {
    final router = await pumpDesk(
      tester,
      overrides: signersWith(preview: previewWith(waitSecs: twoDays)),
      path: '/signers',
    );
    await tester.tap(find.text('Ravi'));
    await settleDesk(tester);
    await tester.tap(find.text('Lost or new device'));
    await settleDesk(tester);
    expect(_where(router), '/signers/change?leave=$ravi&join=1&phone=1');
    expect(find.text('New device for Ravi'), findsOneWidget);
    expect(find.text('Old device'), findsOneWidget);
  });

  desk('one card asks about the new device while words wait', (tester) async {
    await pumpDesk(
      tester,
      overrides: signersWith(changes: [changeWords]),
      path: _change,
    );
    expect(find.text('Is it a new device for Ravi?'), findsOneWidget);
    expect(find.textContaining('Someone joined'), findsNothing);
  });

  desk('what is left of the limit shows while composing', (tester) async {
    await pumpDesk(
      tester,
      path: '/send',
      extra: SendPrefill(
        payments: [
          rust.PaymentInput(address: payee, amountZat: zat(4.25), memo: ''),
        ],
      ),
      overrides: deskWith(policy: policyNow(counted: 18.5)),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await settleDesk(tester);
    expect(find.textContaining('31.5 TAZ left of the'), findsOneWidget);
  });

  desk('no amount and no Receive until the newcomer is a signer', (
    tester,
  ) async {
    for (final overrides in [
      newcomerHome(),
      newcomerHome(over: ['c1']),
      signersWith(vault: JoinedVaultState(total: 0), seatFails: true),
    ]) {
      await pumpDesk(tester, overrides: overrides);
      expect(find.text('Vault balance'), findsNothing);
      expect(find.text('Receive'), findsNothing);
      expect(find.text(kReceiveFirst), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  desk('someone who joined later is never asked for the first money', (
    tester,
  ) async {
    await pumpDesk(
      tester,
      overrides: signersWith(vault: JoinedVaultState(total: 0)),
    );
    expect(find.text('Receive'), findsOneWidget);
    expect(find.text(kReceiveFirst), findsNothing);
  });

  desk('setup shows every code it tells people to compare', (tester) async {
    await pumpDesk(
      tester,
      overrides: deskWith(
        vault: SetupState(
          setupProgress(
            members: members3,
            sealed: true,
            words: 'regular fancy about business',
          ),
        ),
      ),
      path: '/setup',
    );
    expect(find.textContaining(kWhoIsEachCode), findsOneWidget);
    for (final start in ['a3f09c', '5e17b2', 'c84d1e']) {
      expect(find.textContaining(start), findsOneWidget);
    }
  });

  desk('at twice the text size a safety word never breaks in two', (
    tester,
  ) async {
    const words = 'regular fancy about business';
    await pumpDesk(
      tester,
      overrides: deskWith(
        vault: SetupState(
          setupProgress(members: members3, sealed: true, words: words),
        ),
      ),
      path: '/setup',
      textScale: 2,
    );
    final heights = {
      for (final word in words.split(' '))
        word: tester.getSize(find.text(word)).height,
    };
    expect(heights.values.toSet(), hasLength(1), reason: '$heights');
  });
}
