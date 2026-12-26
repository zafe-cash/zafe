import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/rust/api/vault.dart' show SpendingPolicy;
import 'package:zafe/src/core/formatting/chain_day.dart';
import 'package:zafe/src/core/config/lightwalletd_presets.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/home/reading_line.dart';
import 'package:zafe/src/features/home/server_trust.dart';
import 'package:zafe/src/features/home/sync_status_screen.dart';
import 'package:zafe/src/features/payments/payment_page_model.dart'
    show kSecondDoesntShowIt, kSecondShowsItSent;
import 'package:zafe/src/features/signers/signers_screen.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/fakes.dart';
import 'support/payments.dart';

Future<List<String>> _open(
  WidgetTester tester,
  String location, {
  rust.ChainClockInfo? clock,
  rust.ContactInfo? contact,
  Object? relayError,
  bool isEarlierUnread = false,
  List<rust.UnprovenSpendInfo> unproven = const [],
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
        isEarlierUnread: isEarlierUnread,
        relayError: relayError,
        policy: rust.PolicyInfo(
          height: tipHeight,
          now: policyOf(50),
          countedZat: BigInt.zero,
          changes: const [],
        ),
      ),
      ...homeOverrides(unproven: unproven),
    ],
  );
  await settleTaps(tester);
  return calls;
}

