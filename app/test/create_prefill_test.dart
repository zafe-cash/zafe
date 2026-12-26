import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/core/widgets/app_switch.dart';
import 'package:zafe/src/features/policy/spending_policy_screen.dart';
import 'package:zafe/src/rust/api/vault.dart' show SpendingPolicy;
import 'package:zafe/src/features/onboarding/create_vault_screen.dart';
import 'package:zafe/src/providers/vault_provider.dart';

import 'support/fakes.dart';

class _Vault extends VaultNotifier {
  @override
  VaultState build() => const VaultState();
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  CreatePrefill? prefill,
}) async {
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = const Size(900 * 3, 1400 * 3);
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [vaultProvider.overrideWith(_Vault.new)],
  );
  addTearDown(container.dispose);
  container.read(createPrefillProvider.notifier).set(prefill);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        builder: (context, child) =>
            AppTheme(data: AppThemeData.light, child: child!),
        home: const CreateVaultScreen(),
      ),
    ),
  );
  await tester.pump();
  return container;
}

void main() {
  setUpAll(mockBridge);

  testWidgets('the whole spending limit row turns the limit on', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.text('Spending limit'));
    await tester.pump();
    expect(tester.widget<AppSwitch>(find.byType(AppSwitch)).value, isTrue);
  });

  testWidgets('the steppers say what they change', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester);
    for (final label in [
      'Fewer signers',
      'More signers',
      'Fewer approvals',
      'More approvals',
    ]) {
      expect(find.semantics.byLabel(label), findsOne, reason: label);
    }
    handle.dispose();
  });

  testWidgets('signers stop at what a vault can hold', (tester) async {
    await _pump(tester);
    final signers = find.ancestor(
      of: find.text('Signers'),
      matching: find.byType(Row),
    );
    final more = find.descendant(
      of: signers.first,
      matching: find.byType(AppButton),
    );
    for (var i = 0; i < 12; i++) {
      await tester.tap(more.last);
      await tester.pump();
    }
    expect(
      find.descendant(of: signers.first, matching: find.text('10')),
      findsOneWidget,
    );
    expect(tester.widget<AppButton>(more.last).onPressed, isNull);
  });

  testWidgets('"New vault" comes back filled in after a cancelled setup', (
    tester,
  ) async {
    final container = await _pump(
      tester,
      prefill: const CreatePrefill(
        name: 'Grants committee',
        threshold: 3,
        members: 5,
        expiryDays: 14,
      ),
    );
    expect(find.text('Grants committee'), findsOneWidget);
    expect(find.text('5'), findsWidgets);
    expect(find.text('3'), findsWidgets);
    await tester.pump();
    expect(container.read(createPrefillProvider), isNull);
  });

  testWidgets('"New vault" starts empty without a cancelled setup', (
    tester,
  ) async {
    await _pump(tester);
    expect(find.text('Grants committee'), findsNothing);
  });

  testWidgets('a cancelled setup keeps its spending limit', (tester) async {
    await _pump(
      tester,
      prefill: CreatePrefill(
        name: 'Grants committee',
        threshold: 3,
        members: 5,
        expiryDays: 7,
        policy: SpendingPolicy(
          limitZat: BigInt.from(125050000000),
          periodDays: 1,
          delayDays: 3,
        ),
      ),
    );
    expect(tester.widget<AppSwitch>(find.byType(AppSwitch)).value, isTrue);
    expect(find.text('1250.5'), findsOneWidget);
    final rule = tester.widget<PolicyRuleCard>(find.byType(PolicyRuleCard));
    expect(rule.policy.limitZat, BigInt.from(125050000000));
    expect(rule.policy.periodDays, 1);
    expect(rule.policy.delayDays, 3);
  });
}
