import 'dart:async';

import 'package:file_picker/file_picker.dart' show FilePickerPlatform;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:zafe/src/desktop/desk_home.dart' show DeskHome;
import 'package:zafe/src/desktop/desktop_dialog.dart';
import 'package:zafe/src/desktop/desktop_kit.dart' show GroupedAddress;
import 'package:zafe/src/features/send/paid_before_list.dart' show kRestLocked;
import 'package:zafe/src/features/send/payment_drafts.dart';
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;
import 'package:zafe/src/services/relaunch_guard.dart';

import 'desk_pages_test.dart' show decisions, desk, press;
import 'support/csv.dart';
import 'support/desk_states.dart';
import 'support/desktop.dart';
import 'support/fakes.dart';
import 'support/payments.dart';

String invoiceTo(int n) => 'u1payee${'$n' * 40}';
String row(int n) => '${invoiceTo(n)},$n,Invoice $n';
final fourRows = [for (var n = 2; n <= 5; n++) row(n)];

Future<GoRouter> compose(
  WidgetTester tester, {
  List<String>? calls,
  bool isLinked = false,
  bool asksPassword = false,
  bool hideAmounts = false,
  SendPrefill? prefill,
}) => pumpDesk(
  tester,
  path: '/send',
  size: const Size(1280, 900),
  extra: prefill,
  overrides: isLinked
      ? linkedHome()
      : deskWith(
          calls: calls,
          asksPassword: asksPassword,
          hideAmounts: hideAmounts,
          policy: policyNow(counted: 18.5),
        ),
);

Finder hinted(String hint) => find.byWidgetPredicate(
  (w) => w is EditableText && w.controller.text.isEmpty,
  description: hint,
);

Future<void> type(WidgetTester tester, {String? to, String? amount}) async {
  if (to != null) await tester.enterText(find.byType(EditableText).first, to);
  await settleDesk(tester);
  if (amount != null) {
    await tester.enterText(find.byType(EditableText).at(1), amount);
  }
  await settleDesk(tester);
}

Future<void> tap(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label).last);
  await tester.pump();
  await tester.tap(find.text(label).last);
  await settleDesk(tester);
}

Future<void> proposeAll(WidgetTester tester) async {
  for (
    var i = 0;
    i < 20 && find.text('See the rest').evaluate().isNotEmpty;
    i++
  ) {
    await tap(tester, 'See the rest');
  }
  await tap(tester, 'Propose and approve');
}

