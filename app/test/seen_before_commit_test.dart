import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/formatting/member_label.dart';
import 'package:zafe/src/core/formatting/quoted_message.dart';
import 'package:zafe/src/core/widgets/action_button.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/features/home/server_trust.dart';
import 'package:zafe/src/features/payments/payment_widgets.dart';
import 'package:zafe/src/features/policy/spending_policy_screen.dart';
import 'package:zafe/src/features/proposals/proposal_screen.dart';
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/features/signers/change_screens.dart';
import 'package:zafe/src/providers/policy_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/vault_address_provider.dart';
import 'package:zafe/src/rust/api/members.dart' as members;
import 'package:zafe/src/rust/api/vault.dart' show SpendingPolicy;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import 'support/fakes.dart';
import 'support/fonts.dart';
import 'support/payments.dart';

const _small = Size(360, 640);
const _sizes = [
  (_small, 2.0),
  (_small, 1.0),
  (_small, 1.3),
  (Size(390, 844), 2.0),
  (Size(320, 568), 2.0),
  (Size(640, 360), 1.0),
];

class _PolicyActions implements PolicyActions {
  _PolicyActions(this.calls);
  final List<String> calls;

  @override
  Future<rust.PolicyChangeQuote> quote(SpendingPolicy? policy) async =>
      rust.PolicyChangeQuote(
        startsAtHeight: heightAt(goesOut),
        approveByHeight: heightAt(approveBy),
      );

  @override
  Future<String> propose(SpendingPolicy? policy) async {
    calls.add('propose policy');
    return 'new';
  }

  @override
  Future<bool> decline(String changeId) async {
    calls.add('decline limit $changeId');
    return true;
  }

  @override
  Future<void> approve(String changeId) async => calls.add('approve $changeId');
}

class _Page {
  const _Page(
    this.name,
    this.location,
    this.commit,
    this.mustSee, {
    this.items = const [],
    this.contact,
    this.quote,
    this.changes = const [],
    this.late = const [],
    this.preview,
    this.policyChanges = const [],
    this.payments = const [],
    this.hide = false,
  });
  final String name;
  final String location;
  final String commit;
  final List<Finder> Function() mustSee;
  final List<rust.ProposalInfo> items;
  final rust.ContactInfo? contact;
  final rust.PaymentQuote? quote;
  final List<members.MemberChangeInfo> changes;
  final List<members.LateCoinsInfo> late;
  final members.MemberChangePreview? preview;
  final List<rust.PolicyChangeInfo> policyChanges;
  final List<rust.PaymentInfo> payments;
  final bool hide;
}

Finder _alert(String text) => find.ancestor(
  of: find.textContaining(text),
  matching: find.byType(AlertCard),
);

Finder _address(String address) => find.textContaining(groupedAddress(address));

final _cutsOff = change(
  'c1',
  proposer: maya,
  action: members.MemberChangeAction.approve,
  ready: [me, maya],
  moving: 100,
  newMembers: 2,
  waitSecs: 172800,
  approveBy: heightAt(expires),
  stuckAtOld: [stuckAfter()],
);

