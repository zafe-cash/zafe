import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show TextField;
import 'package:zafe/src/features/settings/settings_screen.dart'
    show DeskSwitch;
import 'package:zafe/src/features/onboarding/create_vault_screen.dart';
import 'package:zafe/src/features/onboarding/join_vault_screen.dart';
import 'package:zafe/src/features/payments/payment_widgets.dart'
    show kPublicVaultNote;
import 'package:zafe/src/rust/api/vault.dart' show SpendingPolicy;

import 'support/desktop.dart';
import 'support/fakes.dart';
import 'support/payments.dart';

void main() {
  setUpAll(mockBridge);

  testWidgets('a new vault on the computer can start with a limit', (
    tester,
  ) async {
    onLinux();
    final created = <SpendingPolicy?>[];
    await pumpRoute(
      tester,
      location: '/create',
      size: const Size(1200, 1600),
      routes: {
        '/create': (_) => const CreateVaultScreen(),
        '/setup': (_) => const Text('SETUP ROUTE'),
      },
      overrides: vaultOverrides(items: const [], calls: [], created: created),
    );
    await settleDesk(tester);
    expect(find.text(kPublicVaultNote), findsOneWidget);
    expect(find.text('Spending limit'), findsOneWidget);
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).first)
          .focusNode
          .hasPrimaryFocus,
      isTrue,
    );
    expect(find.text('Over the limit, goes out after'), findsNothing);
    await tester.enterText(find.byType(TextField).first, 'Grants');
    await tester.tap(find.byType(DeskSwitch));
    await settleDesk(tester);
    expect(find.textContaining('Up to 50'), findsOneWidget);
    final limit = find.byType(TextField).last;
    await tester.enterText(limit, '');
    await settleDesk(tester);
    await tester.tap(find.text('Create vault'), warnIfMissed: false);
    await settleDesk(tester);
    expect(created, isEmpty);
    await tester.enterText(limit, '75');
    await settleDesk(tester);
    await tester.tap(find.text('4 days'));
    await settleDesk(tester);
    await tester.tap(find.text('Create vault'));
    await settleDesk(tester);
    expect(created.single!.limitZat, zat(75));
    expect(created.single!.delayDays, 3);
    offLinux();
  });

  testWidgets('joining on the computer shows the rule and who sees it', (
    tester,
  ) async {
    onLinux();
    await pumpRoute(
      tester,
      location: '/join',
      size: const Size(1200, 1600),
      routes: {
        '/join': (_) => const JoinVaultScreen(initialInvite: 'zafe-invite-abc'),
      },
      overrides: vaultOverrides(items: const [], calls: []),
    );
    await settleDesk(tester);
    expect(find.textContaining('Up to 50'), findsOneWidget);
    expect(find.text('Goes out when 2 of 3 approve.'), findsOneWidget);
    expect(find.text(kPublicVaultNote), findsOneWidget);
    offLinux();
  });
}
