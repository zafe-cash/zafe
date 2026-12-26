import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/formatting/member_label.dart' show groupedAddress;
import 'package:zafe/src/desktop/desk_payment.dart' show DeskTxId;
import 'package:zafe/src/desktop/desk_search.dart';
import 'package:zafe/src/desktop/desk_select.dart';
import 'package:zafe/src/desktop/desktop_kit.dart';

import 'desk_pages_test.dart' show desk, openPage, press;
import 'support/desk_states.dart';
import 'support/desktop.dart';

Future<String?> dragOver(WidgetTester tester, Finder found) async {
  String? copied;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    },
  );
  final box = tester.getRect(found);
  final mouse = await tester.startGesture(
    box.topLeft + const Offset(1, 4),
    kind: PointerDeviceKind.mouse,
  );
  await tester.pump();
  await mouse.moveTo(box.center);
  await tester.pump();
  await mouse.moveTo(box.bottomRight - const Offset(1, 4));
  await tester.pump();
  await mouse.up();
  await tester.pump();
  await press(
    tester,
    LogicalKeyboardKey.keyC,
    holding: LogicalKeyboardKey.controlLeft,
  );
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    null,
  );
  return copied;
}

void main() {
  test('an address is copied without the spaces it is shown with', () {
    final address = askedInFull.payments.first.address;
    final shown = groupedAddress(address);
    expect(copiedText(shown, [address]), address);
    expect(
      copiedText(shown.substring(0, 20), [address]),
      shown.substring(0, 20).replaceAll(' ', ''),
    );
    expect(copiedText('Pay $shown now', [address]), 'Pay $address now');
    expect(copiedText('two words', [address]), 'two words');
  });

  desk('the address, message and Tx ID of a payment can be selected', (
    tester,
  ) async {
    await openPage(tester, [], [askedInFull, ...sentTwo], path: '/proposal/a');
    expect(
      await dragOver(tester, find.byType(GroupedAddress).first),
      contains(askedInFull.payments.first.address),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await openPage(tester, [], sentTwo, path: '/proposal/s1');
    expect(
      await dragOver(tester, find.textContaining('Translations').first),
      contains('Translations'),
    );
    final txid = find.descendant(
      of: find.byType(DeskTxId),
      matching: find.text(sentTwo.first.txid!),
    );
    await tester.ensureVisible(txid);
    await settleDesk(tester);
    expect(await dragOver(tester, txid), contains(sentTwo.first.txid!));
  });

  desk('Ctrl+F finds a payment by message, amount or address', (tester) async {
    await openPage(tester, [], sentTwo, path: '/activity');
    expect(find.textContaining('"Translations"'), findsOneWidget);
    expect(find.textContaining('"Domain names"'), findsOneWidget);
    await press(
      tester,
      LogicalKeyboardKey.keyF,
      holding: LogicalKeyboardKey.controlLeft,
    );
    final field = find.descendant(
      of: find.byType(DeskSearchField),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    for (final typed in ['transl', '15.5']) {
      await tester.enterText(field, typed);
      await settleDesk(tester);
      expect(
        find.textContaining('"Translations"'),
        findsOneWidget,
        reason: typed,
      );
      expect(
        find.textContaining('"Domain names"'),
        findsNothing,
        reason: typed,
      );
    }
    await tester.enterText(field, sentTwo.first.payments.first.address);
    await settleDesk(tester);
    expect(find.textContaining('"Translations"'), findsOneWidget);
    await tester.enterText(field, 'nobody');
    await settleDesk(tester);
    expect(find.text(kNothingFound), findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.textContaining('"Domain names"'), findsOneWidget);
  });

  desk('Ctrl+F stays with a dialog that is open', (tester) async {
    await openPage(tester, [], sentTwo, path: '/activity');
    final field = find.descendant(
      of: find.byType(DeskSearchField),
      matching: find.byType(EditableText),
    );
    unawaited(
      showDialog<void>(
        context: tester.element(find.byType(DeskSearchField)),
        builder: (_) => const Center(child: Text('A question')),
      ),
    );
    await settleDesk(tester);
    expect(find.text('A question'), findsOneWidget);
    await press(
      tester,
      LogicalKeyboardKey.keyF,
      holding: LogicalKeyboardKey.controlLeft,
    );
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isFalse);
  });

  desk('hidden amounts can\'t be found by searching for them', (tester) async {
    await openPage(tester, [], sentTwo, path: '/activity', hideAmounts: true);
    await tester.enterText(
      find.descendant(
        of: find.byType(DeskSearchField),
        matching: find.byType(EditableText),
      ),
      '15.5',
    );
    await settleDesk(tester);
    expect(find.text(kNothingFound), findsOneWidget);
  });

  desk('the sidebar tells its shortcuts', (tester) async {
    await openPage(tester, [], sentTwo);
    for (final tip in [
      'Home (Ctrl 1)',
      'Activity (Ctrl 2)',
      'Signers (Ctrl 3)',
      'Settings (Ctrl 4)',
      'Lock (Ctrl L)',
    ]) {
      expect(find.byTooltip(tip), findsOneWidget);
    }
  });
}
