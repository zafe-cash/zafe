import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/formatting/member_label.dart' show compactAddress;
import 'package:zafe/src/core/widgets/full_address_viewer.dart';
import 'package:zafe/src/features/home/unapproved_spend.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/features/receive/paying_wallets.dart';
import 'package:zafe/src/features/receive/receive_screen.dart';
import 'package:zafe/src/providers/member_changes_provider.dart'
    show PastChange;
import 'package:zafe/src/features/signers/change_model.dart';
import 'package:zafe/src/providers/vault_address_provider.dart';
import 'package:zafe/src/rust/api/members.dart' as rust;
import 'package:zafe/src/rust/api/vault_ops.dart' show UnapprovedSpendDetail;

import '../tool/screens/ui3_kit.dart' show loadFonts;
import 'support/desktop.dart' show offLinux, onLinux;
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
    Object? historyError,
    Size size = const Size(390, 780),
  }) async {
    await tester.runAsync(loadFonts);
    final calls = <String>[];
    await pumpRoute(
      tester,
      location: '/receive',
      size: size,
      routes: {
        '/receive': (_) => const ReceiveScreen(),
        '/signers/change/:id': (_) => const Text('CHANGE ROUTE'),
        '/unapproved': (_) => const Text('MONEY LEFT ROUTE'),
      },
      overrides: [
        ...vaultOverrides(
          items: const [],
          calls: calls,
          changes: false,
          relayError: historyError,
        ),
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

  void expectNothingToHandOut() {
    expect(find.byType(PrettyQrView), findsNothing);
    expect(find.textContaining('Share'), findsNothing);
    expect(find.textContaining('Copy'), findsNothing);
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
    expectNothingToHandOut();
    await tester.tap(find.text('Show the old address'));
    await settleTaps(tester);
    expect(shownText(tester), contains('Old address'));
    expect(find.byType(FullAddressText), findsOneWidget);
    expectNothingToHandOut();
    await tester.tap(find.text(kSwitchLabel));
    await settleTaps(tester);
    expect(calls, ['unlock', 'follow']);
  });

  testWidgets('the wallets link leaves the code and both buttons in view', (
    tester,
  ) async {
    await open(
      tester,
      rust.MemberChangeStage.open,
      changing: false,
      size: const Size(360, 640),
    );
    for (final shown in [
      find.byType(PrettyQrView),
      find.text(kPayingWallets),
      find.widgetWithText(AppButton, 'Share vault address'),
      find.widgetWithText(AppButton, 'Copy vault address'),
    ]) {
      final box = tester.getRect(shown);
      expect(box.top, greaterThanOrEqualTo(0));
      expect(box.bottom, lessThanOrEqualTo(640));
    }
  });

  for (final isDesktop in [false, true]) {
    testWidgets('the wallets link opens the docs, computer: $isDesktop', (
      tester,
    ) async {
      if (isDesktop) onLinux();
      final opened = <Object?>[];
      const launcher = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(launcher, (call) async {
        opened.add((call.arguments as Map)['url']);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));
      await open(
        tester,
        rust.MemberChangeStage.open,
        changing: false,
        size: isDesktop ? const Size(1280, 800) : const Size(360, 640),
      );
      await tester.tap(find.text(kPayingWallets));
      await settleTaps(tester);
      expect(opened, ['https://zafe.cash/docs/receive#wallets']);
      if (isDesktop) offLinux();
    });
  }

  testWidgets('an address nobody should pay has no wallets link', (
    tester,
  ) async {
    await open(tester, rust.MemberChangeStage.done, canFollow: true);
    expect(find.text(kPayingWallets), findsNothing);
  });

  testWidgets('a name and address over several lines stay centred', (
    tester,
  ) async {
    await open(tester, rust.MemberChangeStage.open, changing: false);
    for (final text in [
      compactAddress(fullAddress),
      FakeVaultState().summary!.name,
    ]) {
      expect(
        tester.widget<Text>(find.text(text)).textAlign,
        TextAlign.center,
        reason: text,
      );
    }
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
    expect(shown, contains('Ask Maya for the new address.'));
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
    expect(shownText(tester), contains('Don\'t receive here'));
    expect(shownText(tester), isNot(contains('u1l8')));
    expectNothingToHandOut();
    await tester.tap(find.text('See what to do'));
    await settleTaps(tester);
    expect(find.text('MONEY LEFT ROUTE'), findsOneWidget);
  });

  testWidgets('without the history money that left isn\'t called unapproved', (
    tester,
  ) async {
    await open(
      tester,
      rust.MemberChangeStage.open,
      changing: false,
      spends: [spent('9f' * 32)],
      historyError: Exception('server away'),
    );
    final shown = shownText(tester);
    expect(shown, contains('can\'t tell yet if that was approved'));
    expect(shown, isNot(contains('without approval')));
    expectNothingToHandOut();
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

  testWidgets('while the move is planned, Copy says what it copies', (
    tester,
  ) async {
    await open(tester, rust.MemberChangeStage.waiting);
    expect(shownText(tester), contains('This address is being replaced'));
    expect(find.text('Copy the address being replaced'), findsOneWidget);
    expect(find.text('Copy vault address'), findsNothing);
    expect(find.text('Share vault address'), findsNothing);
    expect(find.byType(PrettyQrView), findsNothing);
  });

  testWidgets('an unsafe address stays hidden while signers change', (
    tester,
  ) async {
    await open(
      tester,
      rust.MemberChangeStage.waiting,
      spends: [spent('9f' * 32)],
    );
    expect(shownText(tester), contains('Don\'t receive here'));
    expectNothingToHandOut();
  });

  group('a signer without the vault', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));
    tearDown(() => FakeApi.withoutVault = const []);

    Future<void> shows(WidgetTester tester, List<String>? without) async {
      FakeApi.withoutVault = without;
      await open(
        tester,
        rust.MemberChangeStage.waitingForJoiners,
        changing: false,
      );
      await settleTaps(tester);
    }

    testWidgets('is named before anyone pays in', (tester) async {
      await shows(tester, const [maya]);
      expect(find.text('Don\'t pay in yet'), findsOneWidget);
      expect(find.textContaining('opened this vault'), findsOneWidget);
      expect(find.textContaining('Call them'), findsOneWidget);
    });

    testWidgets('an unanswered check is no all clear', (tester) async {
      await shows(tester, null);
      expect(find.textContaining('couldn\'t check'), findsOneWidget);
    });

    testWidgets('a check still running is no all clear', (tester) async {
      FakeApi.holdWithoutVault = Completer<void>();
      addTearDown(() => FakeApi.holdWithoutVault = null);
      await shows(tester, const []);
      expect(find.text('Don\'t pay in yet'), findsOneWidget);
      expect(find.textContaining('Checking that every'), findsOneWidget);
      FakeApi.holdWithoutVault!.complete();
      await settleTaps(tester);
      expect(find.text('Don\'t pay in yet'), findsNothing);
    });

    testWidgets('once seen, nobody is named again', (tester) async {
      await shows(tester, const []);
      expect(find.text('Don\'t pay in yet'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await shows(tester, const [maya]);
      expect(find.text('Don\'t pay in yet'), findsNothing);
    });
  });
}
