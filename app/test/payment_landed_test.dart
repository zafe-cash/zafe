import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/providers/chain_clock_provider.dart';
import 'package:zafe/src/providers/endpoints_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/vault_log.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';

import 'support/fakes.dart';
import 'support/payments.dart';

const _offline = ZafeError(
  kind: ZafeErrorKind.networkTimeout,
  message: 'no answer',
  endpoint: ZafeEndpoint.relay,
);

class _Api extends FakeApi {
  var log = <rust.ProposalInfo>[];
  var canRead = true;
  Object? fails = _offline;
  var proposals = 0;
  void Function()? onPropose;

  @override
  Future<String> crateApiVaultOpsProposePaymentAsQuoted({
    required rust.VaultSource source,
    required String lightwalletdUrl,
    required List<rust.PaymentInput> payments,
    required rust.PaymentQuote quote,
  }) async {
    proposals++;
    onPropose?.call();
    if (fails case final e?) throw e;
    return 'fresh';
  }

  @override
  Future<VaultLog> crateApiVaultLogLoadVaultLog({
    required List<int> seeds,
    required List<int> material,
  }) async => canRead
      ? const VaultLog(
          newerVersionEntries: 0,
          sharedNames: [],
          backedUp: [],
          moves: [],
        )
      : throw _offline;

  @override
  Future<List<rust.ProposalInfo>> crateApiVaultOpsListProposals({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) async => log;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _Api();
  setUpAll(() => RustLib.initMock(api: api));
  setUp(() {
    emptyPreferences();
    api
      ..log = []
      ..canRead = true
      ..fails = _offline
      ..proposals = 0
      ..onPropose = null;
  });

  rust.ProposalInfo mine(String id, {DateTime? asked, num amount = 80}) =>
      pay(id, author: me, approvals: [me], asked: asked ?? now, amount: amount);

  final payments = [
    rust.PaymentInput(address: payee, amountZat: zat(80), memo: 'Q1 grants'),
  ];

  Future<String> Function() proposer() {
    final c = ProviderContainer(
      overrides: [
        vaultProvider.overrideWith(() => FakeVault(FakeVaultState())),
        endpointsProvider.overrideWith(FakeEndpoints.new),
        nowProvider.overrideWithValue(
          () => now.add(const Duration(milliseconds: 900)),
        ),
      ],
    );
    addTearDown(c.dispose);
    addTearDown(() => pumpEventQueue(times: 300));
    return () => c
        .read(proposalsProvider.notifier)
        .proposePayment(payments, quote: quoteOf());
  }

  test('a payment that landed behind a lost answer opens', () async {
    api.onPropose = () => api.log = [mine('landed')];
    expect(await proposer()(), 'landed');
    expect(api.proposals, 1);
  });

  test('a retry reads the log first when it could not before', () async {
    api
      ..canRead = false
      ..onPropose = () => api.log = [mine('landed')];
    final propose = proposer();
    await expectLater(propose(), throwsA(_offline));
    api.fails = null;
    await expectLater(
      propose(),
      throwsA(_offline),
      reason: 'nothing is proposed again while the log can\'t be read',
    );
    expect(api.proposals, 1);
    api
      ..canRead = true
      ..fails = null;
    expect(await propose(), 'landed');
    expect(api.proposals, 1, reason: 'never proposed twice');
  });

  test('an earlier payment that looks the same is not taken for it', () async {
    api.log = [
      mine('old', asked: now.subtract(const Duration(days: 1))),
      mine('other', amount: 81),
      pay('theirs', asked: now),
    ];
    final propose = proposer();
    await expectLater(propose(), throwsA(_offline));
    api.fails = null;
    expect(await propose(), 'fresh');
  });

  test('the same payment twice on purpose is two payments', () async {
    api
      ..fails = null
      ..log = [mine('first')];
    expect(await proposer()(), 'fresh');
  });
}
