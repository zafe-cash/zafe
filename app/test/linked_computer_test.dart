import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/features/signers/safety_words.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/desktop/desk_unlinked.dart';
import 'package:zafe/src/features/link/link_records.dart';
import 'package:zafe/src/features/link/link_screens.dart';
import 'package:zafe/src/features/send/payment_link.dart';
import 'package:zafe/src/features/send/payment_request_screen.dart';
import 'package:zafe/src/notifications/notices.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/providers/linked_computers_provider.dart';
import 'package:zafe/src/providers/link_problem_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/link.dart' as rust_link;
import 'package:zafe/src/rust/api/payments.dart' as rust;

const _address =
    'uregtest1zkuzfv5m3yhv2j4fmvq5rjurkxenxyq8r7h4daun2zkznrjaa8ra8asgdm8wwgwjvlwwrxx7347r8w0ee6dqyw4rufw4wg9djwcr6frzkezmdw6dud3wsm99eany5r8wgsctlxquu009nzd6hsme2tcsk0v3sgjvxa70er7h27z5epr67p5q767s2z5gt88paru56mxpm6pwz0cu35m';

Widget _app(Widget child) => ProviderScope(
  child: MaterialApp(
    home: AppTheme(data: AppThemeData.light, child: child),
  ),
);

rust_link.LinkDraft _draft({required int created, int? expires}) =>
    rust_link.LinkDraft(
      id: '7',
      readerHex: 'aa',
      cursor: BigInt.from(7),
      uri: 'zcash:$_address?amount=12.5',
      createdAt: BigInt.from(created),
      expiresAt: BigInt.from(expires ?? created + 600),
    );

