import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/widgets/action_button.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/desktop/desktop_kit.dart';
import 'package:zafe/src/features/home/home_model.dart'
    show backUpBody, kReceiveFirst;
import 'package:zafe/src/core/formatting/chain_day.dart' show momentOf;
import 'package:zafe/src/core/errors/sync_failure.dart' show kReadingHistory;
import 'package:zafe/src/features/home/reading_line.dart';
import 'package:zafe/src/features/home/server_trust.dart';
import 'package:zafe/src/features/home/sync_status_screen.dart'
    show kNotFullyChecked;
import 'package:zafe/src/features/payments/payment_widgets.dart'
    show LookalikeEnds;
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/members.dart'
    show MemberChangeAction, MemberChangeStage, RoomCrowd;
import 'package:zafe/src/rust/api/payees.dart' show PayeeStanding;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/desk_change.dart';
import 'support/desk_states.dart';
import 'support/desktop.dart';
import 'support/fakes.dart';
import 'support/payees.dart';
import 'support/payments.dart';

final _hides = rust.ContactInfo(
  readAt: secs(now),
  others: const [rust.HeardFrom(signer: maya, knowsOtherEntries: true)],
);

final _refused = reviewRefused(
  rust.RefusalReason.cantJudge,
  detail: rust.RefusalDetail.clock,
);

