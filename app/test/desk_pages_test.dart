import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/desktop/desk_home.dart';
import 'package:zafe/src/desktop/desktop_dialog.dart';
import 'package:zafe/src/desktop/desktop_kit.dart' show GroupedAddress;
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'package:zafe/src/desktop/desk_home.dart' show DeskHome;
import 'package:zafe/src/rust/api/update.dart';
import 'package:zafe/src/services/desktop_update.dart';

import '../tool/screens/desktop_render_test.dart' show loadDesktopFonts;
import 'support/desk_change.dart' show signersWith;
import 'support/desk_states.dart';
import 'support/desktop.dart';
import 'support/fakes.dart';
import 'support/payments.dart';

Future<void> openPage(
  WidgetTester tester,
  List<String> calls,
  List<rust.ProposalInfo> items, {
  String path = '/home',
  bool asksPassword = false,
  rust.PolicyInfo? policy,
  rust.ReviewInfo? review,
  double textScale = 1,
  bool hideAmounts = false,
}) => pumpDesk(
  tester,
  path: path,
  textScale: textScale,
  overrides: deskWith(
    items: items,
    calls: calls,
    asksPassword: asksPassword,
    policy: policy,
    review: review,
    hideAmounts: hideAmounts,
  ),
);

Future<void> press(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  LogicalKeyboardKey? holding,
}) async {
  if (holding != null) await tester.sendKeyDownEvent(holding);
  await tester.sendKeyEvent(key);
  if (holding != null) await tester.sendKeyUpEvent(holding);
  await settleDesk(tester);
}

Iterable<String> decisions(List<String> calls) =>
    calls.where((c) => !c.startsWith('check'));

bool inWindow(WidgetTester tester, Finder found, {double bottom = 560}) {
  final box = tester.getRect(found);
  return box.top >= 0 && box.bottom <= bottom;
}

String? focusedLabel(WidgetTester tester) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return null;
  final texts = find.descendant(
    of: find.byWidget(context.widget),
    matching: find.byType(Text),
  );
  return [
    for (final e in texts.evaluate()) (e.widget as Text).data ?? '',
  ].join(' ');
}

void desk(String name, Future<void> Function(WidgetTester tester) body) =>
    testWidgets(name, (tester) async {
      onLinux();
      mockBridge();
      emptyPreferences();
      await tester.runAsync(loadDesktopFonts);
      try {
        await body(tester);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.reset();
        offLinux();
      }
    });

