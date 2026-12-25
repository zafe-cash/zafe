import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/widgets/action_button.dart';
import 'package:zafe/src/desktop/desktop_kit.dart';
import 'package:zafe/src/features/proposals/objection_words.dart';
import 'package:zafe/src/notifications/actionable.dart';
import 'package:zafe/src/notifications/notices.dart';
import 'package:zafe/src/rust/api/members.dart';

import 'support/desk_states.dart';
import 'support/desktop.dart';
import 'support/fakes.dart';
import 'support/payments.dart';

MemberChangeInfo _change({
  List<String> declined = const [],
  List<String> approvals = const [maya],
  String proposer = maya,
  bool canTakeBack = false,
}) => change(
  'c1',
  proposer: proposer,
  action: MemberChangeAction.approve,
  leaving: const [],
  joiners: [newcomer],
  newThreshold: 2,
  approvals: approvals,
  declined: declined,
  canTakeBack: canTakeBack,
);

String _shown() => [
  for (final e in find.byType(Text).evaluate())
    (e.widget as Text).data ?? (e.widget as Text).textSpan!.toPlainText(),
].join('\n');

bool _offers(String label) => find
    .byWidgetPredicate(
      (w) => switch (w) {
        ActionButton b => b.label == label,
        DeskActionButton b => b.label == label,
        _ => false,
      },
    )
    .evaluate()
    .isNotEmpty;

void main() {
  setUpAll(() {
    mockBridge();
    emptyPreferences();
  });

  for (final onComputer in [false, true]) {
    final where = onComputer ? 'computer' : 'phone';

    Future<void> open(
      WidgetTester tester,
      String path, {
      List<String> declined = const [],
      List<String>? calls,
      MemberChangeInfo? shown,
    }) async {
      if (onComputer) onLinux();
      await pumpDesk(
        tester,
        path: path,
        size: const Size(1200, 2600),
        overrides: deskWith(
          calls: calls,
          changes: [shown ?? _change(declined: declined)],
          policy: policyNow(
            changes: [
              limitChange('p1', policy: policyOf(200), declined: declined),
            ],
          ),
        ),
      );
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      offLinux();
    }

    for (final (path, call) in [
      ('/signers/change/c1', 'decline change'),
      ('/spending-policy/change/p1', 'decline limit p1'),
    ]) {
      testWidgets('$where: $path is declined with one tap', (tester) async {
        final calls = <String>[];
        await open(tester, path, calls: calls);
        expect(_shown(), isNot(contains('Declined by')));
        expect(_shown(), contains(kDeclineStopsNothing));
        await tester.tap(find.text(kDecline));
        await settleDesk(tester);
        expect(calls, contains(call));
        expect(tester.takeException(), isNull);
        await close(tester);
      });

      testWidgets('$where: $path says who declined before the approval', (
        tester,
      ) async {
        await open(tester, path, declined: [ravi]);
        expect(_shown(), contains('Declined by Ravi'));
        expect(_shown(), contains('Ask why before you approve.'));
        expect(_shown(), isNot(contains('call Ravi')));
        expect(_offers(kDecline), isTrue);
        await close(tester);
      });

      testWidgets('$where: $path after my own decline', (tester) async {
        await open(tester, path, declined: [me]);
        expect(_shown(), contains('You declined'));
        expect(_shown(), contains('2 of 3 can still approve it.'));
        expect(_offers(kDecline), isFalse);
        expect(find.text(kWarnOthers), findsOneWidget);
        await close(tester);
      });
    }

    testWidgets('$where: whoever proposed takes it back instead', (
      tester,
    ) async {
      await open(
        tester,
        '/signers/change/c1',
        shown: _change(proposer: me, approvals: const [], canTakeBack: true),
      );
      expect(_offers(kDecline), isFalse);
      expect(find.text('Take back'), findsOneWidget);
      await close(tester);
    });
  }

  test('a declined change stops asking its decliner, not the others', () {
    final limit = policyNow(
      changes: [
        limitChange('p1', policy: policyOf(200), declined: [me]),
      ],
    );
    int waiting(String who) => actionableCount(
      const [],
      me: who,
      policy: limit,
      changes: [
        _change(declined: [me]),
      ],
    );
    expect(waiting(me), 0);
    expect(waiting(ravi), 2);
  });

  String itemOf(NoticeKind kind) =>
      kind == NoticeKind.policy ? policyItem('p1') : signersItem('c1');

  test('a decline is told once to the others, never to whoever declined', () {
    ItemNow item(NoticeKind kind, String who, List<String> declined) =>
        itemsNow(
          VaultFacts(
            me: who,
            vaultName: 'Team',
            names: names,
            policy: policyNow(
              changes: [
                limitChange('p1', policy: policyOf(200), declined: declined),
              ],
            ),
            changes: [_change(declined: declined)],
          ),
        ).singleWhere((i) => i.item == itemOf(kind));
    for (final (kind, what) in [
      (NoticeKind.signers, 'signer change'),
      (NoticeKind.policy, 'limit change'),
    ]) {
      final told = item(kind, me, [ravi]);
      expect(told.steps, contains('declined:$ravi'));
      expect(told.notice!.full.title, 'Team: $what declined');
      expect(told.notice!.full.body, startsWith('Ravi declined it.'));
      expect(told.notice!.locked.title, 'A signer declined a $what');
      expect(item(kind, ravi, [ravi]).notice, isNull);
    }
  });

  test('a signer the rule needs is told so after declining', () {
    final words = declinedWords(
      threshold: 3,
      members: members3,
      approvals: [maya],
      declined: [me],
      me: me,
      nameOf: (key) => key,
      canApprove: true,
    )!;
    expect(words.body, kNotWithoutYou);
    expect(words.byOthers, isFalse);
  });
}