void main() {
  desk('a file window that can\'t open says so', (tester) async {
    FilePickerPlatform.instance = NoPicker();
    await compose(tester);
    await tap(tester, 'Import CSV');
    expect(find.textContaining('Couldn\'t open the file'), findsOneWidget);
  });

  desk('amounts being paid show even while amounts are hidden', (tester) async {
    CsvPicker.offer('invoices.csv', fourRows);
    await compose(tester, hideAmounts: true);
    await tap(tester, 'Import CSV');
    for (final amount in ['2.00', '3.00', '4.00', '5.00']) {
      expect(find.textContaining(amount), findsWidgets, reason: amount);
    }
  });

  desk('an import keeps the payment being typed', (tester) async {
    final calls = <String>[];
    CsvPicker.offer('invoices.csv', fourRows);
    await compose(tester, calls: calls);
    await type(tester, to: invoiceTo(1), amount: '1');
    await tap(tester, 'Import CSV');
    expect(find.text('Added 4 from invoices.csv.'), findsOneWidget);
    expect(find.text('5 recipients · 15.00 TAZ'), findsOneWidget);
    await proposeAll(tester);
    expect(calls, containsAllInOrder(['unlock', 'propose 5']));
  });

  desk('after an import the keys still work', (tester) async {
    final calls = <String>[];
    CsvPicker.offer('invoices.csv', fourRows);
    await compose(tester, calls: calls);
    await tap(tester, 'Import CSV');
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.text('Propose and approve'), findsNothing);
    await press(
      tester,
      LogicalKeyboardKey.keyN,
      holding: LogicalKeyboardKey.controlLeft,
    );
    expect(find.text('4 recipients · 14.00 TAZ'), findsOneWidget);
    for (var i = 0; i < 8 && !calls.contains('propose 4'); i++) {
      await press(
        tester,
        LogicalKeyboardKey.enter,
        holding: LogicalKeyboardKey.controlLeft,
      );
    }
    expect(calls, contains('propose 4'));
  });

  desk('an unfinished payment is asked about, never dropped', (tester) async {
    CsvPicker.offer('invoices.csv', fourRows);
    await compose(tester);
    await type(tester, to: invoiceTo(1));
    await tap(tester, 'Import CSV');
    expect(find.text('Keep what you typed?'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.text('Added 4 from invoices.csv.'), findsOneWidget);
    expect(find.text('5 recipients · 14.00 TAZ'), findsOneWidget);
    expect(find.text('Recipient 1'), findsOneWidget);
    await tap(tester, 'Remove');
    expect(find.text('4 recipients · 14.00 TAZ'), findsOneWidget);
  });

  desk('the same file twice asks and can skip what is here', (tester) async {
    CsvPicker.offer('invoices.csv', fourRows);
    await compose(tester);
    await tap(tester, 'Import CSV');
    expect(find.text('4 recipients · 14.00 TAZ'), findsOneWidget);
    CsvPicker.offer('invoices.csv', [...fourRows, row(6)]);
    await tap(tester, 'Add another recipient');
    await tap(tester, 'Import CSV');
    expect(find.text('4 of these are already here'), findsOneWidget);
    await tap(tester, 'Cancel');
    expect(find.text('4 recipients · 14.00 TAZ'), findsOneWidget);
    await tap(tester, 'Import CSV');
    await tap(tester, 'Skip them');
    expect(
      find.text('Added 1 from invoices.csv. 4 were already here.'),
      findsOneWidget,
    );
    expect(find.text('5 recipients · 20.00 TAZ'), findsOneWidget);
    await tap(tester, 'Add another recipient');
    CsvPicker.offer('again.csv', [row(2)]);
    await tap(tester, 'Import CSV');
    await tap(tester, 'Add it again');
    expect(find.text('6 recipients · 22.00 TAZ'), findsOneWidget);
  });

  desk('a bad file adds nothing and says why in a dialog', (tester) async {
    CsvPicker.offer('bad.csv', ['nowhere,1', row(2)]);
    await compose(tester);
    await type(tester, to: invoiceTo(1), amount: '1');
    await tap(tester, 'Import CSV');
    expect(find.byType(DeskDialog), findsOneWidget);
    expect(find.textContaining('Row 1'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.text('1.00 TAZ'), findsOneWidget);
  });

  desk('a row opens in place to the full address and can be changed', (
    tester,
  ) async {
    final calls = <String>[];
    CsvPicker.offer('invoices.csv', fourRows);
    await compose(tester, calls: calls);
    await tap(tester, 'Import CSV');
    expect(find.byType(GroupedAddress), findsNothing);
    await tester.tap(find.textContaining('"Invoice 3"'));
    await settleDesk(tester);
    expect(
      tester.widget<GroupedAddress>(find.byType(GroupedAddress)).address,
      invoiceTo(3),
    );
    expect(find.text('Recipient 2'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).first, '30');
    await settleDesk(tester);
    expect(find.text('4 recipients · 41.00 TAZ'), findsOneWidget);
    await tester.tap(find.textContaining('"Invoice 5"'));
    await settleDesk(tester);
    expect(find.text('Recipient 4'), findsOneWidget);
    expect(find.text('4 recipients · 41.00 TAZ'), findsOneWidget);
    await tap(tester, 'Close');
    expect(
      [
        for (final p in containerOf(
          tester,
        ).read(paymentDraftsProvider)[vaultId]!.others)
          p.amountZat,
      ],
      [zat(2), zat(30), zat(4), zat(5)],
    );
  });

  desk('the password box lists every payment of a batch', (tester) async {
    CsvPicker.offer('invoices.csv', fourRows);
    await compose(tester, asksPassword: true);
    await tap(tester, 'Import CSV');
    await tester.pump(const Duration(milliseconds: 400));
    await proposeAll(tester);
    final box = find.byType(DeskPasswordDialog);
    for (final amount in ['14.00', '2.00', '3.00', '5.00']) {
      expect(
        find.descendant(of: box, matching: find.textContaining(amount)),
        findsWidgets,
        reason: amount,
      );
    }
  });

  for (final (how, leave) in <(String, Future<void> Function(WidgetTester))>[
    ('Esc', (t) => press(t, LogicalKeyboardKey.escape)),
    (
      'the sidebar',
      (t) => press(
        t,
        LogicalKeyboardKey.digit2,
        holding: LogicalKeyboardKey.controlLeft,
      ),
    ),
  ]) {
    desk('a draft left with $how comes back with Ctrl+N', (tester) async {
      CsvPicker.offer('invoices.csv', fourRows);
      final router = await compose(tester);
      await tap(tester, 'Import CSV');
      await tap(tester, 'Add another recipient');
      await type(tester, to: invoiceTo(1), amount: '1');
      await leave(tester);
      expect(find.byType(SendScreen), findsNothing);
      final container = containerOf(tester);
      expect(relaunchWaitNow(container.read, router), RelaunchWait.writing);
      await press(
        tester,
        LogicalKeyboardKey.digit1,
        holding: LogicalKeyboardKey.controlLeft,
      );
      expect(find.byType(DeskHome), findsOneWidget);
      expect(find.text('Draft · 5 recipients'), findsOneWidget);
      await press(
        tester,
        LogicalKeyboardKey.keyN,
        holding: LogicalKeyboardKey.controlLeft,
      );
      expect(find.text('5 recipients · 15.00 TAZ'), findsOneWidget);
      await tap(tester, 'Discard');
      await tap(tester, 'Discard');
      expect(find.byType(DeskHome), findsOneWidget);
      expect(find.textContaining('Draft ·'), findsNothing);
      expect(relaunchWaitNow(container.read, router), isNull);
    });
  }

  desk('money that is only held back is not called missing', (tester) async {
    await pumpDesk(
      tester,
      path: '/send',
      size: const Size(1280, 900),
      overrides: deskWith(vault: FakeVaultState(total: 10, held: 8)),
    );
    await type(tester, to: invoiceTo(1), amount: '3');
    expect(find.text('Not enough ready to spend'), findsOneWidget);
    expect(find.text(kRestLocked), findsOneWidget);
  });

  desk('money the vault does not have is called missing', (tester) async {
    await pumpDesk(
      tester,
      path: '/send',
      size: const Size(1280, 900),
      overrides: deskWith(vault: FakeVaultState(total: 10, held: 8)),
    );
    await type(tester, to: invoiceTo(1), amount: '11');
    expect(find.text('Not enough TAZ'), findsOneWidget);
  });

  desk('a draft is checked again when it is opened again', (tester) async {
    await compose(tester);
    await type(tester, to: invoiceTo(1), amount: '1');
    await press(tester, LogicalKeyboardKey.escape);
    containerOf(tester)
        .read(paymentDraftsProvider.notifier)
        .keep(
          vaultId,
          PaymentDraft(
            others: [
              rust.PaymentInput(address: 'gone', amountZat: zat(1), memo: ''),
              rust.PaymentInput(
                address: invoiceTo(2),
                amountZat: zat(9000),
                memo: '',
              ),
            ],
            isFolded: true,
          ),
        );
    await settleDesk(tester);
    await press(
      tester,
      LogicalKeyboardKey.keyN,
      holding: LogicalKeyboardKey.controlLeft,
    );
    expect(find.text('Not enough TAZ'), findsOneWidget);
    expect(find.text('gone'), findsOneWidget);
    await tester.tap(find.text('Propose and approve'));
    await settleDesk(tester);
    expect(find.byType(DeskDialog), findsNothing);
    expect(find.byType(SendScreen), findsOneWidget);
  });

  desk('a proposed draft is gone', (tester) async {
    final calls = <String>[];
    await compose(tester, calls: calls);
    await type(tester, to: invoiceTo(1), amount: '1');
    await proposeAll(tester);
    expect(calls, containsAllInOrder(['unlock', 'propose 1']));
    expect(containerOf(tester).read(paymentDraftsProvider), isEmpty);
  });

  desk('a refused proposal keeps the draft', (tester) async {
    await compose(tester);
    await type(tester, to: invoiceTo(1), amount: '1');
    final proposals =
        containerOf(tester).read(proposalsProvider.notifier)
            as RecordingProposals;
    proposals.refusePropose = StateError('no');
    await proposeAll(tester);
    expect(find.byType(SendScreen), findsOneWidget);
    expect(
      containerOf(tester).read(paymentDraftsProvider)[vaultId]!.recipients,
      1,
    );
  });

  desk('Ctrl+Enter presses the button, and only from the composer', (
    tester,
  ) async {
    final calls = <String>[];
    await compose(tester, calls: calls);
    Future<void> enter() => press(
      tester,
      LogicalKeyboardKey.enter,
      holding: LogicalKeyboardKey.controlLeft,
    );
    await enter();
    expect(decisions(calls), isEmpty);
    await type(tester, to: invoiceTo(1), amount: '1');
    await press(tester, LogicalKeyboardKey.enter);
    expect(decisions(calls), isEmpty);
    await enter();
    expect(calls, containsAllInOrder(['unlock', 'propose 1']));
  });

  desk('a payment opened over a draft asks what to do with the draft', (
    tester,
  ) async {
    final router = await compose(tester);
    await type(tester, to: invoiceTo(1), amount: '1');
    await press(tester, LogicalKeyboardKey.escape);
    SendPrefill brought() => SendPrefill(
      payments: [
        rust.PaymentInput(address: invoiceTo(7), amountZat: zat(7), memo: ''),
      ],
    );
    unawaited(router.push('/send', extra: brought()));
    await settleDesk(tester);
    expect(find.text('Add this to your draft?'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.byType(SendScreen), findsNothing);
    unawaited(router.push('/send', extra: brought()));
    await settleDesk(tester);
    await tap(tester, 'Add to it');
    expect(find.text('2 recipients · 8.00 TAZ'), findsOneWidget);
  });

  desk('a linked computer sends a list as one request', (tester) async {
    CsvPicker.offer('invoices.csv', fourRows);
    await compose(tester, isLinked: true);
    await tap(tester, 'Import CSV');
    expect(find.textContaining('left of the'), findsOneWidget);
    await tap(tester, 'Send to phone');
    expect(find.text('4 recipients'), findsOneWidget);
    expect(find.textContaining('these same addresses'), findsOneWidget);
    final shown = [
      for (final e in find.byType(GroupedAddress).evaluate())
        (e.widget as GroupedAddress).address,
    ];
    expect(shown, [for (var n = 2; n <= 5; n++) invoiceTo(n)]);
    await tap(tester, 'Done');
    final container = containerOf(tester);
    expect(container.read(paymentDraftsProvider), isNotEmpty);
    (container.read(proposalsProvider.notifier) as RecordingProposals).show([
      pay(
        'new',
        author: me,
        payments: [
          for (var n = 5; n >= 2; n--)
            rust.PaymentInfo(
              address: invoiceTo(n),
              amountZat: zat(n),
              memo: '',
            ),
        ],
      ),
    ]);
    await settleDesk(tester);
    expect(
      container.read(paymentDraftsProvider),
      isEmpty,
      reason: 'the phone proposed it, so it is never sent twice',
    );
    expect(find.byType(DeskHome), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  desk('a linked computer refuses a request the phone can\'t take', (
    tester,
  ) async {
    CsvPicker.offer('many.csv', [for (var n = 1; n <= 9; n++) row(n)]);
    addTearDown(() => FakeApi.draftBytesLeft = 2048);
    FakeApi.draftBytesLeft = 180 * 6;
    await compose(tester, isLinked: true);
    await tap(tester, 'Import CSV');
    expect(
      find.textContaining('Your phone can take the first 6.'),
      findsOneWidget,
    );
    await tap(tester, 'Send to phone');
    expect(find.byType(DeskDialog), findsNothing);
  });

  desk('a linked computer says when a payment waits', (tester) async {
    await compose(tester, isLinked: true);
    await type(tester, to: invoiceTo(1), amount: '40');
    expect(find.text('Waits 1 day before it goes out'), findsOneWidget);
    expect(find.textContaining('left of the'), findsNothing);
  });
}
