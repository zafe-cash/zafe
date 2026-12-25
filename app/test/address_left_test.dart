import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/features/payments/payment_widgets.dart';
import 'package:zafe/src/features/receive/address_left_alert.dart';
import 'package:zafe/src/features/receive/receive_screen.dart';
import 'package:zafe/src/features/receive/replaced_address.dart'
    show kShowOldAddress;
import 'package:zafe/src/providers/vault_address_provider.dart';
import 'package:zafe/src/rust/api/members.dart' show MemberChangeStage;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/fakes.dart';

Future<void> _open(
  WidgetTester tester, {
  bool isMoving = false,
  bool isListed = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  await pumpRoute(
    tester,
    location: '/receive',
    routes: {
      '/receive': (_) => const ReceiveScreen(),
      '/unapproved': (_) => const Text('SPENT WITHOUT THIS PHONE'),
    },
    size: const Size(360, 1400),
    overrides: [
      ...vaultOverrides(items: const [], calls: [], changes: false),
      ...homeOverrides(
        unapproved: [
          if (isListed)
            rust.UnapprovedSpendDetail(
              txid: 'left',
              minedHeight: 9,
              leftZat: BigInt.zero,
              blockTimeSecs: 0,
              payees: const [],
              hasHiddenPayees: false,
            ),
        ],
      ),
      ...changeOverrides(
        changes: [if (isMoving) change('c1', stage: MemberChangeStage.waiting)],
      ),
      vaultAddressProvider.overrideWithBuild(
        (_, _) => const AsyncData('t3XyVaultAddr9QmZkLw4TnB7cRf2HsD8pEu'),
      ),
    ],
  );
  await settleTaps(tester);
}

void main() {
  setUpAll(mockBridge);
  tearDown(() => FakeApi.addressLeft = null);

  testWidgets('an address in use is offered without a warning', (tester) async {
    await _open(tester);
    expect(find.byType(AlertCard), findsNothing);
    expect(find.byType(PrettyQrView), findsOneWidget);
  });

  testWidgets(
    'an address the money left isn\'t offered as if nothing happened',
    (tester) async {
      FakeApi.addressLeft = 'left';
      await _open(tester);
      expect(find.text(kAddressLeft), findsOneWidget);
      expect(find.text(kAddressLeftBody), findsOneWidget);
      expect(find.byType(PrettyQrView), findsNothing);
      expect(find.textContaining('Copy'), findsNothing);
      expect(find.textContaining('Share'), findsNothing);
      expect(find.text(kShowOldAddress), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await _open(tester, isListed: true);
      expect(find.text(kShowOldAddress), findsNothing);
      await tester.tap(find.text(kAddressLeft));
      await settleTaps(tester);
      expect(find.text('SPENT WITHOUT THIS PHONE'), findsOneWidget);
    },
  );

  testWidgets('a change this phone knows explains itself instead', (
    tester,
  ) async {
    FakeApi.addressLeft = 'left';
    await _open(tester, isMoving: true);
    expect(find.byType(AlertCard), findsOneWidget);
    expect(find.text('This address is being replaced'), findsOneWidget);
  });
}