final _pages = [
  _Page(
    'a request while the server may hide activity',
    '/proposal/a',
    'Approve anyway',
    () => [_address(payee), _alert(kMayHide)],
    items: [pay('a')],
    contact: contactWith(knowMore: [ravi]),
  ),
  _Page(
    'a request with a long message before the warning',
    '/proposal/a',
    'Approve anyway',
    () => [_address(payee), _alert(kMayHide)],
    items: [pay('a', memo: longMessage)],
    contact: contactWith(knowMore: [ravi]),
  ),
  _Page(
    'a request with a long message',
    '/proposal/a',
    'Approve',
    () => [_address(payee), find.text('"$longMessage"')],
    items: [pay('a', memo: longMessage)],
  ),
  _Page(
    'a request with a long message to one of its payees',
    '/proposal/a',
    'Approve',
    () => [find.text(quotedMessage(longMessage)!)],
    items: [
      pay(
        'a',
        payments: [
          toFullAddress,
          rust.PaymentInfo(
            address: payee,
            amountZat: zat(1),
            memo: longMessage,
          ),
        ],
      ),
    ],
  ),
  _Page(
    'the review of a payment with a long message',
    '/send',
    'Propose and approve',
    () => [_address(payee), find.text('"$longMessage"')],
    quote: quoteOf(),
    payments: [
      rust.PaymentInfo(address: payee, amountZat: zat(1), memo: longMessage),
    ],
  ),
  _Page(
    'a request with many payees',
    '/proposal/a',
    'Approve',
    () => [for (final p in manyPayments) _address(p.address)],
    items: [pay('a', payments: manyPayments)],
  ),
  _Page(
    'a request to a long address',
    '/proposal/a',
    'Approve',
    () => [_address(fullAddress)],
    items: [
      pay('a', payments: [toFullAddress]),
    ],
  ),
  _Page(
    'the review of a payment that competes with another',
    '/send',
    'Propose and approve',
    () => [
      _address(fullAddress),
      find.ancestor(
        of: find.textContaining('Only one can go out'),
        matching: find.byType(InfoStrip),
      ),
    ],
    quote: quoteOf(competesWith: ['rv']),
    payments: [toFullAddress],
    items: [
      pay('rv', amount: 15, author: ravi, approvals: [ravi], waits: false),
    ],
  ),
  _Page(
    'the review of a payment that waits',
    '/send',
    'Propose and approve',
    () => [
      _address(fullAddress),
      find.ancestor(
        of: find.textContaining('Waits until'),
        matching: find.byType(InfoStrip),
      ),
    ],
    quote: quoteOf(sendsAt: heightAt(goesOut)),
    payments: [toFullAddress],
  ),
  _Page(
    'the review of many payees',
    '/send',
    'Propose and approve',
    () => [for (final p in manyPayments) _address(p.address)],
    quote: quoteOf(),
    payments: manyPayments,
  ),
  _Page(
    'a member change that leaves money stuck',
    '/signers/change/c1',
    'Approve the change',
    () => [_alert('at an old address'), _alert('Every payment will need')],
    changes: [_cutsOff],
  ),
  _Page(
    'proposing a member change that leaves money stuck',
    '/signers/change',
    'Propose',
    () => [_alert('at an old address'), _alert('Every payment will need')],
    preview: previewWith(everyone: true, stuckAtOld: [stuckAfter()]),
  ),
  _Page(
    'proposing a member change that is all clear',
    '/signers/change',
    'Propose',
    () => [
      find.text('The vault gets a new address'),
      find.text('No new payments from approval until it has moved.'),
      find.text('Each signer saves a new backup before approving.'),
    ],
    preview: previewWith(),
  ),
  _Page(
    'turning the policy off',
    '/spending-policy/change/p1',
    'Approve turning it off',
    () => [
      find.text('Turn off the limit?'),
      find.ancestor(
        of: find.textContaining('one signer can\'t cancel alone'),
        matching: find.byType(InfoStrip),
      ),
    ],
    policyChanges: [
      rust.PolicyChangeInfo(
        id: 'p1',
        author: maya,
        createdAt: secs(proposedAt),
        startsAtHeight: heightAt(goesOut),
        approveByHeight: heightAt(approveBy),
        approvals: [rust.PolicyApprovalInfo(author: maya, at: secs(now))],
        approvedByMe: false,
        accepted: false,
        lapsed: false,
      ),
    ],
  ),
  _Page(
    'proposing to turn the policy off',
    '/spending-policy/edit',
    'Ask to turn it off',
    () => [
      find.ancestor(
        of: find.textContaining('one signer can\'t cancel alone'),
        matching: find.byType(InfoStrip),
      ),
    ],
  ),
  _Page(
    'moving old money first',
    '/signers/change/c1',
    'Move it first',
    () => [_alert('at an old address')],
    changes: [_cutsOff],
    late: [lateAt()],
  ),
];

_Page _page(String name) => _pages.firstWhere((p) => p.name == name);

Future<List<String>> _open(
  WidgetTester tester,
  _Page page, {
  Size size = _small,
  double textScale = 1,
}) async {
  final calls = <String>[];
  await pumpRoute(
    tester,
    location: page.location,
    size: size,
    textScale: textScale,
    routes: {
      '/proposal/:id': (s) => ProposalScreen(id: s.pathParameters['id']!),
      '/proposal/:id/send': (_) => const Text('SENDING'),
      '/home': (_) => const Text('HOME ROUTE'),
      '/send': (_) => SendScreen(
        prefill: SendPrefill(
          payments: [
            for (final p in page.payments)
              rust.PaymentInput(
                address: p.address,
                amountZat: p.amountZat,
                memo: p.memo,
              ),
          ],
        ),
      ),
      '/signers/change': (_) => const ChangePlanScreen(leaving: [ravi]),
      '/signers/change/:id': (s) => ChangeScreen(id: s.pathParameters['id']!),
      '/spending-policy/edit': (_) => const PolicyEditorScreen(turnOff: true),
      '/spending-policy/change/:id': (s) =>
          PolicyChangeScreen(id: s.pathParameters['id']!),
    },
    overrides: [
      ...vaultOverrides(
        items: page.items,
        calls: calls,
        changes: false,
        contact: page.contact,
        quote: page.quote,
        hideAmounts: page.hide,
        policy: rust.PolicyInfo(
          height: tipHeight,
          now: policy50,
          countedZat: zat(18.5),
          changes: page.policyChanges,
        ),
      ),
      ...changeOverrides(
        changes: page.changes,
        late: page.late,
        calls: calls,
        previewOf: page.preview == null ? null : (_, _, _) => page.preview!,
      ),
      vaultAddressProvider.overrideWithBuild(
        (_, _) => const AsyncData('t3own'),
      ),
      policyActionsProvider.overrideWith((Ref ref) => _PolicyActions(calls)),
    ],
  );
  await settleTaps(tester);
  calls.clear();
  return calls;
}

