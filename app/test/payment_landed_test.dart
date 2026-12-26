import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/storage/payment_tries.dart';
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
  var never = false;

  @override
  Future<String> crateApiVaultOpsProposePaymentAsQuoted({
    required rust.VaultSource source,
    required String lightwalletdUrl,
    required List<rust.PaymentInput> payments,
    required rust.PaymentQuote quote,
  }) async {
    proposals++;
    onPropose?.call();
    if (never) return Completer<String>().future;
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

  var before = <rust.PastPayment>[];

  @override
  Future<rust.SentBefore> crateApiVaultOpsSentBeforeMemberChanges({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) async => rust.SentBefore(payments: before, unlogged: const []);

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
    PaymentTries.forgetWhatIsInMemory();
    FakeApi.keptLinks.clear();
    api
      ..log = []
      ..canRead = true
      ..fails = _offline
      ..proposals = 0
      ..onPropose = null
      ..never = false
      ..before = [];
  });

  rust.ProposalInfo mine(String id, {DateTime? asked, num amount = 80}) =>
      pay(id, author: me, approvals: [me], asked: asked ?? now, amount: amount);

  final payments = [
    rust.PaymentInput(address: payee, amountZat: zat(80), memo: 'Q1 grants'),
  ];

  Future<String> Function() proposer({List<rust.PaymentInput>? paying}) {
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
    return () async =>
        (await c
                .read(proposalsProvider.notifier)
                .proposePayment(paying ?? payments, quote: quoteOf()))
            .id;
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

  Future<void> failUnclear(Future<String> Function() propose) async {
    api.canRead = false;
    await expectLater(propose(), throwsA(_offline));
    api
      ..canRead = true
      ..fails = null;
  }

  rust.ProposalInfo at(
    rust.ProposalStage stage, {
    int? mayGoOutUntil,
    rust.ServerDoubt? doubt,
    DateTime? asked,
  }) => pay(
    'first',
    author: me,
    approvals: [me, maya],
    asked: asked ?? now,
    stage: stage,
    mayGoOutUntil: mayGoOutUntil,
    doubt: doubt,
  );

  const provesNothingLeaves = {
    rust.ProposalStage.cancelled,
    rust.ProposalStage.lost,
    rust.ProposalStage.expired,
  };

  for (final stage in rust.ProposalStage.values) {
    final isOver = provesNothingLeaves.contains(stage);
    test('a retry ${isOver ? 'pays anew' : 'opens the first'} when it is '
        '${stage.name}', () async {
      final propose = proposer();
      await failUnclear(propose);
      api.log = [at(stage)];
      expect(await propose(), isOver ? 'fresh' : 'first');
      expect(api.proposals, isOver ? 2 : 1);
    });
  }

  for (final stage in provesNothingLeaves) {
    test('${stage.name} proves nothing while one server says it', () async {
      final propose = proposer();
      await failUnclear(propose);
      api.log = [at(stage, mayGoOutUntil: 900)];
      expect(await propose(), 'first');
    });
  }

  test('an unclear try outlives the app', () async {
    await failUnclear(proposer());
    api.log = [at(rust.ProposalStage.sent)];
    PaymentTries.forgetWhatIsInMemory();
    expect(await proposer()(), 'first');
    expect(api.proposals, 1);
  });

  test('a try the app never heard back from is known after a restart', () {
    api.never = true;
    unawaited(proposer()());
    return pumpEventQueue().then((_) async {
      PaymentTries.forgetWhatIsInMemory();
      api
        ..never = false
        ..fails = null
        ..log = [at(rust.ProposalStage.open)];
      expect(await proposer()(), 'first');
      expect(api.proposals, 1);
    });
  });

  test('a payment that left before the signers changed counts too', () async {
    final propose = proposer();
    await failUnclear(propose);
    api.before = [
      rust.PastPayment(
        kind: rust.PastKind.paid,
        proposal: at(rust.ProposalStage.sent),
        feeZat: BigInt.from(1000),
      ),
    ];
    expect(await propose(), 'first');
  });

  test('another payment in between does not settle an unclear one', () async {
    await failUnclear(proposer());
    expect(
      await proposer(
        paying: [
          rust.PaymentInput(address: payee, amountZat: zat(5), memo: ''),
        ],
      )(),
      'fresh',
    );
    api.log = [at(rust.ProposalStage.sending)];
    expect(await proposer()(), 'first');
  });

  test('an opened payment settles the try: the next one is new', () async {
    final propose = proposer();
    await failUnclear(propose);
    api.log = [at(rust.ProposalStage.sent)];
    expect(await propose(), 'first');
    expect(await propose(), 'fresh');
  });

  test('a clear refusal is not an unclear try', () async {
    final propose = proposer();
    api.fails = const ZafeError(
      kind: ZafeErrorKind.quoteChanged,
      message: 'changed',
      endpoint: ZafeEndpoint.relay,
    );
    await expectLater(propose(), throwsA(api.fails!));
    api
      ..fails = null
      ..log = [at(rust.ProposalStage.sent)];
    expect(await propose(), 'fresh');
  });

  test('the tries of one vault stay with it', () async {
    await failUnclear(proposer());
    expect(FakeApi.keptLinks.keys, contains('zafe_vault_${vaultId}_tries'));
    final asked = [(payee, zat(80), 'Q1 grants')];
    expect(await PaymentTries.unsettled(vaultId, asked), isNotNull);
    expect(await PaymentTries.unsettled('other', asked), isNull);
  });
}
