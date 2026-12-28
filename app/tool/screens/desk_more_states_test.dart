import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart' show FilePickerPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show AsyncData;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zafe/src/core/network/tor_setting.dart';
import 'package:zafe/src/core/storage/vault_summaries.dart';
import 'package:zafe/src/desktop/desk_activity.dart' show DeskSegmented;
import 'package:zafe/src/desktop/desktop_lock.dart';
import 'package:zafe/src/features/send/payment_drafts.dart';
import 'package:zafe/src/features/send/payment_link.dart';
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/providers/member_changes_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/relay_move_provider.dart';
import 'package:zafe/src/providers/server_down_provider.dart';
import 'package:zafe/src/providers/tor_provider.dart';
import 'package:zafe/src/rust/api/endpoints.dart' show RelayCheck;
import 'package:zafe/src/providers/vault_address_provider.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/payments.dart' as payments_api;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

import '../../test/support/csv.dart';
import '../../test/support/desk_change.dart';
import '../../test/support/desk_states.dart';
import '../../test/support/desktop.dart';
import '../../test/support/fakes.dart';
import '../../test/support/moves.dart';
import '../../test/support/payments.dart';
import 'desk_kit.dart';

typedef _Act = Future<void> Function(WidgetTester tester);

String _to(int n) => 'u1payee${'$n' * 40}';
String _row(int n) => '${_to(n)},$n,Invoice $n';
final _four = [for (var n = 2; n <= 5; n++) _row(n)];
const _public = 't1Hsc1LR8yKnbbe3twRp88p6vFfC5t7DLbs';

rust.PaymentInput _input(int n, {num? amount, String memo = ''}) =>
    rust.PaymentInput(address: _to(n), amountZat: zat(amount ?? n), memo: memo);

_Act _then(List<_Act> acts) => (tester) async {
  for (final act in acts) {
    await act(tester);
  }
};

_Act _press(String label) => (tester) async {
  await tester.ensureVisible(find.text(label).last);
  await settleDesk(tester);
  await tester.tap(find.text(label).last);
  await settleDesk(tester);
};

_Act _pressSeen(String label) =>
    (tester) => pressSeen(tester, label);

_Act _import(String name, List<String> rows) => (tester) async {
  CsvPicker.offer(name, rows);
  await _press('Import CSV')(tester);
};

_Act _type({String? to, String? amount, String? memo}) => (tester) async {
  final fields = find.byType(EditableText);
  if (memo != null) await tester.enterText(fields.at(2), memo);
  if (amount != null) await tester.enterText(fields.at(1), amount);
  if (to != null) await tester.enterText(fields.first, to);
  await settleDesk(tester);
};

RecordingProposals _proposals(WidgetTester tester) =>
    containerOf(tester).read(proposalsProvider.notifier) as RecordingProposals;

_Act _over(Widget top) => (tester) async {
  final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
  unawaited(
    navigator.push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => top)),
  );
  await settleDesk(tester);
  await tester.pump(const Duration(seconds: 1));
};

_Act _bring(List<rust.PaymentInput> payments) => (tester) async {
  containerOf(tester)
      .read(paymentDraftsProvider.notifier)
      .keep(
        vaultId,
        PaymentDraft(others: [_input(1), _input(2)], isFolded: true),
      );
  unawaited(
    GoRouter.of(
      tester.element(find.byType(Navigator).last),
    ).push('/send', extra: SendPrefill(payments: payments)),
  );
  await settleDesk(tester);
  await tester.pump(const Duration(milliseconds: 400));
};

class _Tor extends TorNotifier {
  _Tor(this.connection);
  final TorConnection connection;

  @override
  TorSetting build() => TorSetting(enabled: true, connection: connection);
}

_Act _changes({String? error}) => (tester) async {
  (containerOf(tester).read(memberChangesProvider.notifier) as FakeChanges)
      .unload(error: error);
  await settleDesk(tester);
};

