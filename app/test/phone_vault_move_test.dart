import 'package:file_picker/file_picker.dart' show FilePickerPlatform;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/csv.dart' show NoPicker;
import 'support/desk_change.dart';
import 'support/desk_states.dart';
import 'support/desktop.dart';
import 'support/fakes.dart';
import 'support/payments.dart';

const _phone = Size(400, 1600);

void main() {
  setUpAll(mockBridge);

  testWidgets('on the phone too, one move of the vault is one line', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final before = rust.SentBefore(
      payments: [
        for (final id in ['a', 'b', 'c'])
          rust.PastPayment(
            kind: rust.PastKind.movedToNewSigners,
            feeZat: BigInt.from(20000),
            proposal: pay(
              id,
              payments: const [],
              approvals: [maya, me],
              stage: rust.ProposalStage.sent,
              asked: DateTime(2026, 12, 19),
              settled: DateTime(2026, 12, 21, 9, 12),
            ),
          ),
      ],
      unlogged: const [],
    );
    for (final path in ['/activity', '/home']) {
      await pumpDesk(
        tester,
        overrides: signersWith(before: before),
        path: path,
        size: _phone,
      );
      expect(
        find.textContaining('Moved to a new address'),
        findsOneWidget,
        reason: path,
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('while the vault moves, the phone doesn\'t blame payments for '
      'held money', (tester) async {
    addTearDown(tester.view.reset);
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
        size: _phone,
      );
      expect(find.textContaining('What\'s left over comes back'), says);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a recipients file that can\'t open says so on the phone', (
    tester,
  ) async {
    FilePickerPlatform.instance = NoPicker();
    addTearDown(tester.view.reset);
    await pumpDesk(
      tester,
      overrides: signersWith(),
      path: '/send',
      size: _phone,
    );
    await tester.tap(find.text('Import recipients from CSV'));
    await settleDesk(tester);
    expect(find.textContaining('Couldn\'t open the file'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
