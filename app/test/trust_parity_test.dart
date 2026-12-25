import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/widgets/action_button.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/desktop/desktop_kit.dart';
import 'package:zafe/src/features/home/home_model.dart' show kReceiveFirst;
import 'package:zafe/src/features/home/server_trust.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/desk_states.dart';
import 'support/desktop.dart';
import 'support/fakes.dart';
import 'support/payments.dart';

final _hides = rust.ContactInfo(
  readAt: secs(now),
  others: const [rust.HeardFrom(signer: maya, knowsOtherEntries: true)],
);

final _refused = reviewRefused(
  rust.RefusalReason.cantJudge,
  detail: rust.RefusalDetail.clock,
);

typedef _Trust = ({rust.HeightCheck check, bool hides});

const _states = <String, _Trust>{
  'all well': (check: rust.HeightCheck.fits, hides: false),
  'behind': (check: rust.HeightCheck.behind, hides: false),
  'too far ahead': (check: rust.HeightCheck.ahead, hides: false),
  'times differ': (check: rust.HeightCheck.wrongTime, hides: false),
  'server hides': (check: rust.HeightCheck.fits, hides: true),
  'both': (check: rust.HeightCheck.ahead, hides: true),
};

const _asks = [
  '/proposal/a',
  '/signers/change/c1',
  '/spending-policy/change/p1',
];

const _signalLabels = ['Paused', 'Don\'t approve', kBehind];

typedef _Seen = ({
  List<String> labels,
  bool paused,
  bool hides,
  bool cantCheck,
  bool behind,
  bool? canApprove,
  bool approveLeads,
  bool? canPay,
});

bool _isPaused(_Trust trust) =>
    trust.check == rust.HeightCheck.ahead ||
    trust.check == rust.HeightCheck.wrongTime;

bool _says(String text) => find.textContaining(text).evaluate().isNotEmpty;

Future<_Seen> _look(
  WidgetTester tester,
  String path,
  _Trust trust, {
  required bool onComputer,
}) async {
  if (onComputer) onLinux();
  try {
    await pumpDesk(
      tester,
      path: path,
      size: const Size(1200, 2600),
      overrides: deskWith(
        items: [asked],
        changes: [changeApprove],
        policy: policyNow(changes: [limitChange('p1', policy: policyOf(200))]),
        serverClock: serverClock(trust.check),
        contact: trust.hides ? _hides : null,
        review: _isPaused(trust) ? _refused : null,
      ),
    );
    final approve = onComputer
        ? find.byWidgetPredicate(
            (w) => w is DeskActionButton && w.label.startsWith('Approve'),
          )
        : find.byWidgetPredicate(
            (w) => w is ActionButton && w.label.startsWith('Approve'),
          );
    final button = approve.evaluate().isEmpty
        ? null
        : tester.widget(approve.first);
    final pay = find.byWidgetPredicate(
      (w) => switch (w) {
        AppButton(child: Text(data: 'New payment')) => true,
        DeskActionButton w => w.label == 'New payment',
        DeskButton w => w.label == 'New payment',
        _ => false,
      },
    );
    return (
      canPay: path != '/home'
          ? null
          : pay.evaluate().isNotEmpty &&
                switch (tester.widget(pay.first)) {
                  AppButton b => b.onPressed != null,
                  DeskActionButton b => b.enabled,
                  DeskButton b => b.onPressed != null,
                  _ => false,
                },
      labels: [
        if (path == '/home')
          for (final label in _signalLabels)
            if (find.text(label).evaluate().isNotEmpty) label,
      ],
      paused: _says(kPaused),
      hides: _says(kMayHide),
      cantCheck: _says('can\'t check it now'),
      behind: _says(kBehind),
      canApprove: switch (button) {
        ActionButton b => b.enabled,
        DeskActionButton b => b.enabled,
        _ => null,
      },
      approveLeads: switch (button) {
        ActionButton b => b.variant.name == 'primary',
        DeskActionButton b => b.kind == DeskButtonKind.primary,
        _ => false,
      },
    );
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    offLinux();
  }
}

void main() {
  setUpAll(() {
    mockBridge();
    emptyPreferences();
  });

  for (final MapEntry(key: name, value: trust) in _states.entries) {
    testWidgets('$name: the computer warns and holds back like the phone', (
      tester,
    ) async {
      for (final path in ['/home', '/status', ..._asks]) {
        final phone = await _look(tester, path, trust, onComputer: false);
        final computer = await _look(tester, path, trust, onComputer: true);
        expect('$computer', '$phone', reason: '$name at $path');
        if (path == '/home') {
          expect(phone.canPay, !_isPaused(trust), reason: name);
        }
        if (_asks.contains(path)) {
          expect(phone.canApprove, !_isPaused(trust), reason: '$name $path');
          expect(phone.hides, trust.hides, reason: '$name $path');
          expect(
            phone.paused || phone.cantCheck,
            _isPaused(trust),
            reason: '$name $path',
          );
          if (trust.hides) expect(phone.approveLeads, isFalse, reason: path);
        }
      }
    });
  }

  testWidgets('a linked computer warns too', (tester) async {
    for (final trust in [_states['times differ']!, _states['server hides']!]) {
      onLinux();
      await pumpDesk(
        tester,
        overrides: deskWith(
          vault: LinkedVaultState(),
          serverClock: serverClock(trust.check),
          contact: trust.hides ? _hides : null,
        ),
      );
      expect(
        _says(trust.hides ? kMayHide : 'The times don\'t match'),
        isTrue,
        reason: '$trust',
      );
      expect(_says(kPaused), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      offLinux();
    }
  });

  testWidgets('no way to a new payment while paying is paused', (tester) async {
    onLinux();
    for (final paused in [true, false]) {
      final router = await pumpDesk(
        tester,
        path: '/activity',
        overrides: deskWith(
          items: sentTwo,
          serverClock: serverClock(
            paused ? rust.HeightCheck.ahead : rust.HeightCheck.fits,
          ),
        ),
      );
      expect(find.text('New payment'), paused ? findsNothing : findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settleDesk(tester);
      expect(router.state.uri.path, paused ? '/activity' : '/send');
      await tester.pumpWidget(const SizedBox.shrink());
    }
    offLinux();
  });

  testWidgets('only a new vault is asked for its first money', (tester) async {
    for (final onComputer in [false, true]) {
      if (onComputer) onLinux();
      for (final joined in [false, true]) {
        await pumpDesk(
          tester,
          size: const Size(1200, 2600),
          overrides: deskWith(
            vault: joined
                ? JoinedVaultState(total: 0)
                : FakeVaultState(total: 0),
          ),
        );
        expect(_says(kReceiveFirst), !joined, reason: '$onComputer');
        if (joined) expect(_says('Receive funds first'), isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
      }
      if (onComputer) offLinux();
    }
  });
}