void main() {
  test('a vault that holds only a view can be shown but never signs', () {
    final linked = VaultState(
      vaults: [
        StoredVault(id: 'aa', identity: Uint8List(32), view: Uint8List(8)),
      ],
      activeId: 'aa',
    );
    expect(linked.hasVault, isTrue);
    expect(linked.isLinked, isTrue);
    expect(linked.canSign, isFalse);
    expect(linked.material, isNull);
    final member = VaultState(
      vaults: [
        StoredVault(
          id: 'aa',
          identity: Uint8List(32),
          material: Uint8List(8),
          view: Uint8List(8),
        ),
      ],
      activeId: 'aa',
    );
    expect(member.canSign, isTrue);
    expect(
      member.isLinked,
      isFalse,
      reason: 'membership wins over a stale view',
    );
  });

  test('a computer says what its phone must do before it can go on', () {
    ZafeError error(ZafeErrorKind kind) =>
        ZafeError(kind: kind, message: '', endpoint: ZafeEndpoint.none);
    final changed = error(ZafeErrorKind.linkedVaultChanged);
    final first = error(ZafeErrorKind.linkedVaultPhoneFirst);
    expect(linkWait(first), (
      'This vault changed signers',
      'Open Zafe on your phone to finish the move.',
    ));
    expect(canFollow(first), isFalse);
    expect(isLinkProblem(first), isTrue);
    expect(linkWait(changed), ('The vault has a new address', ''));
    expect(canFollow(changed), isTrue);
    expect(canFollow(error(ZafeErrorKind.linkedVaultMoved)), isTrue);
    expect(canFollow(error(ZafeErrorKind.notLinkedHere)), isFalse);
    expect(canFollow(error(ZafeErrorKind.unlinked)), isFalse);
    expect(isLinkProblem(error(ZafeErrorKind.unlinked)), isTrue);
    expect(isLinkProblem(error(ZafeErrorKind.network)), isFalse);
  });

  test('a link record survives the store and unknown fields fall back', () {
    final at = DateTime.fromMillisecondsSinceEpoch(1765200000000);
    final record = LinkRecord(
      reader: 'ab',
      device: rust_link.LinkDevice.linux,
      at: at,
      state: LinkState.linked,
      noticeAt: at.add(const Duration(hours: 2)),
    );
    final back = LinkRecord.fromJson(record.toJson())!;
    expect(back.reader, 'ab');
    expect(back.device, rust_link.LinkDevice.linux);
    expect(back.linked, isTrue);
    expect(back.noticeAt, record.noticeAt);
    expect(back.noticeShown, isFalse);
    final odd = LinkRecord.fromJson({
      'reader': 'cd',
      'at': 1,
      'device': 'toaster',
      'state': 'whatever',
    })!;
    expect(odd.device, rust_link.LinkDevice.other);
    expect(odd.linked, isFalse, reason: 'anything unclear stays pending');
    expect(LinkRecord.fromJson({'reader': 'x'}), isNull);
  });

  test('the delayed notice lands 1 to 3 hours after linking', () {
    final at = DateTime(2026, 12, 8, 14, 2);
    for (var i = 0; i < 200; i++) {
      final notice = linkNoticeTime(at).difference(at);
      expect(notice.inMinutes, inInclusiveRange(60, 180));
    }
  });

  test('computer names are the kind the code states, never a claim', () {
    expect(computerName(rust_link.LinkDevice.linux), 'Linux computer');
    expect(computerName(rust_link.LinkDevice.windows), 'Windows computer');
    expect(computerName(rust_link.LinkDevice.mac), 'Mac');
    expect(computerName(null), 'Computer');
    final now = DateTime.utc(2026, 12, 8, 12);
    final today = relayToday(now);
    expect(seenLabel(today, now), 'seen today');
    expect(seenLabel(today - 26, now), 'seen Nov\u00a012');
    final row = ComputerRow(
      reader: 'r',
      name: 'Computer',
      linkedDay: DateTime(2026, 12, 6),
      lastSeenDay: today,
      unknown: true,
    );
    expect(row.detail(now), 'Not linked from this phone · seen today');
  });

  test('a draft lives ten minutes and counts down', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1765200000000);
    final secs = now.millisecondsSinceEpoch ~/ 1000;
    final fresh = _draft(created: secs - 120);
    expect(draftLive(fresh, now), isTrue);
    expect(draftExpiresIn(fresh, now), 'expires in 8 min');
    expect(draftLive(_draft(created: secs - 600), now), isFalse);
  });

  test('notifications say what the linking UX research says', () {
    final payment = rust.ScannedPayment(
      address: _address,
      amountZat: BigInt.from(1250000000),
      memo: '',
      label: '',
      message: '',
    );
    final shown = draftNotice(
      vaultName: 'Ops fund',
      id: '7',
      payments: [payment],
      hideAmounts: false,
    );
    expect(shown.full.title, 'Ops fund: payment from your computer');
    expect(shown.full.body, endsWith('. Open Zafe to check it.'));
    expect(shown.full.body, contains(' to uregtes'));
    expect(shown.item, '${kDraftPrefix}7');
    expect(
      draftNotice(
        vaultName: 'Ops fund',
        id: '7',
        payments: [payment],
        hideAmounts: true,
      ).full.body,
      'Open Zafe to check it.',
    );
    final unknown = unknownComputerNotice('Ops fund');
    expect(unknown.full.title, 'Ops fund: a computer you didn\'t link');
    expect(unknown.item, kLinkedComputersPayload);
    expect(
      linkedComputerNotice(
        vaultName: 'Ops fund',
        computer: 'Linux computer',
        when: linkedWhen(
          DateTime(2026, 12, 8, 14, 2),
          DateTime(2026, 12, 8, 16),
        ),
      ).full.body,
      'Linux computer, today 14:02. Not you? Open Zafe to unlink it.',
    );
  });

  testWidgets('a draft request names the computer and drops the warning', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var discarded = false;
    await tester.pumpWidget(
      _app(
        PaymentRequestView(
          from: 'From your computer',
          payments: [
            rust.ScannedPayment(
              address: _address,
              amountZat: BigInt.from(1250000000),
              memo: '',
              label: '',
              message: '',
            ),
          ],
          problem: '',
          vaults: const [
            PayFromVault(id: 'aa', name: 'Ops fund', threshold: 2, members: 3),
          ],
          selectedId: 'aa',
          onSelect: (_) {},
          confirmed: false,
          onConfirm: () {},
          onContinue: () {},
          onDecline: () => discarded = true,
        ),
      ),
    );
    expect(find.text('From your computer'), findsOneWidget);
    expect(find.text('Check who sent this'), findsNothing);
    expect(find.text('Change'), findsNothing);
    expect(
      find.text('The address and amount are what I expect'),
      findsOneWidget,
    );
    await tester.tap(find.text('Discard'));
    expect(discarded, isTrue);
  });

  testWidgets('an expired draft can\'t be paid', (tester) async {
    await tester.pumpWidget(
      _app(
        PaymentRequestView(
          from: 'From your computer',
          expired: true,
          payments: const [],
          problem: '',
          vaults: const [],
          selectedId: null,
          onSelect: (_) {},
          confirmed: false,
          onConfirm: () {},
          onContinue: () {},
          onDecline: () {},
        ),
      ),
    );
    expect(find.text('This draft can\'t be paid'), findsOneWidget);
    expect(
      find.text('It expired. Send it from your computer again.'),
      findsOneWidget,
    );
    expect(find.text('Continue'), findsNothing);
  });

  test('a linked draft knows when it expired', () {
    final draft = LinkedDraft(
      id: '1',
      cursor: BigInt.one,
      vaultId: 'aa',
      expiresAt: DateTime(2026, 12, 8, 14, 12),
      from: 'From your computer',
    );
    expect(draft.expired(DateTime(2026, 12, 8, 14, 11)), isFalse);
    expect(draft.expired(DateTime(2026, 12, 8, 14, 12)), isTrue);
  });

  testWidgets(
    'The match button waits for the words; the list confirms unlink',
    (tester) async {
      var matched = false;
      await tester.pumpWidget(
        _app(
          LinkCheckView(
            vaultId: 'aa',
            vaultName: 'Ops fund',
            rule: '2 of 3 to send',
            words: null,
            onMatch: () async => matched = true,
            onMismatch: () {},
          ),
        ),
      );
      await tester.tap(find.text(kComparedAndMatch));
      expect(matched, isFalse, reason: 'no words yet, nothing to confirm');
      String? unlinked;
      await tester.pumpWidget(
        _app(
          LinkedComputersView(
            now: DateTime(2026, 12, 8),
            rows: [
              ComputerRow(
                reader: 'r1',
                name: 'Linux computer',
                linkedDay: DateTime(2026, 12, 6),
                lastSeenDay: 0,
                unknown: false,
              ),
              ComputerRow(
                reader: 'r2',
                name: 'Computer',
                linkedDay: DateTime(2026, 12, 6),
                lastSeenDay: 0,
                unknown: false,
              ),
            ],
            onUnlink: (r) => unlinked = r.reader,
            onLinkAnother: () {},
          ),
        ),
      );
      expect(find.text('Linked computers'), findsOneWidget);
      expect(
        find.text('Link another computer'),
        findsNothing,
        reason: 'two is the relay\'s cap',
      );
      await tester.tap(find.text('Linux computer'));
      expect(unlinked, 'r1');
    },
  );
}