class _Eyes {
  _Eyes(this.tester, this.things);
  final WidgetTester tester;
  final List<Finder> things;
  final _tops = <int>{};
  final _bottoms = <int>{};

  Rect get view => tester.getRect(find.byType(Scrollable).first);

  void look() {
    if (find.byType(Scrollable).evaluate().isEmpty) return;
    for (final (i, thing) in things.indexed) {
      if (thing.evaluate().isEmpty) continue;
      final r = tester.getRect(thing.first);
      if (r.top >= view.top - 1 && r.top + 20 <= view.bottom) _tops.add(i);
      if (r.bottom <= view.bottom + 1 && r.bottom - 20 >= view.top) {
        _bottoms.add(i);
      }
    }
  }

  bool get sawAll =>
      _tops.length == things.length && _bottoms.length == things.length;

  Future<void> watch([int frames = 45]) async {
    for (var i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      look();
    }
  }
}

Finder _tappable(String label) =>
    find.widgetWithText(AppButton, label).hitTestable();

void main() {
  setUpAll(() async {
    mockBridge();
    await loadAppFonts();
  });

  testWidgets('See the rest stands in for Approve and leave it behind', (
    tester,
  ) async {
    await _open(tester, _page('moving old money first'));
    final leave = find.textContaining('and leave 2 ');
    expect(_tappable(ActionButton.seeRest), findsOneWidget);
    expect(leave, findsNothing);
    for (var i = 0; i < 20 && leave.evaluate().isEmpty; i++) {
      await tester.tap(_tappable(ActionButton.seeRest));
      await tester.pumpAndSettle();
    }
    expect(leave, findsOneWidget);
    expect(find.text('Move it first'), findsOneWidget);
    expect(find.text(ActionButton.seeRest), findsNothing);
  });

  for (final page in _pages) {
    for (final (size, scale) in _sizes) {
      final at = '${size.width.toInt()}x${size.height.toInt()} at $scale';
      testWidgets('${page.name}, $at: seen before the tap counts', (
        tester,
      ) async {
        final calls = await _open(tester, page, size: size, textScale: scale);
        final eyes = _Eyes(tester, page.mustSee())..look();
        for (final thing in eyes.things) {
          expect(thing, findsWidgets);
        }
        var pages = 0;
        while (calls.isEmpty && pages < 200) {
          pages++;
          final rest = _tappable(ActionButton.seeRest);
          final commit = _tappable(page.commit);
          if (commit.evaluate().isNotEmpty) {
            expect(eyes.sawAll, isTrue, reason: 'could commit unseen');
            await tester.tap(commit);
          } else if (rest.evaluate().isNotEmpty) {
            await tester.tap(rest);
            await tester.pump();
            expect(calls, isEmpty);
          } else {
            await tester.drag(
              find.byType(Scrollable).first,
              Offset(0, -eyes.view.height / 3),
            );
          }
          await eyes.watch();
        }
        expect(calls.first, 'unlock');
      });
    }
  }

  for (final (name, items) in [
    ('a payment', [pay('a')]),
    (
      'a payment to a long address',
      [
        pay('a', payments: [toFullAddress]),
      ],
    ),
  ]) {
    testWidgets('$name at normal text on a small phone is one tap', (
      tester,
    ) async {
      final calls = await _open(
        tester,
        _Page(name, '/proposal/a', 'Approve', () => [], items: items),
      );
      expect(find.text(ActionButton.seeRest), findsNothing);
      await tester.tap(_tappable('Approve'));
      await settleTaps(tester);
      expect(calls.first, 'unlock');
    });

    testWidgets('$name reviewed at normal text is one tap', (tester) async {
      final calls = await _open(
        tester,
        _Page(
          name,
          '/send',
          'Propose and approve',
          () => [],
          quote: quoteOf(),
          payments: items.first.payments,
        ),
      );
      expect(find.text(ActionButton.seeRest), findsNothing);
      await tester.tap(_tappable('Propose and approve'));
      await settleTaps(tester);
      expect(calls.first, 'unlock');
    });
  }

  testWidgets('jumping past the middle of a message is not reading it', (
    tester,
  ) async {
    final calls = await _open(
      tester,
      _page('a request with a long message'),
      size: const Size(640, 360),
      textScale: 2,
    );
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    position.jumpTo(position.maxScrollExtent);
    await settleTaps(tester);
    expect(_tappable('Approve'), findsNothing);
    var taps = 0;
    var step = -60.0;
    while (_tappable('Approve').evaluate().isEmpty && taps++ < 30) {
      final rest = _tappable(ActionButton.seeRest);
      if (rest.evaluate().isNotEmpty) {
        await tester.tap(rest);
      } else {
        if (position.pixels >= position.maxScrollExtent) step = 60;
        await tester.drag(find.byType(Scrollable).first, Offset(0, step));
      }
      await settleTaps(tester);
    }
    expect(calls, isEmpty);
    await tester.tap(_tappable('Approve'));
    await settleTaps(tester);
    expect(calls.first, 'unlock');
  });

  testWidgets('tapping twice in a row only shows the rest', (tester) async {
    final calls = await _open(
      tester,
      _page('a request while the server may hide activity'),
    );
    final spot = tester.getCenter(_tappable(ActionButton.seeRest));
    await tester.tapAt(spot);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(spot);
    }
    expect(calls, isEmpty);
    await settleTaps(tester);
    expect(calls, isEmpty);
    await tester.tapAt(spot);
    await settleTaps(tester);
    expect(calls.first, 'unlock');
  });

  testWidgets('a warning that comes later has to be seen too', (tester) async {
    final calls = await _open(
      tester,
      _Page('plain', '/proposal/a', 'Approve', () => [], items: [pay('a')]),
    );
    expect(_tappable('Approve'), findsOneWidget);
    final proposals =
        ProviderScope.containerOf(
              tester.element(find.byType(ProposalScreen)),
            ).read(proposalsProvider.notifier)
            as RecordingProposals;
    proposals.hear(contactWith(knowMore: [ravi]));
    await tester.pump();
    await tester.pump();
    expect(_tappable('Approve'), findsNothing);
    expect(_alert(kMayHide).hitTestable(), findsOneWidget);
    expect(calls, isEmpty);
    expect(_tappable('Approve anyway'), findsOneWidget);
  });

  testWidgets('a screen reader hears the button and is taken to the warning', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final focused = <int>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
      SystemChannels.accessibility,
      (message) async {
        if (message case {'type': 'focus', 'nodeId': final int id}) {
          focused.add(id);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
        SystemChannels.accessibility,
        null,
      ),
    );
    final calls = await _open(
      tester,
      _page('a request while the server may hide activity'),
    );
    expect(find.bySemanticsLabel('Approve anyway'), findsNothing);
    tester.semantics.tap(find.semantics.byLabel(ActionButton.seeRest));
    await settleTaps(tester);
    expect(calls, isEmpty);
    expect(focused, [tester.getSemantics(_address(payee)).id]);
    expect(
      tester.getSemantics(_alert(kMayHide)).label,
      contains('may be hiding'),
    );
    tester.semantics.tap(find.semantics.byLabel('Approve anyway'));
    await settleTaps(tester);
    expect(calls.first, 'unlock');
    semantics.dispose();
  });

  testWidgets('with animations off the rest still comes first', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final calls = await _open(
      tester,
      _page('a request while the server may hide activity'),
    );
    final spot = tester.getCenter(_tappable(ActionButton.seeRest));
    await tester.tapAt(spot);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(spot);
    await settleTaps(tester);
    expect(calls, isEmpty);
    expect(_tappable('Approve anyway'), findsOneWidget);
  });

  testWidgets('every payee shows its amount and message in full', (
    tester,
  ) async {
    await _open(
      tester,
      _Page(
        'hidden',
        '/proposal/a',
        'Approve',
        () => [],
        items: [pay('a', payments: manyPayments)],
        hide: true,
      ),
    );
    final shown = shownText(tester);
    for (final (i, p) in manyPayments.indexed) {
      expect(shown, contains('${i + 1} '));
      expect(shown, contains(p.memo));
    }
    expect(shown, isNot(contains('***')));
  });
}