void main() {
  setUpAll(mockBridge);

  AppButton newPayment(WidgetTester tester) =>
      tester.widget(find.widgetWithText(AppButton, 'New payment'));

  testWidgets('a busy server is said on Home', (tester) async {
    await _open(tester, '/home', relayError: relayBusyError);
    expect(shownText(tester), contains('Server busy'));
  });

  testWidgets('news from another signer shows over a busy server', (
    tester,
  ) async {
    await _open(
      tester,
      '/home',
      relayError: relayBusyError,
      contact: rust.ContactInfo(
        readAt: secs(now),
        others: const [rust.HeardFrom(signer: maya, knowsOtherEntries: true)],
      ),
    );
    final shown = shownText(tester);
    expect(shown, contains('Don\'t approve'));
    expect(shown.indexOf(kMayHide), lessThan(shown.indexOf('Vault balance')));
    expect(newPayment(tester).variant, AppButtonVariant.secondary);
    expect(shownText(tester), isNot(contains('Server busy')));
  });

  testWidgets(
    'a payment the keys didn\'t sign blames the server, not a signer',
    (tester) async {
      final lie = [unproven(rust.UnprovenReason.notSignedByTheVault)];
      for (final busy in [null, relayBusyError]) {
        await _open(tester, '/home', unproven: lie, relayError: busy);
        final home = shownText(tester);
        expect(home, contains('The Zcash server may be wrong'));
        expect(home, contains('Your money is still counted here.'));
        expect(home, isNot(contains('without approval')));
        expect(home, isNot(contains(kPaused)));
        expect(newPayment(tester).onPressed, isNotNull);
        await tester.tap(find.text('The Zcash server may be wrong'));
        await settleTaps(tester);
        expect(shownText(tester), contains('Pick another Zcash server.'));
        expect(shownText(tester), contains('Tx ID'));
        await tester.tap(find.text(kPickZcashServer));
        await settleTaps(tester);
        expect(find.text('ZCASH SERVER'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets('a payment Zafe can\'t check says so, not that it\'s false', (
    tester,
  ) async {
    await _open(
      tester,
      '/status',
      unproven: [unproven(rust.UnprovenReason.cantTell)],
    );
    expect(shownText(tester), contains('Zafe can\'t check a payment'));
    expect(shownText(tester), isNot(contains('didn\'t sign')));
    expect(find.text(kPickZcashServer), findsOneWidget);
  });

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
    expect(shownText(tester), contains('Paused'));
    expect(newPayment(tester).onPressed, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await _open(tester, '/status', clock: clock);
    expect(
      shownText(tester),
      contains(
        'It is further ahead than it should be. Your funds are safe. Payments stop until',
      ),
    );
    expect(shownText(tester), contains('${tipHeight + 90000}'));
    expect(shownText(tester), contains('${tipHeight + 40}'));
    expect(find.text('Pick another server'), findsOneWidget);
  });

  testWidgets('times that don\'t match lead to the servers', (tester) async {
    await _open(
      tester,
      '/status',
      clock: serverClock(rust.HeightCheck.wrongTime),
    );
    expect(shownText(tester), contains('The times don\'t match'));
    expect(
      shownText(tester),
      contains('If it\'s wrong, set its date and time'),
    );
    await tester.tap(find.widgetWithText(AppButton, 'Pick another server'));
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

  test('no second server is asked beside your own or the only operator', () {
    const presets = kMainnetLightwalletdPresets;
    expect(
      secondServerFor(presets.first.url, presets),
      serverToCheckWith(presets.first.url, presets)!.url,
    );
    expect(secondServerFor('https://mine:443', presets), isNull);
    expect(
      secondServerFor(
        kTestnetLightwalletdPresets.first.url,
        kTestnetLightwalletdPresets,
      ),
      isNull,
    );
  });

  test('servers that disagree are named whatever the payment\'s state', () {
    const differs = rust.ServerDoubt.secondDiffers;
    expect(
      disagreementWords([
        pay('a', stage: rust.ProposalStage.cancelled, doubt: differs),
      ])!.body,
      kSecondShowsItSent,
    );
    expect(
      disagreementWords([
        pay('a', stage: rust.ProposalStage.sent, doubt: differs),
      ])!.body,
      kSecondDoesntShowIt,
    );
    expect(
      disagreementWords([
        pay(
          'a',
          stage: rust.ProposalStage.cancelled,
          doubt: rust.ServerDoubt.oneServer,
        ),
      ]),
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

  testWidgets(
    'earlier payments that couldn\'t be read are named until they are',
    (tester) async {
      await _open(tester, '/home', isEarlierUnread: true);
      expect(shownText(tester), contains(kEarlierUnread));
      expect(shownText(tester), contains('could pay twice'));
      await tester.tap(find.text(kEarlierUnread));
      await settleTaps(tester);
      expect(shownText(tester), contains(kEarlierUnread));
    },
  );

  testWidgets('nothing is said about earlier payments that were read', (
    tester,
  ) async {
    await _open(tester, '/home');
    expect(shownText(tester), isNot(contains(kEarlierUnread)));
  });

  testWidgets('quiet signers show, whether or not they were ever heard', (
    tester,
  ) async {
    final since = DateTime(2026, 12, 18);
    final heard = {maya: since, ravi: now};
    await _open(
      tester,
      '/home',
      contact: contactWith(heard: heard, quietSince: since),
    );
    const title = 'No news from Maya or Ravi since Fri, Dec 18';
    expect(shownText(tester), contains(title));
    await tester.tap(find.textContaining('No news from Maya or Ravi'));
    await settleTaps(tester);
    expect(shownText(tester), contains('Last seen Fri, Dec 18'));
    expect('Last seen'.allMatches(shownText(tester)), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    for (final contact in [
      contactWith(quietSince: since),
      contactWith(
        heard: heard,
        quietSince: since,
        readAt: now.subtract(const Duration(days: 4)),
      ),
    ]) {
      expect(quietSince(contact), since);
    }
    expect(quietSince(contactWith(heard: heard)), isNull);
  });

  group('quiet signers', () {
    final since = DateTime(2026, 12, 18);
    QuietNews? news({
      List<int> due = const [],
      int delayDays = 1,
      int? putAway,
      DateTime? spell,
      bool off = false,
    }) => quietNews(
      since: spell ?? since,
      now: now,
      policy: rust.PolicyInfo(
        height: tipHeight,
        now: off
            ? null
            : SpendingPolicy(
                limitZat: zat(50),
                periodDays: 7,
                delayDays: delayDays,
              ),
        countedZat: BigInt.zero,
        changes: const [],
      ),
      others: const ['Maya', 'Ravi'],
      due: due,
      clock: clockAt(),
      putAway: putAway,
    );

    test('while something waits: ask before it goes out, never put away', () {
      final asks = news(
        due: [heightAt(goesOut)],
        delayDays: 7,
        putAway: since.millisecondsSinceEpoch,
      )!;
      expect(asks.spell, isNull);
      expect(asks.body, endsWith('Ask them before ${dayOf(goesOut)}.'));
    });

    test('nothing known to wait: once the silence is as long as the wait', () {
      expect(news()!.spell, since);
      expect(news()!.body, contains('may not show here'));
      expect(news(delayDays: 7), isNull);
      expect(news(off: true), isNull);
      expect(news(off: true, due: [heightAt(goesOut)]), isNotNull);
    });

    test('put away for this silence, back with the next', () {
      final away = since.millisecondsSinceEpoch;
      expect(news(putAway: away), isNull);
      expect(news(putAway: away, spell: DateTime(2026, 12, 19)), isNotNull);
    });
  });

  testWidgets('the quiet line can be put away', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final since = DateTime(2026, 12, 18);
    await _open(
      tester,
      '/home',
      contact: contactWith(
        heard: {maya: since, ravi: since},
        quietSince: since,
      ),
    );
    expect(shownText(tester), contains('No news from'));
    await tester.tap(find.bySemanticsLabel('Put this away'));
    await settleTaps(tester);
    expect(shownText(tester), isNot(contains('No news from')));
  });
}
