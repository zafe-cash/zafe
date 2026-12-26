import 'dart:io';

import 'package:zafe/src/core/errors/zafe_error_copy.dart' show kFinishOnPhone;
import 'package:zafe/src/features/signers/change_model.dart' show kSwitchLabel;
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/desktop/desktop_dialog.dart'
    show DeskDialog, DeskSheetCard;
import 'package:zafe/src/desktop/desktop_status.dart' show DeskNotice;
import 'package:zafe/src/desktop/desk_onboarding.dart' show DeskSteps;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/storage/member_names.dart';
import 'package:zafe/src/features/signers/change_screens.dart'
    show kSomeoneCancels;
import 'package:zafe/src/providers/member_changes_provider.dart';
import 'package:zafe/src/providers/setup_step.dart' show lastLookKey;
import 'package:zafe/src/rust/api/members.dart'
    show MemberChangeAction, MemberChangeStage;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/desk_change.dart';
import 'support/desk_states.dart';
import 'support/desktop.dart';
import 'support/fakes.dart';
import 'support/payments.dart';

const _change = '/signers/change/c1';
const _words = '/signers/change/c1/words/$nina';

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

Future<void> press(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label).last);
  await tester.pump();
  await tester.tap(find.text(label).last);
  await settleDesk(tester);
}

Future<void> key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await settleDesk(tester);
}

String? where(GoRouter router) => router.state.uri.toString();

String focused() {
  final node = primaryFocus!.context!;
  final found = <String>[];
  node.visitChildElements((child) {
    void look(Element e) {
      final w = e.widget;
      if (w is Text && w.data != null) found.add(w.data!);
      e.visitChildElements(look);
    }

    look(child);
  });
  return found.join(' ');
}

