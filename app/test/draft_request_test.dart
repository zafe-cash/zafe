import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/full_address_viewer.dart';
import 'package:zafe/src/features/scan/qr_scan_screen.dart';
import 'package:zafe/src/features/send/payment_link.dart';
import 'package:zafe/src/features/send/payment_request_screen.dart';
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/payments.dart' as rust;
import 'package:zafe/src/rust/api/vault.dart' as rust_vault;
import 'package:zafe/src/rust/api/vault_ops.dart' as ops;
import 'package:zafe/src/rust/frb_generated.dart';

const _vaultId = 'aa';
const _address = 'u1draftaddress';

rust.ScannedRequest _request({int payments = 1}) => rust.ScannedRequest(
  payments: [
    for (var i = 0; i < payments; i++)
      rust.ScannedPayment(
        address: _address,
        amountZat: BigInt.from(1250000000),
        memo: '',
        label: '',
        message: '',
      ),
  ],
  problem: '',
);

class _Api implements RustLibApi {
  @override
  rust.ScannedRequest crateApiPaymentsParsePaymentRequest({
    required String networkName,
    required String text,
  }) => _request();

  @override
  rust_vault.VaultSummary crateApiVaultVaultSummary({
    required List<int> material,
  }) => const rust_vault.VaultSummary(
    vaultId: _vaultId,
    name: 'Ops fund',
    network: 'regtest',
    threshold: 2,
    members: ['a', 'b', 'c'],
  );

  final store = <String, String>{};

  @override
  Future<String?> crateApiDesktopStoreDesktopStoreRead({
    required String key,
  }) async => store[key];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Vault extends VaultNotifier {
  @override
  VaultState build() => VaultState(
    vaults: [
      StoredVault(
        id: _vaultId,
        identity: Uint8List(32),
        material: Uint8List(8),
      ),
    ],
    activeId: _vaultId,
  );
}

ops.Balance _balance(int zat) => ops.Balance(
  height: 1,
  tipTimeSecs: BigInt.zero,
  spendableZat: BigInt.from(zat),
  heldZat: BigInt.zero,
  totalZat: BigInt.from(zat),
);

class _TwoVaults extends VaultNotifier {
  void hold(int first) => state = _with(first);

  VaultState _with(int first) => VaultState(
    vaults: [
      for (final id in [_vaultId, 'bb'])
        StoredVault(id: id, identity: Uint8List(32), material: Uint8List(8)),
    ],
    activeId: _vaultId,
    balances: {_vaultId: _balance(first), 'bb': _balance(9000000000)},
  );

  @override
  VaultState build() => _with(9000000000);
}

void main() {
  setUpAll(() => RustLib.initMock(api: _Api()));
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'a draft opened at minute 9 is refused on Continue at minute 11',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final created = DateTime(2026, 12, 8, 14);
      var now = created.add(const Duration(minutes: 9));
      final pushed = <String>[];
      final router = GoRouter(
        initialLocation: '/request',
        routes: [
          GoRoute(
            path: '/home',
            builder: (_, _) {
              pushed.add('/home');
              return const SizedBox.shrink();
            },
          ),
          GoRoute(
            path: '/send',
            builder: (_, _) {
              pushed.add('/send');
              return const SizedBox.shrink();
            },
          ),
          GoRoute(
            path: '/request',
            builder: (_, _) => PaymentRequestScreen(
              clock: () => now,
              link: PendingPaymentLink(
                'zcash:$_address?amount=12.5',
                created,
                draft: LinkedDraft(
                  id: 'request',
                  cursor: BigInt.one,
                  vaultId: _vaultId,
                  expiresAt: created.add(const Duration(minutes: 10)),
                  from: 'From your computer',
                ),
              ),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [vaultProvider.overrideWith(_Vault.new)],
          child: MaterialApp.router(
            routerConfig: router,
            builder: (_, child) =>
                AppTheme(data: AppThemeData.light, child: child!),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('From your computer'), findsOneWidget);
      await tester.tap(find.text('The address and amount are what I expect'));
      await tester.pump();
      now = created.add(const Duration(minutes: 11));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(pushed, isEmpty, reason: 'nothing is proposed from a stale draft');
      expect(find.text('This draft can\'t be paid'), findsOneWidget);
      expect(find.text(kDraftExpiredMessage), findsOneWidget);
    },
  );

  testWidgets('a request already checked never moves to another vault', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final vaults = _TwoVaults();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [vaultProvider.overrideWith(() => vaults)],
        child: MaterialApp(
          home: AppTheme(
            data: AppThemeData.light,
            child: PaymentRequestScreen(
              link: PendingPaymentLink(
                'zcash:$_address?amount=12.5',
                DateTime.now(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    String? selected() => tester
        .widget<PaymentRequestView>(find.byType(PaymentRequestView))
        .selectedId;
    await tester.tap(find.textContaining('I know who sent this'));
    await tester.pump();
    vaults.hold(1);
    await tester.pump();
    expect(selected(), _vaultId);
  });

  test('a scanned amount opens Payment request only with no batch started', () {
    final scanned = ScannedRecipient(raw: 'zcash:x', request: _request());
    expect(scanOpensRequest(scanned, added: 0), isTrue);
    expect(
      scanOpensRequest(scanned, added: 2),
      isFalse,
      reason: 'a batch in progress keeps the scan',
    );
    final bare = ScannedRecipient(
      raw: _address,
      request: rust.ScannedRequest(
        payments: [
          rust.ScannedPayment(
            address: _address,
            amountZat: BigInt.zero,
            memo: '',
            label: '',
            message: '',
          ),
        ],
        problem: '',
      ),
    );
    expect(scanOpensRequest(bare, added: 0), isFalse);
  });

  testWidgets('a draft with several payments keeps the count in its heading', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: AppTheme(
          data: AppThemeData.light,
          child: PaymentRequestView(
            from: 'From your computer',
            payments: _request(payments: 3).payments,
            problem: '',
            vaults: const [
              PayFromVault(
                id: _vaultId,
                name: 'Ops fund',
                threshold: 2,
                members: 3,
              ),
            ],
            selectedId: _vaultId,
            onSelect: (_) {},
            confirmed: false,
            onConfirm: () {},
            onContinue: () {},
            onDecline: () {},
          ),
        ),
      ),
    );
    expect(find.text('From your computer (3)'), findsOneWidget);
    expect(find.byType(FullAddressText), findsNWidgets(3));
    expect(find.textContaining('12.50'), findsAtLeastNWidgets(3));
  });
}
