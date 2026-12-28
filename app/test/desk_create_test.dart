import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show TextField;
import 'package:zafe/src/features/settings/settings_screen.dart'
    show DeskSwitch;
import 'package:zafe/src/features/onboarding/create_vault_screen.dart';
import 'package:zafe/src/features/onboarding/join_vault_screen.dart';
import 'package:zafe/src/features/payments/payment_widgets.dart'
    show kPublicVaultNote;
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/vault.dart' show SpendingPolicy;

import 'support/desktop.dart';
import 'support/fakes.dart';
import 'support/payments.dart';

class _Cancelled extends CreatePrefillNotifier {
  @override
  CreatePrefill build() => CreatePrefill(
    name: 'Grants committee',
    threshold: 3,
    members: 5,
    expiryDays: 7,
    policy: SpendingPolicy(limitZat: zat(1250.5), periodDays: 1, delayDays: 3),
  );
}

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

  testWidgets('Create vault stays in view however long the form gets', (
    tester,
  ) async {
    onLinux();
    for (final (size, scale) in const [
      (Size(1200, 780), 1.0),
      (smallDesk, 1.0),
      (smallDesk, 2.0),
    ]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpRoute(
        tester,
        location: '/create',
        size: size,
        routes: {
          '/create': (_) => const CreateVaultScreen(),
          '/setup': (_) => const Text('SETUP ROUTE'),
        },
        overrides: vaultOverrides(items: const [], calls: []),
      );
      await settleDesk(tester);
      final create = find.text('Create vault').hitTestable();
      expect(create, findsOneWidget, reason: '$size x$scale');
      await tester.ensureVisible(find.byType(DeskSwitch));
      await tester.tap(find.byType(DeskSwitch));
      await settleDesk(tester);
      expect(create, findsOneWidget, reason: '$size x$scale, limit on');
      expect(
        find.text('Limit').hitTestable(),
        findsOneWidget,
        reason: '$size x$scale, what the switch opened',
      );
      await tester.ensureVisible(find.text('More options'));
      await settleDesk(tester);
      await tester.tap(find.text('More options'));
      await settleDesk(tester);
      expect(create, findsOneWidget, reason: '$size x$scale, options open');
      expect(
        find.text('Approval window').hitTestable(),
        findsOneWidget,
        reason: '$size x$scale, what More options opened',
      );
      await tester.pumpWidget(const SizedBox());
    }
    offLinux();
  });

  testWidgets('a cancelled setup keeps its spending limit on the computer', (
    tester,
  ) async {
    onLinux();
    await pumpRoute(
      tester,
      location: '/create',
      size: const Size(1200, 1600),
      routes: {'/create': (_) => const CreateVaultScreen()},
      overrides: [
        ...vaultOverrides(items: const [], calls: []),
        createPrefillProvider.overrideWith(_Cancelled.new),
      ],
    );
    await settleDesk(tester);
    expect(tester.widget<DeskSwitch>(find.byType(DeskSwitch)).value, isTrue);
    expect(find.textContaining('Up to 1250.5'), findsOneWidget);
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
        '/join': (_) =>
            const JoinVaultScreen(initialInvite: 'zafe-invite-v4:abc'),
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