class _Moving extends RelayMoveNotifier {
  @override
  RelayMoveView build() => RelayMoveView(status: moveStatus());

  @override
  Future<void> refresh() async {}
}

class _Down extends ServerDownNotifier {
  @override
  Map<String, ServerDown> build() => {
    vaultId: ServerDown(
      since: relayUnreachableSince(vaultId)!,
      firstAnswer: DateTime.now().subtract(const Duration(hours: 8)),
      lastAnswer: DateTime.now(),
    ),
  };
}

Override _tor(TorConnection connection) =>
    torProvider.overrideWith(() => _Tor(connection));

void main() {
  testWidgets('computer: every state of composing a payment', (tester) async {
    addTearDown(() => FakeApi.draftBytesLeft = 2048);
    DeskShot pays(
      String name,
      _Act act, {
      num held = 0,
      num total = 142.3748,
      bool password = false,
      bool hide = false,
      List<rust.ProposalInfo>? items,
      List<Override> also = const [],
      String path = '/send',
    }) => DeskShot(
      name,
      path: path,
      act: (t) async {
        await t.pump(const Duration(milliseconds: 400));
        await settleDesk(t);
        await act(t);
        await t.pump(const Duration(milliseconds: 400));
        await settleDesk(t);
      },
      () => [
        ...deskWith(
          items: items ?? sentTwo,
          policy: policyNow(),
          vault: FakeVaultState(held: held, total: total),
          asksPassword: password,
          hideAmounts: hide,
        ),
        ...also,
      ],
    );
    DeskShot links(String name, _Act act, {int left = 2048}) =>
        DeskShot(name, path: '/send', act: act, () {
          FakeApi.draftBytesLeft = left;
          return linkedHome();
        });
    await shootDesk(tester, 'compose', [
      pays('01-bad-address', _type(to: 'not-an-address', amount: '3')),
      pays(
        '02-own-address',
        _type(to: fullAddress, amount: '3'),
        also: [
          vaultAddressProvider.overrideWith(
            () => FakeAddress(const AsyncData(fullAddress)),
          ),
        ],
      ),
      pays('03-public', _type(amount: '3', to: _public)),
      pays(
        '04-message-long',
        _type(to: _to(1), amount: '3', memo: 'Grant round four. ' * 30),
      ),
      pays('05-held', _type(to: _to(1), amount: '3'), total: 10, held: 8),
      pays('06-missing', _type(to: _to(1), amount: '11'), total: 10, held: 8),
      pays(
        '07-hidden',
        _type(to: _to(1), amount: '3'),
        total: 10,
        held: 8,
        hide: true,
      ),
      pays('08-imported', _import('invoices.csv', _four)),
      pays(
        '09-imported-open',
        _then([
          _import('invoices.csv', _four),
          _press('Add another recipient'),
          _type(to: _to(7), amount: '7', memo: 'Venue deposit'),
        ]),
      ),
      pays(
        '10-keep-typed',
        _then([_type(to: _to(1)), _import('invoices.csv', _four)]),
      ),
      pays(
        '11-some-here',
        _then([
          _import('invoices.csv', _four),
          _press('Add another recipient'),
          _import('invoices.csv', [..._four, _row(6)]),
        ]),
      ),
      pays(
        '12-one-here',
        _then([
          _import('invoices.csv', _four),
          _press('Add another recipient'),
          _import('again.csv', [_row(2)]),
        ]),
      ),
      pays(
        '13-skipped',
        _then([
          _import('invoices.csv', _four),
          _press('Add another recipient'),
          _import('invoices.csv', [..._four, _row(6)]),
          _press('Skip them'),
        ]),
      ),
      pays('14-bad-file', _import('bad.csv', ['nowhere,1', _row(2)])),
      pays(
        '15-very-bad-file',
        _import('bad.csv', [for (var i = 0; i < 30; i++) 'nowhere,$i']),
      ),
      pays('16-no-file-window', (tester) async {
        FilePickerPlatform.instance = NoPicker();
        await _press('Import CSV')(tester);
      }),
      pays(
        '17-most-it-holds',
        _then([
          _import('fifty.csv', [
            for (var n = 1; n <= 50; n++) '${_to(1)}$n,0.$n,Payee $n',
          ]),
          (t) async {
            await t.drag(find.byType(Scrollable).last, const Offset(0, -20000));
          },
        ]),
      ),
      pays('18-bad-rows', path: '/home', (tester) async {
        containerOf(tester)
            .read(paymentDraftsProvider.notifier)
            .keep(
              vaultId,
              PaymentDraft(
                others: [
                  rust.PaymentInput(
                    address: 'gone',
                    amountZat: zat(1),
                    memo: '',
                  ),
                  rust.PaymentInput(
                    address: _public,
                    amountZat: zat(2),
                    memo: 'For the venue',
                  ),
                  _input(3, amount: 9000),
                ],
                isFolded: true,
              ),
            );
        await _press('New payment')(tester);
      }),
      pays('19-discard', path: '/home', (tester) async {
        await _then([
          _bring([_input(7)]),
          _press('Add to it'),
          _press('Discard'),
        ])(tester);
      }),
      pays('20-over-a-draft', path: '/home', _bring([_input(7)])),
      pays(
        '21-paid-before',
        _then([_press('Paid before')]),
        items: [...sentTwo, ...paidPayee],
      ),
      pays(
        '22-paid-before-nothing',
        _then([
          _press('Paid before'),
          (t) => t.enterText(find.byType(EditableText).last, 'zzz'),
        ]),
        items: [...sentTwo, ...paidPayee],
      ),
      pays(
        '23-password-batch',
        _then([
          _import('invoices.csv', _four),
          (t) => t.pump(const Duration(milliseconds: 400)),
          _pressSeen('Propose and approve'),
        ]),
        password: true,
      ),
      pays(
        '24-building',
        _then([
          _type(to: _to(1), amount: '3'),
          (t) async {
            _proposals(t).holdPropose = Completer<void>();
            await t.pump(const Duration(milliseconds: 400));
          },
          _pressSeen('Propose and approve'),
        ]),
      ),
      pays(
        '25-refused',
        _then([
          _type(to: _to(1), amount: '3'),
          (t) async {
            _proposals(t).refusePropose = StateError('no');
            await t.pump(const Duration(milliseconds: 400));
          },
          _pressSeen('Propose and approve'),
        ]),
      ),
      links('30-linked-many', _import('invoices.csv', _four)),
      links('31-linked-too-many', _import('invoices.csv', _four), left: 400),
      links('32-linked-over', _type(to: _to(1), amount: '60')),
      links(
        '33-linked-sent-many',
        _then([_import('invoices.csv', _four), _press('Send to phone')]),
      ),
      links(
        '34-linked-code',
        _then([
          _type(to: _to(1), amount: '3'),
          _press('Send to phone'),
          _press('Show a code instead'),
        ]),
      ),
    ]);
  });

  testWidgets('computer: states no other flow reaches', (tester) async {
    addTearDown(() => FakeApi.scanned = null);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => null,
    );
    _Act pick(String label) => (t) async {
      await t.tap(
        find
            .descendant(
              of: find.byWidgetPredicate((w) => w is DeskSegmented),
              matching: find.text(label),
            )
            .last,
      );
      await settleDesk(t);
    };
    rust.ReceivedInfo coins({
      bool isCoinbase = false,
      bool isMined = true,
      String memo = 'Donation, thank you all',
    }) => rust.ReceivedInfo(
      txid: 'c' * 64,
      amountZat: zat(2.5),
      minedHeight: isMined ? heightAt(now) : 0,
      blockTimeSecs: isMined ? secs(now).toInt() : 0,
      confirmations: isMined ? 9 : 0,
      memo: memo,
      isCoinbase: isCoinbase,
    );
    DeskShot link(String name, List<payments_api.ScannedPayment> payments) =>
        DeskShot(
          name,
          () {
            FakeApi.scanned = payments_api.ScannedRequest(
              payments: payments,
              problem: '',
            );
            return [...deskWith(), serverOf('server.zafe.cash')];
          },
          path: '/payment-request',
          extra: PendingPaymentLink('zcash:x', now),
        );
    final support = Directory.systemTemp.createTempSync('zafe-desk-more');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => support.path,
    );
    addTearDown(() {
      support.deleteSync(recursive: true);
      FakeApi.relayDownSince = null;
      FakeApi.relayAnswers = null;
    });
    Future<void> wait(WidgetTester t) async {
      for (var i = 0; i < 25; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await settleDesk(t);
      }
    }

    await shootDesk(tester, 'more', [
      DeskShot(
        '01-nothing-sent',
        () => signersWith(received: [coins()]),
        path: '/activity',
        act: pick('Sent'),
      ),
      DeskShot(
        '01-nothing-received',
        () => signersWith(items: sentTwo),
        path: '/activity',
        act: pick('Received'),
      ),
      DeskShot(
        '02-confirming',
        () => signersWith(received: [coins(isMined: false)]),
        path: '/activity',
      ),
      DeskShot(
        '02-confirming-open',
        () => signersWith(received: [coins(isMined: false)]),
        path: '/received/${'c' * 64}',
      ),
      DeskShot(
        '02-mining-reward',
        () => signersWith(received: [coins(isCoinbase: true, memo: '')]),
        path: '/received/${'c' * 64}',
      ),
      for (final (name, path) in [
        ('home', '/home'),
        ('activity', '/activity'),
        ('payment', '/proposal/a'),
        ('status', '/status'),
        ('signers', '/signers'),
      ])
        DeskShot(
          '03-loading-$name',
          deskWith,
          path: path,
          act: (t) async {
            _proposals(t).unload();
            await settleDesk(t);
          },
        ),
      DeskShot(
        '04-change-not-loaded',
        deskWith,
        path: '/signers/change/c1',
        act: _changes(error: 'Couldn\'t reach the server.'),
      ),
      DeskShot(
        '04-change-loading',
        deskWith,
        path: '/signers/change/c1',
        act: _changes(),
      ),
      DeskShot(
        '05-plan-refused',
        () => signersWith(previewFails: offlineError),
        path: '/signers/change?leave=$ravi&join=1',
      ),
      for (final connection in [
        TorConnection.connected,
        TorConnection.connecting,
        TorConnection.failed,
      ])
        for (final (page, path) in [
          ('status', '/status'),
          ('settings', '/settings'),
        ])
          DeskShot(
            '06-tor-${connection.name}-$page',
            () => [...deskWith(), _tor(connection)],
            path: path,
          ),
      DeskShot(
        '07-unapproved-unread',
        () => deskWith(
          items: sentTwo,
          left: [
            spent(
              'x' * 64,
              left: 6.2,
              hidden: true,
              blockTimeSecs: secs(now).toInt(),
              payees: [
                rust.SpendPayee(address: _to(4), amountZat: zat(4.2)),
                rust.SpendPayee(amountZat: zat(2)),
              ],
            ),
          ],
          policy: policyNow(),
        ),
        path: '/unapproved',
      ),
      link('08-link-no-amount', [
        payments_api.ScannedPayment(
          address: fullAddress,
          amountZat: BigInt.zero,
          memo: '',
          label: 'Zcash Community Grants',
          message: 'Second milestone of the shielded multisig work, thank you',
        ),
      ]),
      link('08-link-memo', [
        payments_api.ScannedPayment(
          address: fullAddress,
          amountZat: zat(12.5),
          memo: 'Invoice 2041, due at the end of the month',
          label: 'Studio',
          message: '',
        ),
      ]),
      link('08-link-many', [
        for (var n = 1; n <= 3; n++)
          payments_api.ScannedPayment(
            address: _to(n),
            amountZat: zat(n),
            memo: 'Invoice $n',
            label: '',
            message: '',
          ),
      ]),
      DeskShot(
        '09-backup-wrong-word',
        signersWith,
        path: '/export',
        act: _then([
          _press('I saved them'),
          (t) async {
            for (var i = 0; i < 3; i++) {
              await t.enterText(find.byType(EditableText).at(i), 'zebra');
            }
          },
        ]),
      ),
      DeskShot('09-backup-old-history', () {
        return deskWith(
          relayError: const ZafeError(
            kind: ZafeErrorKind.logCopyInvalid,
            message: 'copy',
            endpoint: ZafeEndpoint.relay,
          ),
        );
      }, path: '/export'),
      DeskShot(
        '10-locked-waits',
        deskWith,
        act: (tester) async {
          await _over(
            DeskLockScreen(check: (_) async => (UnlockResult.wrong, null)),
          )(tester);
          for (var i = 0; i < 5; i++) {
            await tester.enterText(find.byType(EditableText).last, 'guess$i');
            await settleDesk(tester);
            await _press('Unlock')(tester);
          }
        },
      ),
      DeskShot(
        '10-locked-busy',
        deskWith,
        act: _over(const DeskLockScreen(busy: true)),
      ),
      DeskShot(
        '10-locked-message',
        deskWith,
        act: _over(
          DeskLockScreen(
            check: (_) async => (UnlockResult.wrong, null),
            message: 'Couldn\'t open the saved keys. Try again.',
          ),
        ),
      ),
      DeskShot(
        '11-home-amounts-hidden',
        () => deskWith(items: [asked, waiting, ...sentTwo], hideAmounts: true),
      ),
      DeskShot(
        '11-activity-amounts-hidden',
        () => deskWith(items: [asked, waiting, ...sentTwo], hideAmounts: true),
        path: '/activity',
      ),
      DeskShot(
        '11-payment-amounts-hidden',
        () => deskWith(items: [asked, waiting, ...sentTwo], hideAmounts: true),
        path: '/proposal/a',
      ),
      DeskShot(
        '12-history-not-got',
        () => deskWith(
          relayError: const ZafeError(
            kind: ZafeErrorKind.logCopyInvalid,
            message: 'copy',
            endpoint: ZafeEndpoint.relay,
          ),
        ),
        path: '/status',
        act: (t) async {
          _proposals(t).refuseHistory = StateError('no');
          await _press('Get history again')(t);
        },
      ),
      DeskShot(
        '13-server-away-hours',
        () {
          FakeApi.relayAnswers = const RelayCheck(
            tooOld: false,
            relayApiVersion: 2,
            push: true,
            createTokenRequired: false,
            maxMembers: 10,
            deliveryRetentionDays: 30,
          );
          FakeApi.relayDownSince = BigInt.from(
            DateTime.now()
                    .subtract(const Duration(hours: 9))
                    .millisecondsSinceEpoch ~/
                1000,
          );
          return [
            ...deskWith(relayError: relayDownError),
            serverOf('server.dao.org'),
            serverDownProvider.overrideWith(_Down.new),
          ];
        },
        path: '/status',
        act: wait,
      ),
      DeskShot(
        '14-moving-status',
        () => [
          ...deskWith(relayError: relayDownError),
          serverOf('server.zafe.cash'),
          relayMoveProvider.overrideWith(_Moving.new),
        ],
        path: '/status',
      ),
      DeskShot(
        '15-lock-hint',
        deskWith,
        act: (t) async {
          await t.runAsync(() => VaultSummaries.write(vaultId, actionable: 1));
          await _over(
            DeskLockScreen(check: (_) async => (UnlockResult.wrong, null)),
          )(t);
          await wait(t);
        },
      ),
    ]);
  });
}