Future<bool> tabTo(WidgetTester tester, String label) async {
  for (var i = 0; i < 40; i++) {
    if (focused().contains(label)) return true;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  return false;
}

void main() {
  final support = Directory.systemTemp.createTempSync('zafe-desk-members');
  setUpAll(() {
    mockBridge();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => support.path,
        );
  });
  tearDownAll(() => support.deleteSync(recursive: true));

  desk('money that gets stuck is seen before the change is approved', (
    tester,
  ) async {
    final calls = <String>[];
    await pumpDesk(
      tester,
      overrides: signersWith(changes: [strands], calls: calls),
      path: _change,
    );
    expect(find.text('Approve the new signer'), findsNothing);
    for (var i = 0; i < 8; i++) {
      final rest = find.text('See the rest');
      if (rest.evaluate().isEmpty) break;
      await tester.tap(rest);
      await settleDesk(tester);
      expect(calls.where((c) => c.startsWith('approve')), isEmpty);
    }
    await press(tester, 'Approve the new signer');
    expect(calls.where((c) => c.startsWith('approve')), hasLength(1));
  });

  desk('no key approves, declines or cancels a change', (tester) async {
    for (final c in [changeApprove, changeMoving, leaverAsk, changeInvited]) {
      final calls = <String>[];
      final router = await pumpDesk(
        tester,
        overrides: signersWith(changes: [c], calls: calls),
        path: _change,
      );
      for (final k in [
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.space,
        LogicalKeyboardKey.keyA,
        LogicalKeyboardKey.keyY,
      ]) {
        await key(tester, k);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await key(tester, k);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      }
      expect(calls, isEmpty);
      expect(where(router), _change);
    }
  });

  desk('asking to cancel needs its button, never Enter', (tester) async {
    final calls = <String>[];
    await pumpDesk(
      tester,
      overrides: signersWith(changes: [changeMoving], calls: calls),
      path: _change,
    );
    await press(tester, 'Ask to cancel the change');
    await key(tester, LogicalKeyboardKey.enter);
    expect(calls, isEmpty);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.text('Ask to cancel the change?'), findsNothing);
    expect(calls, isEmpty);
    await press(tester, 'Ask to cancel the change');
    await press(tester, 'Ask to cancel');
    expect(calls, ['unlock', 'call off']);
  });

  desk('a cancel someone asked for shows on the change and opens', (
    tester,
  ) async {
    final router = await pumpDesk(
      tester,
      overrides: signersWith(changes: [changeMoving], items: [cancelAsked]),
      path: _change,
    );
    expect(find.textContaining('1 of 2 approved'), findsOneWidget);
    expect(find.text('Ask to cancel the change'), findsOneWidget);
    await press(tester, kSomeoneCancels);
    expect(where(router), contains('cancel1'));
  });

  desk('words that differ stay known after a restart, until compared again', (
    tester,
  ) async {
    final calls = <String>[];
    await pumpDesk(
      tester,
      overrides: signersWith(changes: [changeWords], calls: calls),
      path: _words,
    );
    await press(tester, 'They don\'t match');
    final kept = await SharedPreferences.getInstance();
    final stored = {for (final k in kept.getKeys()) k: kept.get(k)!};
    await tester.pumpWidget(const SizedBox.shrink());
    final again = signersWith(changes: [changeWords], calls: calls);
    keptPreferences(stored);
    await pumpDesk(tester, overrides: again, path: _change);
    expect(find.textContaining('didn\'t match'), findsWidgets);
    await pumpDesk(tester, overrides: again, path: _words);
    expect(find.text('We read them out. They match.'), findsNothing);
    expect(calls, isEmpty);
    await press(tester, 'Compare again');
    expect(find.text('We read them out. They match.'), findsOneWidget);
  });

  desk('the password box names the change in exact values', (tester) async {
    await pumpDesk(
      tester,
      overrides: signersWith(changes: [changeApprove], asksPassword: true),
      path: _change,
    );
    while (find.text('See the rest').evaluate().isNotEmpty) {
      await press(tester, 'See the rest');
    }
    await press(tester, 'Approve the new signer');
    expect(find.text('Approve this change of signers'), findsOneWidget);
    expect(find.text('A new signer replaces Ravi'), findsWidgets);
    expect(find.text('Still 2 of 3'), findsWidgets);
    expect(find.textContaining('142.3748'), findsWidgets);
    expect(
      find.textContaining('You can\'t take your approval back.'),
      findsOneWidget,
    );
    expect(find.textContaining('undone'), findsNothing);
  });

  desk('a vault of nine names everyone who will control the money', (
    tester,
  ) async {
    await pumpDesk(
      tester,
      overrides: signersWith(
        vault: NineVaultState(),
        named: longNames,
        changes: [
          nine(approvals: [maya]),
        ],
      ),
      path: _change,
    );
    expect(find.text('Will control the money'), findsOneWidget);
    for (final k in eightOthers.where((k) => k != ravi)) {
      expect(find.textContaining(longNames.nameOf(k)!), findsWidgets);
    }
    expect(find.text('See the rest'), findsOneWidget);
  });

  desk('whoever left with a key nobody needs isn\'t asked to back it up', (
    tester,
  ) async {
    await pumpDesk(
      tester,
      overrides: signersWith(changes: [changeLeft], isBackedUp: false),
      path: _change,
    );
    expect(
      find.textContaining('The others don\'t need your key any more'),
      findsOneWidget,
    );
    expect(find.text('Back up now'), findsNothing);
  });

  desk('whoever left is told to back up, and can remove the vault', (
    tester,
  ) async {
    final router = await pumpDesk(
      tester,
      overrides: signersWith(
        changes: [
          change(
            'c1',
            stage: MemberChangeStage.done,
            action: MemberChangeAction.left,
            leaving: [me],
            proposer: maya,
            lateCanFollow: false,
          ),
        ],
        isBackedUp: false,
      ),
      path: _change,
    );
    expect(find.text('Remove from this computer'), findsOneWidget);
    expect(
      find.textContaining(
        'Your key still counts there. Back it up before you remove it.',
      ),
      findsOneWidget,
    );
    await press(tester, 'Back up first');
    expect(where(router), '/export');
  });

  desk('Signers works from the keyboard alone', (tester) async {
    final router = await pumpDesk(
      tester,
      overrides: signersWith(),
      path: '/signers',
    );
    expect(focused(), contains('Any 2 of these 3 can send'));
    expect(await tabTo(tester, 'Ravi'), isTrue);
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.text('Replace'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.text('Replace'), findsNothing);
    expect(where(router), '/signers');
    expect(await tabTo(tester, 'Ravi'), isTrue);
    await key(tester, LogicalKeyboardKey.enter);
    for (final item in ['Rename', 'Lost or new device', 'Replace']) {
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), item);
    }
    await key(tester, LogicalKeyboardKey.enter);
    expect(where(router), '/signers/change?leave=$ravi&join=1');
  });

  desk('renaming saves on Enter and leaves on Esc', (tester) async {
    await pumpDesk(tester, overrides: signersWith(), path: '/signers');
    await press(tester, 'Ravi');
    await press(tester, 'Rename');
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.text('Name this signer'), findsNothing);
    await press(tester, 'Ravi');
    await press(tester, 'Rename');
    expect(find.byType(DeskDialog), findsOneWidget);
    expect(find.byType(DeskSheetCard), findsNothing);
    await tester.enterText(find.byType(EditableText), 'Ravi P');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    for (var i = 0; i < 2000; i++) {
      if (find.text('Name this signer').evaluate().isEmpty) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Name this signer'), findsNothing);
    final kept = await tester.runAsync(
      () => MemberNames.read(FakeVaultState().activeId!),
    );
    expect(kept![ravi], 'Ravi P');
  });

  desk('the decision comes last in Tab, and See the rest never approves', (
    tester,
  ) async {
    final calls = <String>[];
    await pumpDesk(
      tester,
      overrides: signersWith(changes: [strands], calls: calls),
      path: _change,
    );
    expect(await tabTo(tester, 'See the rest'), isTrue);
    for (var i = 0; i < 8 && focused().contains('See the rest'); i++) {
      await key(tester, LogicalKeyboardKey.enter);
      expect(calls, isEmpty);
    }
    final order = <String>[];
    while (!focused().contains('Approve the new signer')) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      order.add(focused());
      expect(order.length, lessThan(40));
    }
    primaryFocus!.previousFocus();
    await tester.pump();
    expect(focused(), contains('Decline'));
    expect(calls, isEmpty);
  });

  desk('destructive dialogs do nothing on Enter and close on Esc', (
    tester,
  ) async {
    for (final (c, path, opens, title) in [
      (changeInvited, _change, 'Take back', 'Take back this change?'),
      (
        change(
          'c1',
          stage: changeWords.stage,
          action: changeWords.action,
          joiners: changeWords.joiners,
          canTakeBack: true,
        ),
        _words,
        'They don\'t match',
        'The words don\'t match?',
      ),
    ]) {
      final calls = <String>[];
      final router = await pumpDesk(
        tester,
        overrides: signersWith(changes: [c], calls: calls),
        path: path,
      );
      await press(tester, opens);
      expect(find.text(title), findsOneWidget);
      await key(tester, LogicalKeyboardKey.enter);
      expect(calls, isEmpty);
      if (find.text(title).evaluate().isNotEmpty) {
        await key(tester, LogicalKeyboardKey.escape);
      }
      expect(find.text(title), findsNothing);
      expect(calls, isEmpty);
      expect(where(router), path);
    }
  });

  desk('a joiner\'s mismatch stays after a restart', (tester) async {
    await pumpDesk(
      tester,
      overrides: signersWith(vault: JoiningVaultState()),
      path: '/setup',
    );
    await press(tester, 'They don\'t match');
    final kept = await SharedPreferences.getInstance();
    final stored = {for (final k in kept.getKeys()) k: kept.get(k)!};
    await tester.pumpWidget(const SizedBox.shrink());
    final again = signersWith(vault: JoiningVaultState());
    keptPreferences(stored);
    await pumpDesk(tester, overrides: again, path: '/setup');
    expect(find.textContaining('didn\'t match'), findsWidgets);
    expect(find.text('We read them out. They match.'), findsNothing);
    expect(find.text('Leave'), findsOneWidget);
  });

  desk('the backup says Encrypting only once the password is given', (
    tester,
  ) async {
    await pumpDesk(
      tester,
      overrides: signersWith(asksPassword: true),
      path: '/export',
    );
    final words = [
      for (final tile in find.byType(Text).evaluate())
        if ((tile.widget as Text).data case final text?
            when RegExp(r'^[a-z]{3,8}$').hasMatch(text))
          text,
    ];
    expect(words, hasLength(12));
    await press(tester, 'I saved them');
    final asked = [
      for (final label in find.textContaining(RegExp(r'^Word \d+$')).evaluate())
        int.parse((label.widget as Text).data!.split(' ').last),
    ];
    for (final (i, n) in asked.indexed) {
      await tester.enterText(find.byType(EditableText).at(i), words[n - 1]);
      await tester.pump();
    }
    await press(tester, 'Create backup');
    expect(find.text('Export'), findsWidgets);
    expect(find.text('Encrypting...'), findsNothing);
  });

  desk('the invite gives way to the change once its signer has joined', (
    tester,
  ) async {
    final router = await pumpDesk(
      tester,
      overrides: signersWith(changes: [changeInvited], next: [changeWords]),
      path: '$_change/invite?new=1',
    );
    expect(where(router), '$_change/invite?new=1');
    await containerOf(tester).read(memberChangesProvider.notifier).refresh();
    await settleDesk(tester);
    expect(where(router), _change);
    expect(find.text('Compare safety words'), findsWidgets);
  });

  desk('the backup check starts in word one and Enter carries it through', (
    tester,
  ) async {
    await pumpDesk(
      tester,
      overrides: signersWith(asksPassword: true),
      path: '/export',
    );
    final words = [
      for (final tile in find.byType(Text).evaluate())
        if ((tile.widget as Text).data case final text?
            when RegExp(r'^[a-z]{3,8}$').hasMatch(text))
          text,
    ];
    await press(tester, 'I saved them');
    final asked = [
      for (final label in find.textContaining(RegExp(r'^Word \d+$')).evaluate())
        int.parse((label.widget as Text).data!.split(' ').last),
    ];
    for (final (i, n) in asked.indexed) {
      final field = find.byType(EditableText).at(i);
      expect(
        tester.widget<EditableText>(field).focusNode.hasPrimaryFocus,
        isTrue,
        reason: 'word $n',
      );
      await tester.enterText(field, words[n - 1]);
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleDesk(tester);
    }
    expect(find.text('Export'), findsWidgets);
  });

  desk('Esc leaves the backup from any step', (tester) async {
    final router = await pumpDesk(
      tester,
      overrides: signersWith(changes: [changeBackup]),
      path: _change,
    );
    await press(tester, 'Back up now');
    expect(find.textContaining('can\'t show them again'), findsNothing);
    await press(tester, 'I saved them');
    await press(tester, 'Show the words again');
    expect(where(router), '/export');
    await key(tester, LogicalKeyboardKey.escape);
    expect(where(router), _change);
  });

  desk('a linked computer sees every change and can decide none', (
    tester,
  ) async {
    const never = [
      'Approve the change',
      'Approve the new signer',
      'Compare safety words',
      'Back up now',
      'Ask to cancel the change',
      'Take back',
      'Show invite',
      'Switch to the new address',
      'Tell them',
      'Not now',
      'Decline',
      'Warn the others',
      'See the rest',
      'Add a signer',
      'Link a computer',
    ];
    for (final c in [
      changeInvited,
      changeWords,
      changeBackup,
      changeApprove,
      changeMoving,
      changeMoved,
      changeLapsed,
      changeLeft,
    ]) {
      for (final path in [_change, '/signers']) {
        await pumpDesk(
          tester,
          overrides: signersWith(
            vault: LinkedVaultState(),
            changes: [watched(c)],
          ),
          path: path,
        );
        for (final label in never) {
          expect(find.text(label), findsNothing, reason: '$path $label');
        }
      }
    }
  });

  desk('Decline takes the place of Not now, beside Warn the others', (
    tester,
  ) async {
    for (final c in [changeApprove, changeBackup]) {
      await pumpDesk(
        tester,
        overrides: signersWith(changes: [c]),
        path: _change,
      );
      expect(find.text('Not now'), findsNothing);
      final decline = tester.getCenter(find.text('Decline'));
      final warn = tester.getCenter(find.text('Warn the others'));
      expect(decline.dx, lessThan(warn.dx));
    }
  });

  desk('a plan is proposed only once its last fact was in view', (
    tester,
  ) async {
    await pumpDesk(
      tester,
      size: const Size(940, 560),
      overrides: signersWith(preview: previewWith(waitSecs: twoDays)),
      path: '/signers/change?join=1',
    );
    expect(find.text('See the rest'), findsOneWidget);
    await press(tester, 'See the rest');
    expect(find.text('See the rest'), findsNothing);
    expect(find.text('Propose and invite'), findsOneWidget);
  });

  desk('a linked computer stops asking once the phone declined', (
    tester,
  ) async {
    await pumpDesk(
      tester,
      overrides: signersWith(
        vault: LinkedVaultState(),
        changes: [
          watched(
            change(
              'c1',
              proposer: maya,
              action: MemberChangeAction.approve,
              ready: [me, maya],
              approvals: [maya],
              declined: [me],
            ),
          ),
        ],
      ),
      path: _change,
    );
    expect(find.text('You declined'), findsOneWidget);
    expect(find.textContaining('on your phone'), findsNothing);
  });

  desk('a linked computer says what to do on the phone', (tester) async {
    for (final (c, line) in [
      (changeInvited, 'Invite and compare words on your phone'),
      (changeWords, 'Compare words on your phone'),
      (changeBackup, 'Back up on your phone'),
      (changeApprove, 'Approve on your phone'),
      (inTheWay, null),
      (changeMoving, 'Cancel on your phone'),
      (changeMoved, kFinishOnPhone),
      (changeLeft, null),
    ]) {
      await pumpDesk(
        tester,
        overrides: signersWith(
          vault: LinkedVaultState(),
          changes: [watched(c)],
        ),
        path: _change,
      );
      final said = find.textContaining('on your phone');
      expect(said, line == null ? findsNothing : findsOneWidget);
      if (line != null) expect(find.text(line), findsOneWidget);
      expect(find.textContaining('Safety words show here'), findsNothing);
      if (c == changeInvited || c == changeWords) {
        expect(tester.widget<DeskSteps>(find.byType(DeskSteps)).current, -1);
      }
    }
  });

  desk('one instruction per state while the vault moves', (tester) async {
    ZafeError fails(ZafeErrorKind kind) =>
        ZafeError(kind: kind, message: '', endpoint: ZafeEndpoint.none);
    for (final (kind, says, action) in [
      (ZafeErrorKind.linkedVaultPhoneFirst, kFinishOnPhone, null),
      (
        ZafeErrorKind.linkedVaultChanged,
        'The vault has a new address',
        kSwitchLabel,
      ),
      (ZafeErrorKind.linkedVaultMoved, 'This vault moved servers', 'Follow'),
    ]) {
      for (final path in ['/receive', _change]) {
        final isServer = kind == ZafeErrorKind.linkedVaultMoved;
        if (isServer && path == _change) continue;
        await pumpDesk(
          tester,
          overrides: signersWith(
            vault: LinkedVaultState(),
            changes: [if (!isServer) watched(changeMoved)],
            relayError: fails(kind),
            noAddress: fails(kind),
          ),
          path: path,
        );
        final where = '$path $kind';
        expect(find.textContaining(says), findsWidgets, reason: where);
        expect(
          find.byType(DeskNotice),
          path == '/receive' ? findsNothing : findsOneWidget,
          reason: where,
        );
        for (final label in [kSwitchLabel, 'Follow']) {
          expect(
            find.text(label),
            label == action ? findsOneWidget : findsNothing,
            reason: '$where $label',
          );
        }
        if (action != null) {
          expect(find.text(kFinishOnPhone), findsNothing, reason: where);
        }
        expect(find.text('Try again'), findsNothing, reason: where);
      }
    }
  });

  desk('a computer linked to a signer who left never says they can pay', (
    tester,
  ) async {
    for (final path in [_change, '/home', '/receive']) {
      await pumpDesk(
        tester,
        overrides: signersWith(
          vault: LinkedVaultState(),
          changes: [watched(changeLeft)],
        ),
        path: path,
      );
      expect(find.textContaining('pay again'), findsNothing, reason: path);
      expect(find.textContaining('no longer a signer'), findsOneWidget);
      expect(find.text('Remove from this computer'), findsNothing);
      expect(find.textContaining('shows here in a few'), findsNothing);
    }
  });

  desk('an address nobody can move money from says so', (tester) async {
    await pumpDesk(
      tester,
      overrides: signersWith(changes: [strandsMoving]),
      path: '/receive',
    );
    expect(find.textContaining('nobody can move money'), findsOneWidget);
  });

  desk('an address being replaced is not handed out', (tester) async {
    for (final c in [changeMoving, movedSoon, changeMoved, changeLeft]) {
      await pumpDesk(
        tester,
        overrides: signersWith(changes: [c]),
        path: '/receive',
      );
      expect(find.text('Request an amount'), findsNothing);
      expect(find.byType(PrettyQrView), findsNothing);
      expect(find.text('Copy vault address'), findsNothing);
    }
    expect(find.textContaining('for the new address'), findsOneWidget);
  });

  desk('a newcomer gets no address before they are a signer', (tester) async {
    await pumpDesk(
      tester,
      overrides: signersWith(
        vault: JoinedVaultState(total: 0),
        inEffect: false,
      ),
      path: '/receive',
    );
    expect(find.text('You\'re not a signer yet'), findsOneWidget);
    expect(find.text('Copy vault address'), findsNothing);
  });

  desk('Activity shows what waits, then what happened since the last look', (
    tester,
  ) async {
    List<Override> busy() => signersWith(
      items: [...fourPayments, ...sentTwo],
      changes: [changeWords],
      before: sentBeforeTheChange,
    );
    final id = FakeVaultState().activeId!;
    final first = busy();
    keptPreferences({
      lastLookKey(id): DateTime(2026, 12, 16, 18, 30).toIso8601String(),
    });
    await pumpDesk(tester, overrides: first, path: '/activity');
    expect(find.text('In progress'), findsOneWidget);
    expect(find.textContaining('Since you looked'), findsOneWidget);
    expect(find.text('Before a signer change'), findsWidgets);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(lastLookKey(id)), now.toIso8601String());
    await press(tester, 'Needs you');
    expect(find.text('In progress'), findsNothing);
    expect(find.text('Sent'), findsOneWidget);
    expect(find.textContaining('A new signer replaces Ravi'), findsOneWidget);
  });

  desk('one move of the vault is one line, however many payments it took', (
    tester,
  ) async {
    rust.PastPayment moving(String id, DateTime asked, {int day = 21}) =>
        rust.PastPayment(
          kind: rust.PastKind.movedToNewSigners,
          feeZat: BigInt.from(20000),
          proposal: pay(
            id,
            payments: const [],
            approvals: [maya, me],
            stage: rust.ProposalStage.sent,
            asked: asked,
            settled: DateTime(2026, 12, day, 9, 12),
          ),
        );
    final unknown = DateTime.fromMillisecondsSinceEpoch(0);
    final before = rust.SentBefore(
      payments: [
        for (final id in ['a', 'b', 'c']) moving(id, DateTime(2026, 12, 19)),
        moving('d', DateTime(2026, 12, 20)),
        for (final id in ['e', 'f']) moving(id, unknown, day: 11),
        moving('g', unknown, day: 10),
      ],
      unlogged: const [],
    );
    for (final (path, lines) in [('/activity', 4), ('/home', 3)]) {
      await pumpDesk(
        tester,
        overrides: signersWith(before: before),
        path: path,
        size: const Size(1280, 900),
      );
      expect(
        find.textContaining('Moved to a new address'),
        findsNWidgets(lines),
        reason: path,
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  desk('while the vault moves, Home doesn\'t blame payments for held money', (
    tester,
  ) async {
    for (final (changes, says) in [
      (const <Never>[], findsOneWidget),
      ([changeMoving], findsNothing),
    ]) {
      await pumpDesk(
        tester,
        overrides: signersWith(
          changes: changes,
          vault: FakeVaultState(held: 142.3748),
        ),
        path: '/home',
      );
      expect(find.textContaining('What\'s left over comes back'), says);
      await tester.pumpWidget(const SizedBox());
    }
  });

  desk('a payment nobody approved is marked in Activity', (tester) async {
    final router = await pumpDesk(
      tester,
      overrides: signersWith(
        before: rust.SentBefore(
          payments: const [],
          unlogged: sentBeforeTheChange.unlogged,
        ),
      ),
      path: '/activity',
    );
    await press(tester, 'Sent without approval');
    expect(where(router), isNot('/activity'));
  });

  for (final (what, change, columns) in [('six', changeWords, 3)]) {
    desk('$what safety words are all in view, in even rows', (tester) async {
      await pumpDesk(
        tester,
        overrides: signersWith(changes: [change]),
        path: _words,
      );
      final all = change.joiners.single.words!.split(' ');
      expect({
        for (final word in all)
          tester.getSize(
            find
                .ancestor(of: find.text(word), matching: find.byType(Container))
                .first,
          ),
      }, hasLength(1));
      expect({
        for (final word in all) tester.getCenter(find.text(word)).dx.round(),
      }, hasLength(columns));
      expect(find.text('See the rest'), findsNothing);
      expect(
        find.text('We read them out. They match.').hitTestable(),
        findsOneWidget,
      );
    });
  }

  desk('a busy server is said on the change and in Status', (tester) async {
    await pumpDesk(
      tester,
      overrides: signersWith(
        changes: [changeApprove],
        relayError: relayBusyError,
      ),
      path: _change,
    );
    expect(find.text('The server is busy'), findsOneWidget);
    expect(find.text('A new signer replaces Ravi'), findsOneWidget);
    await pumpDesk(
      tester,
      overrides: signersWith(relayError: relayBusyError),
      path: '/status',
    );
    expect(find.text('Answering'), findsNothing);
    expect(find.text('Server busy'), findsWidgets);
  });

  desk('what Activity leaves out opens, scrolls and closes by keyboard', (
    tester,
  ) async {
    await pumpDesk(
      tester,
      overrides: signersWith(aside: manyAside),
      path: '/activity',
    );
    await press(tester, '300 transactions aren\'t shown');
    expect(find.text('Not shown').hitTestable(), findsOneWidget);
    expect(find.text('And 280 older.').hitTestable(), findsNothing);
    for (var i = 0; i < 6; i++) {
      await key(tester, LogicalKeyboardKey.pageDown);
    }
    expect(find.text('And 280 older.').hitTestable(), findsOneWidget);
    expect(find.text('Not shown').hitTestable(), findsOneWidget);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.text('Not shown'), findsNothing);
  });
}
