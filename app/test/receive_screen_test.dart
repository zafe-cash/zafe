import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/features/home/unapproved_spend.dart';
import 'package:zafe/src/features/receive/receive_screen.dart';
import 'package:zafe/src/providers/member_changes_provider.dart'
    show PastChange;
import 'package:zafe/src/features/signers/change_model.dart';
import 'package:zafe/src/providers/vault_address_provider.dart';
import 'package:zafe/src/rust/api/members.dart' as rust;
import 'package:zafe/src/rust/api/vault_ops.dart' show UnapprovedSpendDetail;

import '../tool/screens/ui3_kit.dart' show loadFonts;
import 'support/fakes.dart';
import 'support/payments.dart';

class _Address extends VaultAddressNotifier {
  @override
  AsyncValue<String?> build() => const AsyncData(fullAddress);
}

void main() {
  setUpAll(mockBridge);

  Future<List<String>> open(
    WidgetTester tester,
    rust.MemberChangeStage stage, {
    bool canFollow = false,
    rust.MemberChangeAction action = rust.MemberChangeAction.nothing,
    List<UnapprovedSpendDetail> spends = const [],
    bool changing = true,
  }) async {
    await tester.runAsync(loadFonts);
    final calls = <String>[];
    await pumpRoute(
      tester,
      location: '/receive',
      size: const Size(390, 780),
      routes: {
        '/receive': (_) => const ReceiveScreen(),
        '/signers/change/:id': (_) => const Text('CHANGE ROUTE'),
        '/unapproved': (_) => const Text('MONEY LEFT ROUTE'),
      },
      overrides: [
        ...vaultOverrides(items: const [], calls: calls, changes: false),
        ...changeOverrides(
          changes: [
            if (changing)
              change('c1', stage: stage, canFollow: canFollow, action: action),
          ],
          calls: calls,
        ),
        ...seatOverrides(),
        ...homeOverrides(unapproved: spends),
        vaultAddressProvider.overrideWith(_Address.new),
      ],
    );
    await settleTaps(tester);
    return calls;
  }

  testWidgets('after the move it says so and leads to the new address', (
    tester,
  ) async {
    final calls = await open(
      tester,
      rust.MemberChangeStage.done,
      canFollow: true,
    );
    final shown = shownText(tester);
    expect(shown, contains('This is the old address'));
    expect(shown, contains('The vault has moved.'));
    expect(shown, isNot(contains('Signers are changing')));
    await tester.tap(find.text(kSwitchLabel));
    await settleTaps(tester);
    expect(calls, ['unlock', 'follow']);
  });

  testWidgets('someone who left is told to ask for the new address', (
    tester,
  ) async {
    await open(
      tester,
      rust.MemberChangeStage.done,
      action: rust.MemberChangeAction.left,
    );
    final shown = shownText(tester);
    expect(shown, contains('Ask its signers for the new address.'));
    expect(find.text(kSwitchLabel), findsNothing);
  });

  testWidgets('after money left without approval it warns first', (
    tester,
  ) async {
    await open(
      tester,
      rust.MemberChangeStage.open,
      changing: false,
      spends: [spent('9f' * 32)],
    );
    await tester.tap(find.text('Don\'t receive here'));
    await settleTaps(tester);
    expect(find.text('MONEY LEFT ROUTE'), findsOneWidget);
  });

  test('money that left before the last switch warns differently', () {
    final switched = PastChange(at: DateTime(2026, 12, 10), text: 'x');
    UnapprovedSpendDetail left(int day) => spent(
      '9f' * 32,
      blockTimeSecs: DateTime(2026, 12, day).millisecondsSinceEpoch ~/ 1000,
    );
    expect(sameKeysStill([left(5)], [switched]), isFalse);
    expect(sameKeysStill([left(12)], [switched]), isTrue);
    expect(sameKeysStill([left(5), left(12)], [switched]), isTrue);
    expect(sameKeysStill([left(5)], const []), isTrue);
    expect(sameKeysStill([spent('9f' * 32)], [switched]), isTrue);
    expect(sameKeysStill(const [], const []), isFalse);
  });

  testWidgets('before the switch opens, no button that can\'t work', (
    tester,
  ) async {
    await open(tester, rust.MemberChangeStage.done);
    expect(shownText(tester), contains('in a few minutes'));
    expect(find.text(kSwitchLabel), findsNothing);
  });

  testWidgets('with the warning both buttons are whole on a phone', (
    tester,
  ) async {
    await open(tester, rust.MemberChangeStage.waiting);
    expect(shownText(tester), contains('This address is being replaced'));
    for (final label in ['Share vault address', 'Copy vault address']) {
      expect(tester.getRect(find.text(label)).bottom, lessThan(764));
    }
  });
}