void main() {
  desk('a request shows what it pays and both answers without scrolling', (
    tester,
  ) async {
    await openPage(tester, [], [askedInFull, ...sentTwo], path: '/proposal/a');
    final bar = tester.getRect(find.text('Approve')).top;
    expect(inWindow(tester, find.text('Decline')), isTrue);
    expect(inWindow(tester, find.text('Approve')), isTrue);
    expect(inWindow(tester, find.text('Cancel for everyone')), isTrue);
    for (final seen in [
      find.textContaining('80.00').first,
      find.textContaining('First payment to this address'),
      find.textContaining('Waits until'),
    ]) {
      expect(inWindow(tester, seen, bottom: bar), isTrue, reason: '$seen');
    }
  });

  desk('no shortcut and no key on arrival approves, declines or cancels', (
    tester,
  ) async {
    final calls = <String>[];
    await openPage(tester, calls, [
      asked,
      waiting,
      ...sentTwo,
    ], path: '/proposal/a');
    for (final key in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.space,
      LogicalKeyboardKey.keyA,
      LogicalKeyboardKey.keyY,
      LogicalKeyboardKey.delete,
    ]) {
      await press(tester, key);
      await press(tester, key, holding: LogicalKeyboardKey.controlLeft);
    }
    expect(decisions(calls), isEmpty);
    expect(find.text('Approve'), findsOneWidget);
  });

  desk('the decision is the last stop of the Tab key, and Enter then works', (
    tester,
  ) async {
    final calls = <String>[];
    await openPage(tester, calls, [asked, ...sentTwo], path: '/proposal/a');
    final order = <String>[];
    for (var i = 0; i < 30; i++) {
      await press(tester, LogicalKeyboardKey.tab);
      final at = focusedLabel(tester) ?? '';
      order.add(at);
      if (at.contains('Approve')) break;
    }
    int seen(String label) => order.indexWhere((x) => x.contains(label));
    expect(seen('Copy'), greaterThanOrEqualTo(0), reason: '$order');
    expect(seen('Cancel for everyone'), greaterThan(seen('Copy')));
    expect(seen('Decline'), greaterThan(seen('Cancel for everyone')));
    expect(seen('Approve'), greaterThan(seen('Decline')));
    expect(decisions(calls), isEmpty);
    await press(tester, LogicalKeyboardKey.enter);
    await tester.pump(const Duration(seconds: 2));
    expect(calls, containsAllInOrder(['unlock', 'approve a']));
  });

  desk('the password box names the payment it approves', (tester) async {
    final calls = <String>[];
    await openPage(
      tester,
      calls,
      [askedInFull],
      path: '/proposal/a',
      asksPassword: true,
    );
    await tester.tap(find.text('Approve'));
    await settleDesk(tester);
    expect(find.text('Approve this payment'), findsOneWidget);
    expect(find.text('Goes out'), findsOneWidget);
    expect(find.text('Any signer can cancel.'), findsOneWidget);
    expect(find.textContaining('undone'), findsNothing);
    expect(find.textContaining('80.00'), findsNWidgets(2));
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.text('Approve this payment'), findsNothing);
    expect(decisions(calls), isEmpty);
  });

  desk('the cancel question has no default key and Esc keeps the payment', (
    tester,
  ) async {
    final calls = <String>[];
    await openPage(tester, calls, [waiting], path: '/proposal/w');
    await tester.tap(find.text('Cancel for everyone'));
    await settleDesk(tester);
    expect(find.text('Cancel this payment?'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.text('Cancel this payment?'), findsOneWidget);
    expect(decisions(calls), isEmpty);
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.text('Cancel this payment?'), findsNothing);
    expect(decisions(calls), isEmpty);
    await tester.tap(find.text('Cancel for everyone'));
    await settleDesk(tester);
    await tester.tap(find.text('Cancel for everyone').last);
    await settleDesk(tester);
    expect(calls, containsAllInOrder(['unlock', 'cancel w']));
  });

  desk('the address tools of New payment fit at twice the text size', (
    tester,
  ) async {
    await openPage(tester, [], sentTwo, path: '/send', textScale: 2);
    expect(find.text('Paid before'), findsOneWidget);
    expect(find.text('Import CSV'), findsOneWidget);
    expect(tester.getRect(find.text('Import CSV')).right, lessThan(900));
    expect(tester.takeException(), isNull);
  });

  desk('with amounts hidden, the cancel question names the payment without its '
      'amount', (tester) async {
    await openPage(tester, [], [waiting], hideAmounts: true);
    await tester.tap(find.text('Cancel for everyone'));
    await settleDesk(tester);
    final asked = find.byType(DeskConfirm);
    expect(
      find.descendant(of: asked, matching: find.textContaining('80.00')),
      findsNothing,
    );
    expect(
      find.descendant(of: asked, matching: find.textContaining('Q1 grants')),
      findsOneWidget,
    );
  });

  desk('Cancel on Home asks once before anything is cancelled', (tester) async {
    final calls = <String>[];
    await openPage(tester, calls, [waiting]);
    await tester.tap(find.text('Cancel for everyone'));
    await settleDesk(tester);
    expect(find.text('Cancel this payment?'), findsOneWidget);
    final asked = find.byType(DeskConfirm);
    for (final named in ['80.00', 'Q1 grants']) {
      expect(
        find.descendant(of: asked, matching: find.textContaining(named)),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(of: asked, matching: find.byType(GroupedAddress)),
      findsOneWidget,
    );
    expect(decisions(calls), isEmpty);
    await tester.tap(find.text('Keep it'));
    await settleDesk(tester);
    expect(find.text('Cancel this payment?'), findsNothing);
    expect(decisions(calls), isEmpty);
    expect(find.textContaining('80'), findsWidgets);
  });

  desk('a refused payment never offers to approve and says why', (
    tester,
  ) async {
    await openPage(
      tester,
      [],
      [asked, ...paidPayee],
      path: '/proposal/a',
      review: reviewRefused(rust.RefusalReason.dontApprove),
    );
    expect(find.text('Don\'t approve this'), findsOneWidget);
    expect(find.text('Approve'), findsNothing);
    expect(find.textContaining('Paid '), findsNothing);
    expect(find.textContaining('Checked on this computer'), findsNothing);
    final cancel = tester.getRect(find.text('Cancel for everyone'));
    expect(cancel.left, greaterThan(tester.getRect(find.text('Decline')).left));
  });

  desk('many recipients must be scrolled through before approving', (
    tester,
  ) async {
    final calls = <String>[];
    await openPage(tester, calls, [manyAsk], path: '/proposal/many');
    expect(find.text('Approve'), findsNothing);
    for (var i = 0; i < 30 && find.text('Approve').evaluate().isEmpty; i++) {
      await tester.tap(find.text('See the rest'));
      await settleDesk(tester);
    }
    expect(find.text('Approve'), findsOneWidget);
    expect(decisions(calls), isEmpty);
  });

  desk('a payment that is over only by the sum shows the sum', (tester) async {
    await openPage(
      tester,
      [],
      [pay('a', amount: 38.25)],
      path: '/proposal/a',
      policy: policyNow(counted: 41),
    );
    expect(
      find.textContaining('With 41 TAZ already counted, this is 79.25 TAZ.'),
      findsOneWidget,
    );
  });

  desk('New payment never proposes with a plain Enter', (tester) async {
    final calls = <String>[];
    await pumpDesk(
      tester,
      path: '/send',
      extra: SendPrefill(
        payments: [
          rust.PaymentInput(address: payee, amountZat: zat(4), memo: ''),
        ],
      ),
      overrides: deskWith(calls: calls),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await settleDesk(tester);
    await press(
      tester,
      LogicalKeyboardKey.enter,
      holding: LogicalKeyboardKey.metaLeft,
    );
    await press(tester, LogicalKeyboardKey.enter);
    expect(decisions(calls), isEmpty);
    await tester.tap(find.text('Propose and approve'));
    await settleDesk(tester);
    expect(calls, containsAllInOrder(['unlock', 'propose 1']));
  });

  desk('approving a raised limit names it in the password box', (tester) async {
    final calls = <String>[];
    await openPage(
      tester,
      calls,
      const [],
      path: '/spending-policy/change/p1',
      policy: policyNow(changes: [limitChange('p1', policy: policyOf(200))]),
      asksPassword: true,
    );
    expect(find.textContaining('50 \u2192 200 TAZ'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.text('Password'), findsNothing);
    await tester.tap(find.text('Approve raising the limit'));
    await settleDesk(tester);
    expect(find.text('Password'), findsOneWidget);
    expect(find.textContaining('50 \u2192 200 TAZ'), findsNWidgets(2));
    await press(tester, LogicalKeyboardKey.escape);
    expect(decisions(calls), isEmpty);
  });

  desk('the limit opens with the caret in its amount', (tester) async {
    await openPage(
      tester,
      [],
      const [],
      path: '/spending-policy',
      policy: policyNow(),
    );
    await tester.tap(find.text('Change'));
    await settleDesk(tester);
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.focusNode.hasPrimaryFocus, isTrue);
    expect(
      tester.getRect(find.text('TAZ').first).left -
          tester.getRect(find.byType(EditableText)).right,
      lessThan(12),
    );
    await tester.enterText(find.byType(EditableText), '1');
    await settleDesk(tester);
    expect(tester.getSize(find.byType(EditableText)).width, lessThan(40));
  });

  desk('what waits for you comes before what waits by itself', (tester) async {
    await openPage(tester, [], [waiting, asked, ...sentTwo]);
    expect(find.byType(DeskHome), findsOneWidget);
    final asks = tester.getRect(find.text('Maya asks to send')).top;
    final waits = tester.getRect(find.textContaining('Goes out')).top;
    expect(asks, lessThan(waits));
  });

  desk('four things waiting and New payment all fit the smallest window', (
    tester,
  ) async {
    await openPage(tester, [], [...fourPayments, ...sentTwo]);
    for (final seen in [
      find.text('Maya asks to send'),
      find.textContaining('Hosting'),
      find.textContaining('Approved, not sent yet'),
      find.text('Recent activity'),
      find.text('New payment'),
    ]) {
      expect(inWindow(tester, seen, bottom: 535), isTrue, reason: '$seen');
    }
  });

  desk('Home by keyboard only opens and moves, it never decides', (
    tester,
  ) async {
    final calls = <String>[];
    await openPage(tester, calls, [...fourPayments, ...sentTwo]);
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.byType(DeskHome), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.text('Decline'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.byType(DeskHome), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.text('Cancel this payment?'), findsNothing);
    await press(tester, LogicalKeyboardKey.escape);
    for (final key in [
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit1,
    ]) {
      await press(tester, key, holding: LogicalKeyboardKey.controlLeft);
    }
    expect(find.byType(DeskHome), findsOneWidget);
    await press(
      tester,
      LogicalKeyboardKey.keyN,
      holding: LogicalKeyboardKey.controlLeft,
    );
    expect(find.text('Propose and approve'), findsOneWidget);
    expect(decisions(calls), isEmpty);
  });

  desk('the password box says what can still be done after approving', (
    tester,
  ) async {
    for (final (approvals, line) in [
      ([maya], 'It can\'t be undone.'),
      (<String>[], 'You can\'t take your approval back.'),
    ]) {
      await openPage(
        tester,
        [],
        [pay('now', amount: 4.25, waits: false, approvals: approvals)],
        path: '/proposal/now',
        asksPassword: true,
      );
      await tester.tap(find.textContaining(RegExp('^Approve')).last);
      await settleDesk(tester);
      expect(find.text(line), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  desk('New payment says a first payment and a known address', (tester) async {
    for (final (address, line) in [
      (
        fullAddress,
        'First payment to this address. Call the payee on a number you already have and compare it.',
      ),
      (sentTwo.first.payments.single.address, 'Paid 2 times, last '),
    ]) {
      await pumpDesk(
        tester,
        path: '/send',
        extra: SendPrefill(
          payments: [
            rust.PaymentInput(address: address, amountZat: zat(4), memo: ''),
          ],
        ),
        overrides: deskWith(items: sentTwo),
      );
      await settleDesk(tester);
      expect(find.textContaining(line), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  desk('every recipient has its own line and is seen before proposing', (
    tester,
  ) async {
    final calls = <String>[];
    await pumpDesk(
      tester,
      path: '/send',
      extra: SendPrefill(
        payments: [
          rust.PaymentInput(address: payee, amountZat: zat(2), memo: 'Again'),
          for (final p in manyPayments.take(3))
            rust.PaymentInput(
              address: p.address,
              amountZat: p.amountZat,
              memo: p.memo,
            ),
        ],
      ),
      overrides: deskWith(items: sentTwo, calls: calls),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await settleDesk(tester);
    expect(find.textContaining('Paid 2 times'), findsOneWidget);
    expect(
      find.textContaining('First payment to this address'),
      findsNWidgets(3),
    );
    expect(find.text('Propose and approve'), findsNothing);
    for (var i = 0; i < 8; i++) {
      if (find.text('See the rest').evaluate().isEmpty) break;
      await tester.tap(find.text('See the rest'));
      await settleDesk(tester);
      expect(decisions(calls), isEmpty);
    }
    expect(inWindow(tester, find.text('Amount')), isTrue);
    expect(find.text('Propose and approve'), findsOneWidget);
  });

  desk('nothing says it is building while the password is asked', (
    tester,
  ) async {
    final calls = <String>[];
    await pumpDesk(
      tester,
      path: '/send',
      extra: SendPrefill(
        payments: [
          rust.PaymentInput(address: payee, amountZat: zat(4), memo: ''),
        ],
      ),
      overrides: deskWith(calls: calls, asksPassword: true),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await settleDesk(tester);
    await tester.tap(find.text('Propose and approve'));
    await settleDesk(tester);
    expect(find.text('Propose and approve this payment'), findsOneWidget);
    expect(find.textContaining('Building'), findsNothing);
    expect(decisions(calls), isEmpty);
  });

  desk('a long vault name never breaks inside a word at twice the text size', (
    tester,
  ) async {
    await pumpDesk(tester, path: '/home', textScale: 2, overrides: nineHome());
    const name = 'International Shielded Grants Committee';
    final box = tester.renderObject<RenderParagraph>(find.text(name).first);
    expect(box.size.width, greaterThanOrEqualTo(box.getMinIntrinsicWidth(0)));
  });

  desk('the spending limit opens from Settings', (tester) async {
    await openPage(
      tester,
      [],
      const [],
      path: '/settings',
      policy: policyNow(counted: 18.5),
    );
    await tester.ensureVisible(find.text('Spending limit'));
    await settleDesk(tester);
    await tester.tap(find.text('Spending limit'));
    await settleDesk(tester);
    expect(find.text('Up to 50 TAZ in 7 days'), findsOneWidget);
    expect(find.text('18.5 of 50 TAZ'), findsOneWidget);
  });

  for (final scale in [1.0, 2.0]) {
    desk('the sidebar has room for a line above the sync state at $scale', (
      tester,
    ) async {
      await openPage(tester, [], const [], textScale: scale);
      final last = tester.getRect(find.text('Settings').first);
      final sync = tester.getRect(find.text('Synced'));
      expect(sync.top - last.bottom, greaterThan(28 + 28 * scale));
    });
  }

  desk(
    'an app update stays out of Home, a required one asks once it is ready',
    (tester) async {
      for (final (ready, required) in [
        (false, false),
        (true, false),
        (false, true),
        (true, true),
      ]) {
        final update = DesktopUpdate(
          phase: ready
              ? DesktopUpdatePhase.ready
              : DesktopUpdatePhase.available,
          ready: ready ? const ReadyUpdate(version: '0.3.0') : null,
          offer: UpdateOffer(
            version: '0.3.0',
            sequence: BigInt.two,
            notes: '',
            method: UpdateMethod.installer,
            mandatory: required,
          ),
          staleSince: BigInt.from(1772776000),
        );
        await pumpDesk(
          tester,
          path: '/home',
          overrides: [
            ...deskWith(),
            desktopUpdateProvider.overrideWith(() => _Update(update)),
          ],
        );
        await settleDesk(tester);
        expect(
          find.descendant(
            of: find.byType(DeskHome),
            matching: find.textContaining('pdate'),
          ),
          findsNothing,
        );
        final asks = ready && required ? findsOneWidget : findsNothing;
        expect(find.text('Update Zafe to 0.3.0'), asks);
        expect(find.text('This update is required.'), asks);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  desk('at twice the text size the password box opens on its title', (
    tester,
  ) async {
    await pumpDesk(
      tester,
      overrides: signersWith(changes: [changeApprove], asksPassword: true),
      path: '/signers/change/c1',
      textScale: 2,
    );
    for (var i = 0; i < 30; i++) {
      if (find.text('See the rest').evaluate().isEmpty) break;
      await tester.tap(find.text('See the rest'));
      await settleDesk(tester);
    }
    await tester.tap(find.text('Approve the new signer'));
    await settleDesk(tester);
    final title = find.text('Approve this change of signers');
    expect(title.hitTestable(), findsOneWidget);
    expect(find.byType(EditableText).hitTestable(), findsNothing);
    tester.testTextInput.enterText('p');
    await settleDesk(tester);
    expect(find.byType(EditableText).hitTestable(), findsOneWidget);
  });
}

class _Update extends DesktopUpdateNotifier {
  _Update(this.value);
  final DesktopUpdate value;

  @override
  DesktopUpdate build() => value;
}
