import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/config/lightwalletd_presets.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/home/server_trust.dart';
import 'package:zafe/src/features/home/sync_status_screen.dart';
import 'package:zafe/src/features/signers/signers_screen.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/fakes.dart';
import 'support/payments.dart';

Future<List<String>> _open(
  WidgetTester tester,
  String location, {
  rust.ChainClockInfo? clock,
  rust.ContactInfo? contact,
}) async {
  final calls = <String>[];
  await pumpRoute(
    tester,
    location: location,
    routes: {
      '/home': (_) => HomeView(onRefresh: () async {}),
      '/status': (_) => const SyncStatusScreen(),
      '/signers': (_) => const SignersScreen(),
      '/zcash-server': (_) => const Text('ZCASH SERVER'),
      '/vault-server': (_) => const Text('VAULT SERVER'),
    },
    size: const Size(600, 2600),
    overrides: [
      ...vaultOverrides(
        items: const [],
        calls: calls,
        serverClock: clock,
        contact: contact,
        policy: rust.PolicyInfo(
          height: tipHeight,
          now: policyOf(50),
          countedZat: BigInt.zero,
          changes: const [],
        ),
      ),
      ...homeOverrides(),
    ],
  );
  await settleTaps(tester);
  return calls;
}

void main() {
  setUpAll(mockBridge);

  AppButton newPayment(WidgetTester tester) =>
      tester.widget(find.widgetWithText(AppButton, 'New payment'));

  testWidgets('a height that fits, is behind or unknown says nothing', (
    tester,
  ) async {
    for (final check in [
      rust.HeightCheck.fits,
      rust.HeightCheck.behind,
      rust.HeightCheck.notChecked,
    ]) {
      await _open(tester, '/home', clock: serverClock(check));
      expect(find.text(kPaused), findsNothing);
      expect(newPayment(tester).onPressed, isNotNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a server too far ahead pauses paying and can be checked', (
    tester,
  ) async {
    final clock = serverClock(rust.HeightCheck.ahead);
    await _open(tester, '/home', clock: clock);
    expect(shownText(tester), contains(kCancelStillWorks));
    expect(shownText(tester), contains('Server ahead'));
    expect(newPayment(tester).onPressed, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await _open(tester, '/status', clock: clock);
    expect(
      shownText(tester),
      contains(
        'It says block ${tipHeight + 90000}. This phone expects ${tipHeight + 40} at most.',
      ),
    );
    expect(find.text('Zcash server'), findsWidgets);
  });

  testWidgets('times that don\'t match lead to the servers', (tester) async {
    await _open(
      tester,
      '/status',
      clock: serverClock(rust.HeightCheck.wrongTime),
    );
    expect(shownText(tester), contains('The times don\'t match'));
    await tester.tap(find.widgetWithText(AppButton, 'Zcash server'));
    await settleTaps(tester);
    expect(find.text('ZCASH SERVER'), findsOneWidget);
  });

  test('the second server is another operator\'s', () {
    const presets = kMainnetLightwalletdPresets;
    expect(serverToCheckWith(presets.first.url, presets)!.operator, 'Fastz');
    expect(serverToCheckWith('https://mine:443', presets), presets.first);
    expect(
      serverToCheckWith(
        kTestnetLightwalletdPresets.first.url,
        kTestnetLightwalletdPresets,
      ),
      isNull,
    );
  });

  testWidgets('a signer who saw more is named, with what to do', (
    tester,
  ) async {
    final contact = contactWith(knowMore: [maya]);
    await _open(tester, '/home', contact: contact);
    expect(shownText(tester), contains(kMayHide));
    expect(shownText(tester), contains('Maya has seen activity'));
    expect(newPayment(tester).onPressed, isNotNull);
    await tester.tap(find.text(kMayHide));
    await settleTaps(tester);
    await tester.tap(find.text('Move to another server'));
    await settleTaps(tester);
    expect(find.text('VAULT SERVER'), findsOneWidget);
  });

  testWidgets('quiet signers show only when fresh and heard before', (
    tester,
  ) async {
    final since = DateTime(2026, 12, 18);
    final heard = {maya: since, ravi: now};
    await _open(
      tester,
      '/home',
      contact: contactWith(heard: heard, quietSince: since),
    );
    expect(shownText(tester), contains('No other signer seen since'));
    await tester.tap(find.textContaining('No other signer seen since'));
    await settleTaps(tester);
    expect(shownText(tester), contains('Last seen Fri, Dec 18'));
    expect('Last seen'.allMatches(shownText(tester)), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    for (final contact in [
      contactWith(quietSince: since),
      contactWith(
        heard: heard,
        quietSince: since,
        readAt: now.subtract(const Duration(days: 1)),
      ),
      contactWith(heard: heard),
    ]) {
      expect(quietSince(contact, now), isNull);
    }
  });
}
