import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/providers/policy_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/received_provider.dart';
import 'package:zafe/src/providers/sent_before_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/payees.dart' show PayeeBook;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';

import 'support/fakes.dart' show FakeApi, policyOf, vaultId;
import 'support/payments.dart';

final _seenAt = DateTime(2026, 12, 21, 9);

class _Api extends FakeApi {
  bool online = false;

  Future<T> _live<T>(T value) async => online
      ? value
      : throw const ZafeError(
          kind: ZafeErrorKind.network,
          message: 'no connection',
          endpoint: ZafeEndpoint.lightwalletd,
        );

  @override
  Future<rust.LastSeen?> crateApiVaultOpsLastSeen({
    required rust.VaultSource source,
  }) async => rust.LastSeen(
    payees: const PayeeBook(known: []),
    atSecs: secs(_seenAt),
    balance: _balance(100),
    proposals: [pay('stored')],
    received: [_received('stored')],
    policy: _policy,
    sentBefore: rust.SentBefore(
      payments: [
        rust.PastPayment(
          kind: rust.PastKind.paid,
          proposal: pay('stored-before', stage: rust.ProposalStage.sent),
          feeZat: zat(0.0001),
        ),
      ],
      unlogged: const [],
    ),
  );

  @override
  Future<rust.Balance> crateApiVaultOpsVaultBalance({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) => _live(_balance(70));

  @override
  Future<List<rust.ReceivedInfo>> crateApiVaultOpsReceivedPayments({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) => _live([_received('live')]);

  @override
  Future<rust.PolicyInfo> crateApiVaultOpsVaultPolicy({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) => _live(_policy);

  @override
  Future<rust.SentBefore> crateApiVaultOpsSentBeforeMemberChanges({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) => _live(const rust.SentBefore(payments: [], unlogged: []));
}

final _policy = rust.PolicyInfo(
  height: tipHeight,
  now: policyOf(50),
  countedZat: BigInt.zero,
  changes: const [],
);

rust.Balance _balance(num zec) => rust.Balance(
  height: tipHeight,
  tipTimeSecs: secs(now),
  spendableZat: zat(zec),
  heldZat: BigInt.zero,
  totalZat: zat(zec),
);

rust.ReceivedInfo _received(String id) => rust.ReceivedInfo(
  txid: id,
  amountZat: zat(1),
  minedHeight: tipHeight,
  blockTimeSecs: 0,
  confirmations: 1,
  memo: '',
  isCoinbase: false,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _Api();
  final support = Directory.systemTemp.createTempSync('zafe-last-seen');

  setUpAll(() {
    RustLib.initMock(api: api);
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => support.path,
        );
    File('${support.path}/vaults/$vaultId/summary.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        jsonEncode({'syncedAt': DateTime(2026, 12, 20).millisecondsSinceEpoch}),
      );
  });
  tearDownAll(() => support.deleteSync(recursive: true));

  test('opens with what this phone last saw, then the live state', () async {
    final container = ProviderContainer(
      overrides: [
        vaultBootstrapProvider.overrideWithValue(
          VaultBootstrap(
            activeId: vaultId,
            vaults: [
              StoredVault(
                id: vaultId,
                identity: Uint8List(32),
                material: Uint8List(32),
              ),
            ],
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(proposalsProvider, (_, _) {});
    container.listen(receivedProvider, (_, _) {});
    container.listen(policyProvider, (_, _) {});
    container.listen(sentBeforeProvider, (_, _) {});

    await container.read(vaultProvider.notifier).sync();
    await pumpEventQueue();
    final offline = container.read(vaultProvider);
    expect(offline.syncError, isNotNull);
    expect(offline.balance!.totalZat, zat(100));
    expect(offline.syncedAt[vaultId], _seenAt);
    expect(container.read(proposalsProvider).items.single.id, 'stored');
    expect(container.read(receivedProvider).items.single.txid, 'stored');
    expect(container.read(policyProvider).value?.now?.limitZat, zat(50));
    expect(container.read(sentBeforeProvider).loaded, isFalse);
    expect(
      container.read(sentBeforeProvider).payments.single.proposal.id,
      'stored-before',
    );

    api.online = true;
    await container.read(vaultProvider.notifier).sync();
    await pumpEventQueue();
    final live = container.read(vaultProvider);
    expect(live.syncError, isNull);
    expect(live.balance!.totalZat, zat(70));
    expect(live.syncedAt[vaultId]!.isAfter(_seenAt), isTrue);
    expect(container.read(receivedProvider).items.single.txid, 'live');
  });
}
