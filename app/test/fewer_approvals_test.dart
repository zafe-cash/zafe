import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/layout/mobile/seen_gate.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/desktop/desktop_kit.dart' show DeskHover;
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/signers/change_model.dart';
import 'package:zafe/src/features/signers/change_screens.dart';
import 'package:zafe/src/rust/api/members.dart' as members;
import 'package:zafe/src/rust/api/vault.dart' show VaultSummary;

import 'support/desktop.dart';
import 'support/fakes.dart';
import 'support/payments.dart';

const _fewer = 'Only 2 signers will be needed to send, down from 3';

const _fifth =
    '7d10aa4be2c94f61835b0c6de7f8192a3b4c5d6e7f8091a2b3c4d5e6f7081929';

class _Reasons extends FakeAuthenticator {
  _Reasons(super.calls);
  final seen = <String>[];

  @override
  Future<bool> authenticate(String reason) {
    seen.add(reason);
    return super.authenticate(reason);
  }
}

class _ThreeOfFive extends FakeVaultState {
  @override
  VaultSummary get summary => const VaultSummary(
    vaultId: vaultId,
    name: 'Grants',
    network: 'main',
    threshold: 3,
    members: [me, maya, ravi, nina, _fifth],
    birthdayHeight: 2,
  );
}

members.MemberChangeInfo _change({
  int from = 3,
  int to = 2,
  members.MemberChangeStage stage = members.MemberChangeStage.open,
}) => change(
  'c',
  proposer: maya,
  leaving: const [],
  joiners: [joiner(confirmed: true, state: members.JoinerState.values.last)],
  approvals: const [maya],
  action: members.MemberChangeAction.approve,
  stage: stage,
  oldThreshold: from,
  newThreshold: to,
  oldMembers: 5,
  newMembers: 6,
);

void main() {
  setUpAll(mockBridge);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('said only when fewer approvals will be needed, until it is done', () {
    expect(fewerNeeded(_change()), _fewer);
    expect(
      fewerNeeded(_change(to: 1)),
      'Only 1 signer will be needed to send, down from 3',
    );
    expect(fewerNeeded(_change(from: 2)), isNull);
    expect(fewerNeeded(_change(from: 2, to: 3)), isNull);
    expect(
      fewerNeeded(_change(stage: members.MemberChangeStage.waiting)),
      _fewer,
    );
    expect(fewerNeeded(_change(stage: members.MemberChangeStage.done)), isNull);
  });

  Future<_Reasons> open(
    WidgetTester tester,
    String location, {
    Size size = const Size(600, 2800),
    double textScale = 1,
    FakeVaultState? vault,
  }) async {
    final calls = <String>[];
    final reasons = _Reasons(calls);
    await pumpRoute(
      tester,
      location: location,
      size: size,
      textScale: textScale,
      routes: {
        '/signers/change/:id': (GoRouterState s) =>
            ChangeScreen(id: s.pathParameters['id']!),
        '/signers/change': (_) => const ChangePlanScreen(leaving: [ravi]),
        '/home': (_) => HomeView(onRefresh: () async {}),
      },
      overrides: [
        ...vaultOverrides(
          items: [],
          calls: calls,
          changes: false,
          vault: vault,
          authenticator: reasons,
        ),
        ...homeOverrides(),
        ...changeOverrides(changes: [_change()], calls: calls),
        ...seatOverrides(),
      ],
    );
    await settleTaps(tester);
    return reasons;
  }

  testWidgets('it leads the page, must be seen and is in the unlock prompt', (
    tester,
  ) async {
    final reasons = await open(tester, '/signers/change/c');
    final line = find.text(_fewer);
    expect(line, findsOneWidget);
    expect(
      find.ancestor(of: line, matching: find.byType(MustSee)),
      findsWidgets,
    );
    final mustSee = find.byType(MustSee);
    expect(
      find.descendant(of: mustSee.at(1), matching: line),
      findsOneWidget,
      reason: 'right after the headline',
    );
    await tester.tap(find.text('Approve the new signer'));
    await settleTaps(tester);
    expect(reasons.seen.single, contains(_fewer));
  });

  testWidgets('Home says it on the card', (tester) async {
    await open(tester, '/home');
    expect(shownText(tester), contains(_fewer));
  });

  testWidgets('on a small phone Approve waits until it was in view', (
    tester,
  ) async {
    for (final scale in [1.0, 2.0]) {
      final reasons = await open(
        tester,
        '/signers/change/c',
        size: const Size(360, 640),
        textScale: scale,
      );
      expect(tester.takeException(), isNull);
      if (scale == 1) {
        expect(find.text(_fewer).hitTestable(), findsOneWidget);
      } else {
        expect(
          find.text('Approve the new signer'),
          findsNothing,
          reason: 'the button says there is more to see',
        );
      }
      expect(reasons.seen, isEmpty);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the computer says it on Home', (tester) async {
    onLinux();
    try {
      await open(tester, '/home', size: const Size(1280, 1000));
      expect(shownText(tester), contains(_fewer));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('the computer says it on the page and in the prompt', (
    tester,
  ) async {
    onLinux();
    try {
      final reasons = await open(
        tester,
        '/signers/change/c',
        size: const Size(1280, 1600),
      );
      final line = find.textContaining(_fewer).first;
      expect(
        find.ancestor(of: line, matching: find.byType(MustSee)),
        findsWidgets,
      );
      await tester.tap(find.text('Approve the new signer').last);
      await settleTaps(tester);
      expect(reasons.seen.single, contains(_fewer));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  for (final (name, size) in [
    ('phone', const Size(600, 2800)),
    ('computer', const Size(1280, 1800)),
  ]) {
    testWidgets('the proposer is told too, $name', (tester) async {
      if (name == 'computer') onLinux();
      try {
        final reasons = await open(
          tester,
          '/signers/change',
          size: size,
          vault: _ThreeOfFive(),
        );
        expect(shownText(tester), contains('3 of 4'));
        expect(shownText(tester), isNot(contains('will be needed to send')));
        await tester.tap(
          name == 'computer'
              ? find.byWidgetPredicate(
                  (w) => w is DeskHover && w.semanticsLabel == 'Fewer',
                )
              : find
                    .descendant(
                      of: find.byType(ChangePlanScreen),
                      matching: find.byType(AppButton),
                    )
                    .first,
        );
        await settleTaps(tester);
        final line = find.textContaining(_fewer);
        expect(line, findsOneWidget);
        expect(
          find.ancestor(of: line, matching: find.byType(MustSee)),
          findsOneWidget,
        );
        await tester.tap(find.text('Propose').last);
        await settleTaps(tester);
        expect(reasons.seen.single, contains(_fewer));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