const _damaged = ZafeError(
  kind: ZafeErrorKind.logCopyInvalid,
  message: 'copy',
  endpoint: ZafeEndpoint.relay,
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
        final pausedFirst = path == '/status' && _isPaused(trust);
        expect(
          computer.hides,
          trust.hides && !pausedFirst,
          reason: '$name at $path',
        );
        if (path == '/home') {
          expect(phone.canPay, !_isPaused(trust), reason: name);
        }
        if (_asks.contains(path)) {
          expect(phone.canApprove, !_isPaused(trust), reason: '$name $path');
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

  for (final onComputer in [false, true]) {
    final where = onComputer ? 'computer' : 'phone';
    testWidgets('$where: money that left is judged only from a read history', (
      tester,
    ) async {
      for (final isRead in [true, false]) {
        for (final path in ['/home', '/receive', '/unapproved']) {
          if (onComputer) onLinux();
          await pumpDesk(
            tester,
            path: path,
            size: const Size(1200, 2600),
            overrides: signersWith(
              left: [spent('x')],
              relayError: isRead ? null : Exception('server away'),
            ),
          );
          final why = '$path read: $isRead';
          expect(_says('without approval'), isRead, reason: why);
          expect(_says('left the vault'), !isRead, reason: why);
          expect(find.text('Open Status').evaluate().isNotEmpty, switch (path) {
            '/unapproved' => !isRead,
            _ => anything,
          }, reason: why);
          await tester.pumpWidget(const SizedBox.shrink());
          offLinux();
        }
      }
    });

    testWidgets('$where: a payment the keys didn\'t sign blames the server', (
      tester,
    ) async {
      for (final path in ['/home', '/status']) {
        if (onComputer) onLinux();
        await pumpDesk(
          tester,
          path: path,
          size: const Size(1200, 2600),
          overrides: deskWith(
            unproven: [unproven(rust.UnprovenReason.notSignedByTheVault)],
          ),
        );
        expect(_says('The Zcash server may be wrong'), isTrue, reason: path);
        expect(_says('keys didn\'t sign'), isTrue, reason: path);
        expect(_says('without approval'), isFalse, reason: path);
        if (path == '/home') {
          expect(find.text(kCheckServer), findsOneWidget);
          expect(find.text('Synced'), findsNothing);
        }
        expect(
          find.text('Pick another Zcash server').evaluate().isNotEmpty,
          path == '/status',
          reason: path,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        offLinux();
      }
    });

    testWidgets('$where: an invite many people opened says so', (tester) async {
      if (onComputer) onLinux();
      await pumpDesk(
        tester,
        path: '/signers/change/c1',
        size: const Size(1200, 2600),
        overrides: deskWith(
          changes: [
            change(
              'c1',
              proposer: maya,
              stage: MemberChangeStage.waitingForJoiners,
              action: MemberChangeAction.compareWords,
              joiners: [joiner()],
              crowd: RoomCrowd.unusual,
            ),
          ],
        ),
      );
      expect(_says('Many people opened this invite'), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      offLinux();
    });

    testWidgets('$where: a missing backup over a damaged history says how', (
      tester,
    ) async {
      for (final error in [_damaged, null]) {
        if (onComputer) onLinux();
        await pumpDesk(
          tester,
          size: const Size(1200, 2600),
          overrides: deskWith(isBackedUp: false, relayError: error),
        );
        expect(_says(backUpBody(error)), isTrue, reason: '$error');
        await tester.pumpWidget(const SizedBox.shrink());
        offLinux();
      }
    });
  }

  for (final onComputer in [false, true]) {
    final where = onComputer ? 'computer' : 'phone';
    testWidgets('$where: proposing a limit warns like approving one', (
      tester,
    ) async {
      for (final MapEntry(key: name, value: trust) in _states.entries) {
        if (onComputer) onLinux();
        await pumpDesk(
          tester,
          path: '/spending-policy/edit',
          size: const Size(1200, 2600),
          overrides: deskWith(
            policy: policyNow(),
            serverClock: serverClock(trust.check),
            contact: trust.hides ? _hides : null,
          ),
        );
        expect(_says(kMayHide), trust.hides, reason: name);
        expect(_says(kPaused), _isPaused(trust), reason: name);
        expect(_says('Propose and approve anyway'), trust.hides, reason: name);
        await tester.pumpWidget(const SizedBox.shrink());
        offLinux();
      }
    });

    testWidgets('$where: how far it has read is one line, with a way out', (
      tester,
    ) async {
      for (final reading in [null, (readTo: 3543000, height: 3543405)]) {
        for (final path in ['/home', '/status', ..._asks.take(2)]) {
          if (onComputer) onLinux();
          await pumpDesk(
            tester,
            path: path,
            size: const Size(1200, 2600),
            overrides: [
              ...deskWith(
                items: [asked],
                changes: [changeApprove],
                serverClock: reading == null
                    ? null
                    : readUntil(reading.readTo, reading.height),
              ),
            ],
          );
          final isOn = reading != null;
          expect(
            _says('Read up to block 3543000 of 3543405.'),
            isOn,
            reason: path,
          );
          if (path == '/home') {
            expect(_says(kReadingHistory), isOn);
            expect(_says('Synced'), !isOn);
          }
          expect(
            _says(kPickZcashServer),
            isOn && const ['/status', '/signers/change/c1'].contains(path),
            reason: path,
          );
          await tester.pumpWidget(const SizedBox.shrink());
          offLinux();
        }
      }
    });
  }

  for (final onComputer in [false, true]) {
    testWidgets(
      '${onComputer ? 'computer' : 'phone'}: a full check that does not end is said',
      (tester) async {
        for (final path in ['/home', '/status', _asks.first]) {
          if (onComputer) onLinux();
          await pumpDesk(
            tester,
            path: path,
            size: const Size(1200, 2600),
            overrides: deskWith(
              items: [asked],
              changes: [changeApprove],
              serverClock: readUntil(
                3543405,
                3543405,
                lastFullCheck: DateTime(2026, 12, 18, 9, 5),
              ),
            ),
          );
          final isStatus = path == '/status';
          expect(
            _says(
              'last checked in full ${momentOf(DateTime(2026, 12, 18, 9, 5))}',
            ),
            isTrue,
          );
          expect(_says(kNotFullyChecked), isStatus, reason: path);
          expect(_says(kReadingHistory), isFalse, reason: path);
          if (isStatus) expect(_says(kPickZcashServer), isTrue);
          await tester.pumpWidget(const SizedBox.shrink());
          offLinux();
        }
      },
    );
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

  testWidgets('a computer offers Approve once the message was on screen', (
    tester,
  ) async {
    onLinux();
    await pumpDesk(
      tester,
      path: '/proposal/a',
      size: const Size(940, 560),
      overrides: deskWith(
        items: [pay('a', memo: List.filled(3, longMessage).join(' '))],
      ),
    );
    final message = find.textContaining('Grant for the spring audit');
    final view = tester.getRect(
      find.ancestor(of: message, matching: find.byType(Scrollable)).first,
    );
    expect(tester.getRect(message).bottom, greaterThan(view.bottom));
    expect(find.text('Approve'), findsNothing);
    var taps = 0;
    while (find.text('Approve').evaluate().isEmpty && taps++ < 20) {
      await tester.tap(find.text('See the rest'));
      await settleDesk(tester);
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text('Approve'), findsOneWidget);
    expect(tester.getRect(message).top, lessThan(view.bottom));
    await tester.pumpWidget(const SizedBox.shrink());
    offLinux();
  });

  for (final (name, path, items) in [
    (
      'a request',
      '/proposal/ask',
      [
        _to('ask', [poisoned]),
      ],
    ),
    (
      'a request to many',
      '/proposal/ask',
      [
        _to('ask', [fullAddress, poisoned]),
      ],
    ),
    (
      'my open payment',
      '/proposal/ask',
      [
        _to('ask', [poisoned], author: me),
      ],
    ),
    (
      'a waiting payment',
      '/proposal/ask',
      [
        _to('ask', [poisoned], stage: rust.ProposalStage.waiting),
      ],
    ),
    ('a new payment', '/send', <rust.ProposalInfo>[]),
  ]) {
    testWidgets('$name to a lookalike address warns on every device', (
      tester,
    ) async {
      addTearDown(FakeApi.checks.clear);
      for (final known in [
        booked(fullAddress),
        booked(fullAddress, standing: PayeeStanding.ours),
        booked(fullAddress, standing: PayeeStanding.askedFor, payment: 'old'),
      ]) {
        FakeApi.checks[poisoned] = looksLike(
          poisoned,
          fullAddress,
          known: known,
        );
        final phone = await _lookalikes(tester, path, items);
        onLinux();
        final computer = await _lookalikes(tester, path, items);
        final linked = await _lookalikes(tester, path, items, isLinked: true);
        offLinux();
        expect(phone, hasLength(1), reason: '${known.standing}');
        expect(computer, phone, reason: '${known.standing}');
        if (path == '/send') expect(linked, phone);
        expect(linked, hasLength(1));
      }
    });
  }
}

rust.ProposalInfo _to(
  String id,
  List<String> addresses, {
  String author = maya,
  rust.ProposalStage stage = rust.ProposalStage.open,
}) => pay(
  id,
  author: author,
  stage: stage,
  approvals: stage == rust.ProposalStage.waiting ? [maya, me] : [author],
  payments: [
    for (final address in addresses)
      rust.PaymentInfo(address: address, amountZat: zat(5), memo: ''),
  ],
);

Future<List<(String, String, String, String)>> _lookalikes(
  WidgetTester tester,
  String path,
  List<rust.ProposalInfo> items, {
  bool isLinked = false,
}) async {
  await pumpDesk(
    tester,
    path: path,
    size: const Size(1200, 2600),
    overrides: deskWith(
      items: items,
      vault: isLinked ? LinkedVaultState() : null,
    ),
  );
  if (path == '/send') {
    await tester.enterText(find.byType(EditableText).first, poisoned);
    await settleDesk(tester);
  }
  final shown = [
    for (final card in tester.widgetList<LookalikeEnds>(
      find.byType(LookalikeEnds),
    ))
      (
        card.warning.title,
        card.warning.body,
        card.warning.knownLabel,
        card.warning.thisLabel,
      ),
  ];
  for (final (title, body, _, _) in shown) {
    expect(_says(title), isTrue);
    expect(_says(body), isTrue);
  }
  await tester.pumpWidget(const SizedBox.shrink());
  return shown;
}
