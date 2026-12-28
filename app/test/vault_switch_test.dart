import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override, ProviderListenable;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/storage/my_name.dart';
import 'package:zafe/src/core/storage/vault_summaries.dart';
import 'package:zafe/src/providers/chain_clock_provider.dart';
import 'package:zafe/src/providers/vault_reads.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/features/backup/backup_prompt_screen.dart'
    show backupStatusProvider;
import 'package:zafe/src/features/home/home_screen.dart';
import 'package:zafe/src/features/link/link_records.dart';
import 'package:zafe/src/features/proposals/activity_screen.dart';
import 'package:zafe/src/features/proposals/past_words.dart';
import 'package:zafe/src/features/send/send_screen.dart';
import 'package:zafe/src/notifications/notification_primer.dart';
import 'package:zafe/src/providers/device_lock_provider.dart';
import 'package:zafe/src/providers/zec_price_provider.dart';
import 'package:zafe/src/services/app_update.dart';
import 'package:zafe/src/providers/linked_computers_provider.dart';
import 'package:zafe/src/providers/member_changes_provider.dart';
import 'package:zafe/src/providers/policy_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/received_provider.dart';
import 'package:zafe/src/providers/relay_move_provider.dart';
import 'package:zafe/src/providers/sent_before_provider.dart';
import 'package:zafe/src/providers/unapproved_spends_provider.dart';
import 'package:zafe/src/providers/vault_address_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/link.dart' as link_api;
import 'package:zafe/src/providers/member_names_provider.dart';
import 'package:zafe/src/rust/api/members.dart' as members_api;
import 'package:zafe/src/rust/api/names.dart' as rust_names;
import 'package:zafe/src/rust/api/payments.dart' as rust;
import 'package:zafe/src/rust/api/relay_move.dart' as move_api;
import 'package:zafe/src/rust/api/vault.dart' as rust;
import 'package:zafe/src/rust/api/vault_log.dart' as rust;
import 'package:zafe/src/rust/api/payees.dart' show PayeeBook;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';

import 'support/fakes.dart';
import 'support/payments.dart';

rust.SentBefore sentBefore(int n) => n == 1
    ? const rust.SentBefore(payments: [], unlogged: [])
    : rust.SentBefore(
        payments: [
          for (final (kind, p) in [
            (rust.PastKind.paid, pay('p$n', stage: rust.ProposalStage.sent)),
            (
              rust.PastKind.movedToNewSigners,
              pay(
                'move',
                stage: rust.ProposalStage.sent,
                payments: const [],
                settled: DateTime(2026, 12, 21, 9),
              ),
            ),
            (
              rust.PastKind.cancelled,
              pay(
                'stopped',
                amount: 7,
                memo: 'Venue deposit',
                stage: rust.ProposalStage.cancelled,
                canceller: maya,
                settled: DateTime(2026, 12, 20, 9),
              ),
            ),
            (
              rust.PastKind.paid,
              pay(
                'paid',
                amount: 11,
                memo: 'Audit',
                stage: rust.ProposalStage.sent,
                settled: DateTime(2026, 12, 18, 9),
              ),
            ),
          ])
            rust.PastPayment(kind: kind, proposal: p, feeZat: zat(0.0001)),
        ],
        unlogged: [
          rust.UnloggedSpend(
            txid: 'gone',
            leftZat: zat(3),
            minedHeight: heightAt(DateTime(2026, 12, 19, 9)),
            blockTimeSecs: 0,
            confirmations: 9,
            isUnapproved: false,
          ),
        ],
      );

class _Api extends FakeApi {
  final held = <int, Completer<void>>{};
  final offline = <int>{};
  final attested = <int>[];
  final watched = <int>[];
  List<String> backedUp = [me];
  Uint8List? moved;
  var failedAttests = 0;
  final spoken = <String>[];
  rust.HeightCheck check = rust.HeightCheck.fits;
  List<members_api.JoinerInfo> joiners = const [];
  bool relayDown = false;
  bool serverBusy = false;

  void reset() {
    held.clear();
    kept.clear();
    offline.clear();
    attested.clear();
    watched.clear();
    backedUp = [me];
    moved = null;
    failedAttests = 0;
    spoken.clear();
    check = rust.HeightCheck.fits;
    joiners = const [];
    relayDown = false;
  }

  final kept = <String, String>{};

  @override
  Future<String?> crateApiDesktopStoreDesktopStoreRead({
    required String key,
  }) async => kept[key];

  @override
  Future<void> crateApiDesktopStoreDesktopStoreWrite({
    required String key,
    required String value,
  }) async => kept[key] = value;

  @override
  Future<void> crateApiDesktopStoreDesktopStoreDelete({
    required String key,
  }) async => kept.remove(key);

  Future<T> _of<T>(List<int> bytes, T Function(int n) answer) async {
    final n = bytes.first;
    if (held[n] case final gate?) await gate.future;
    if (offline.contains(n)) throw offlineError;
    return answer(n);
  }

  @override
  rust.VaultSummary crateApiVaultVaultSummary({required List<int> material}) =>
      rust.VaultSummary(
        vaultId: switch (material.first) {
          2 => 'next',
          3 => 'third',
          _ => vaultId,
        },
        name: 'Grants',
        network: 'main',
        threshold: 2,
        members: members3,
      );

  @override
  Future<rust.VaultLog> crateApiVaultLogLoadVaultLog({
    required List<int> seeds,
    required List<int> material,
  }) => _of(
    material,
    (n) => rust.VaultLog(
      newerVersionEntries: 0,
      sharedNames: const [],
      backedUp: backedUp,
      moves: const [],
      updatedMaterial: n == 1 ? moved : null,
    ),
  );

  @override
  Future<void> crateApiVaultLogAttestBackup({
    required List<int> seeds,
    required List<int> material,
  }) async {
    attested.add(material.first);
    if (failedAttests > 0) {
      failedAttests--;
      throw offlineError;
    }
    backedUp = [me];
  }

  @override
  Future<List<rust.ProposalInfo>> crateApiVaultOpsListProposals({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) => _of(source.bytes, (n) {
    if (relayDown) throw relayDownError;
    if (serverBusy) throw relayBusyError;
    return [pay('p$n', stage: rust.ProposalStage.sent)];
  });

  @override
  Future<rust.ChainClockInfo> crateApiVaultOpsChainClock({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) => _of(
    source.bytes,
    (n) => rust.ChainClockInfo(
      check: check,
      serverHeight: tipHeight + n,
      height: tipHeight,
      waitsFromHeight: tipHeight,
      readToHeight: tipHeight + n,
    ),
  );

  @override
  Future<PayeeBook> crateApiVaultOpsPayeeBook({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) async => const PayeeBook(known: []);

  @override
  Future<rust.EarlierPayments> crateApiVaultOpsPaymentsBeforeMemberChanges({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) => _of(
    source.bytes,
    (n) => rust.EarlierPayments(
      isKnown: true,
      isUnread: false,
      payments: [
        rust.EarlierPayment(
          address: 'earlier$n',
          amountZat: zat(1),
          minedHeight: 10,
          blockTimeSecs: 0,
        ),
      ],
    ),
  );

  @override
  Future<List<rust_names.SignerName>> crateApiMembersJoinerNames({
    required rust.VaultSource source,
    required String changeId,
  }) => _of(
    source.bytes,
    (_) => const [rust_names.SignerName(keyHex: nina, name: 'Nina')],
  );

  @override
  Future<String> crateApiVaultOpsVaultAddress({
    required rust.VaultSource source,
    required bool savedHere,
    required String lightwalletdUrl,
  }) => _of(source.bytes, (n) => 't3vault$n');

  @override
  Future<List<members_api.MemberChangeInfo>> crateApiMembersMemberChanges({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) => _of(source.bytes, (n) {
    if (serverBusy) throw relayBusyError;
    return [change('c$n', joiners: joiners)];
  });

  @override
  Future<List<members_api.LateCoinsInfo>> crateApiMembersLateCoins({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) => _of(source.bytes, (_) => const []);

  @override
  Future<rust.SentBefore> crateApiVaultOpsSentBeforeMemberChanges({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) => _of(source.bytes, sentBefore);

  @override
  Future<int> crateApiVaultChainTip({required String lightwalletdUrl}) async =>
      tipHeight;

  @override
  Future<rust.LastSeen?> crateApiVaultOpsLastSeen({
    required rust.VaultSource source,
  }) async => !relayDown
      ? null
      : rust.LastSeen(
          payees: const PayeeBook(known: []),
          balance: rust.Balance(
            height: tipHeight,
            tipTimeSecs: secs(now),
            spendableZat: zat(100),
            heldZat: BigInt.zero,
            totalZat: zat(100),
          ),
          proposals: [
            pay('p1', stage: rust.ProposalStage.cancelling, canceller: me),
          ],
          received: const [],
          sentBefore: sentBefore(2),
          policy: rust.PolicyInfo(
            height: tipHeight,
            countedZat: BigInt.zero,
            changes: const [],
          ),
        );

  @override
  Future<rust.CancelResult> crateApiVaultOpsCancelProposal({
    required rust.VaultSource source,
    required String lightwalletdUrl,
    required String proposalId,
  }) async => const rust.CancelResult(missingSignatures: 0);

  @override
  Future<int> crateApiMembersSayMyName({
    required List<int> seeds,
    required String invite,
    required String stateDir,
    required String name,
  }) async {
    spoken.add(name);
    if (spoken.length == 1) throw offlineError;
    return 2;
  }

  @override
  Future<rust.Balance> crateApiVaultOpsVaultBalance({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) => _of(
    source.bytes,
    (n) => rust.Balance(
      height: tipHeight,
      tipTimeSecs: secs(now),
      spendableZat: zat(n * 100),
      heldZat: BigInt.zero,
      totalZat: zat(n * 100),
    ),
  );

  @override
  Future<List<rust.ReceivedInfo>> crateApiVaultOpsReceivedPayments({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) => _of(
    source.bytes,
    (n) => [
      rust.ReceivedInfo(
        txid: 'r$n',
        amountZat: zat(1),
        minedHeight: tipHeight - 100,
        blockTimeSecs: 0,
        confirmations: 100,
        memo: '',
        isCoinbase: false,
      ),
    ],
  );

  @override
  Future<List<rust.UnapprovedSpendDetail>>
  crateApiVaultOpsUnapprovedSpendDetails({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) => _of(source.bytes, (n) => [spent('s$n', minedHeight: tipHeight)]);

  @override
  Future<rust.PolicyInfo> crateApiVaultOpsVaultPolicy({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) => _of(
    source.bytes,
    (n) => rust.PolicyInfo(
      height: tipHeight,
      now: policyOf(n),
      countedZat: BigInt.zero,
      changes: const [],
    ),
  );

  @override
  Future<rust.PaymentQuote> crateApiVaultOpsQuotePayment({
    required rust.VaultSource source,
    required String lightwalletdUrl,
    required List<rust.PaymentInput> payments,
  }) => _of(
    source.bytes,
    (n) => quoteOf(sendsAt: n == 1 ? heightAt(goesOut) : null),
  );

  @override
  Future<move_api.RelayMoveStatus?> crateApiRelayMoveRelayMoveStatus({
    required List<int> seeds,
    required List<int> material,
  }) => _of(
    material,
    (n) => move_api.RelayMoveStatus(
      relayUrl: '',
      host: 'relay$n',
      link: '',
      moverHex: me,
      mine: true,
      arrived: const [],
      needed: 2,
      members: 3,
      thisPhoneArrived: true,
      expired: false,
      cancelled: false,
      switched: false,
      movedElsewhere: false,
    ),
  );

  @override
  Future<move_api.RelayMoveNotice?> crateApiRelayMoveRelayMoveNotice({
    required List<int> seeds,
    required List<int> material,
  }) => _of(material, (_) => null);

  @override
  Future<List<link_api.LinkedComputer>> crateApiLinkLinkedComputers({
    required List<int> seeds,
    required List<int> material,
  }) => _of(
    material,
    (n) => [
      link_api.LinkedComputer(
        readerHex: 'reader$n',
        grantedDay: 1,
        lastSeenDay: 1,
        revoked: false,
      ),
    ],
  );

  @override
  Future<List<link_api.LinkDraft>> crateApiLinkLinkDrafts({
    required List<int> seeds,
    required List<int> material,
    required List<String> readers,
    required bool clean,
  }) => _of(
    material,
    (n) => [
      link_api.LinkDraft(
        id: '$n',
        cursor: BigInt.from(n),
        readerHex: 'mine',
        uri: 'zcash:draft$n',
        createdAt: BigInt.zero,
        expiresAt: BigInt.from(1 << 40),
      ),
    ],
  );

  @override
  Future<Uint8List?> crateApiMembersFollowMemberChange({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) async => Uint8List.fromList([2]);

  @override
  rust.ScannedRequest crateApiPaymentsParsePaymentRequest({
    required String networkName,
    required String text,
  }) => rust.ScannedRequest(
    payments: [
      rust.ScannedPayment(
        address: payee,
        amountZat: zat(1),
        memo: '',
        label: '',
        message: '',
      ),
    ],
    problem: '',
  );

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName.toString().contains('WatchVault') &&
        invocation.namedArguments[#material] is List<int>) {
      watched.add((invocation.namedArguments[#material] as List<int>).first);
    }
    return super.noSuchMethod(invocation);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _Api();
  var following = 0;
  final support = Directory.systemTemp.createTempSync('zafe-switch');

  setUpAll(() {
    RustLib.initMock(api: api);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => support.path,
        );
  });
  setUp(() {
    following = 0;
    api.reset();
    SharedPreferences.setMockInitialValues({kNotificationsPrimedKey: true});
    FlutterSecureStorage.setMockInitialValues({});
    ZafeSecureStore.instance.forgetTurns();
  });
  tearDownAll(() => support.deleteSync(recursive: true));

  Map<String, Object?> shown(ProviderContainer c) => {
    'proposals': c.read(proposalsProvider).items.firstOrNull?.id,
    'balance': c.read(vaultProvider).balance?.totalZat,
    'changes': c.read(memberChangesProvider).changes.firstOrNull?.id,
    'received': c.read(receivedProvider).items.firstOrNull?.txid,
    'spends': c.read(unapprovedSpendsProvider).firstOrNull?.txid,
    'policy': c.read(policyProvider).value?.now?.limitZat,
    'server move': c.read(relayMoveProvider).status?.host,
    'computers': c.read(linkedComputersProvider).unknown.firstOrNull?.reader,
    'drafts': c.read(linkDraftsProvider).firstOrNull?.uri,
    'address': c.read(vaultAddressProvider).value,
  };

  Map<String, Object?> about(int n) => {
    'proposals': 'p$n',
    'balance': zat(n * 100),
    'changes': 'c$n',
    'received': 'r$n',
    'spends': 's$n',
    'policy': zat(n),
    'server move': 'relay$n',
    'computers': 'reader$n',
    'drafts': 'zcash:draft$n',
    'address': 't3vault$n',
  };

  Future<void> until(ProviderContainer c, Map<String, Object?> wanted) async {
    bool isThere() =>
        mapEquals(shown(c), wanted) &&
        (api.held.isNotEmpty ||
            following == 0 && !c.read(vaultProvider).syncing);
    for (var i = 0; i < 1000 && !isThere(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await pumpEventQueue(times: 50);
    expect(shown(c), wanted);
  }

  Future<void> settled(bool Function() isDone) async {
    for (var i = 0; i < 1000 && !isDone(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await pumpEventQueue(times: 50);
  }

  Future<ProviderContainer> open({List<Override> overrides = const []}) async {
    final store = ZafeSecureStore.instance;
    await store.add(id: vaultId, identity: Uint8List(32), invite: 'zafe');
    await store.change((keys) => keys.writeMaterial(vaultId, [1], over: null));
    await LinkRecords.put(
      vaultId,
      LinkRecord(
        reader: 'mine',
        device: link_api.LinkDevice.linux,
        at: now,
        state: LinkState.linked,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        ...overrides,
        vaultBootstrapProvider.overrideWithValue(
          VaultBootstrap(activeId: vaultId, vaults: await store.readAll()),
        ),
      ],
    );
    addTearDown(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      container.dispose();
    });
    for (final watched in <ProviderListenable<Object?>>[
      proposalsProvider,
      memberChangesProvider,
      receivedProvider,
      unapprovedSpendsProvider,
      relayMoveProvider,
      linkedComputersProvider,
      linkDraftsProvider,
      policyProvider,
      backupStatusProvider,
      vaultAddressProvider,
      sentBeforeProvider,
    ]) {
      container.listen<Object?>(watched, (_, _) {});
    }
    await container.read(proposalsProvider.notifier).refresh();
    await container.read(vaultProvider.notifier).sync();
    await until(container, about(1));
    return container;
  }

  List<String?> before(ProviderContainer c) => [
    for (final p in c.read(sentBeforeProvider).payments) p.proposal.id,
  ];

  final nothing = {for (final k in about(1).keys) k: null};

  Future<void> follow(ProviderContainer c) async {
    following++;
    await c.read(memberChangeActionsProvider).follow();
    following--;
  }

  test('a change of signers clears what belongs to the old vault', () async {
    final c = await open();
    final gate = api.held[2] = Completer();
    unawaited(follow(c));
    await until(c, nothing);
    api.held.clear();
    gate.complete();
    await until(c, about(2));
  });

  test('offline after the switch, nothing of the old vault returns', () async {
    final c = await open();
    api.offline.add(2);
    await follow(c);
    await pumpEventQueue(times: 100);
    expect(shown(c), nothing);
  });

  test('answers about the old vault that land late are dropped', () async {
    final c = await open();
    final gate = api.held[1] = Completer();
    unawaited(c.read(proposalsProvider.notifier).refresh());
    unawaited(c.read(vaultProvider.notifier).sync());
    unawaited(c.read(memberChangesProvider.notifier).refresh());
    unawaited(c.read(receivedProvider.notifier).refresh());
    unawaited(c.read(unapprovedSpendsProvider.notifier).refresh());
    unawaited(c.read(relayMoveProvider.notifier).refresh());
    unawaited(c.read(linkedComputersProvider.notifier).refresh());
    unawaited(c.read(linkDraftsProvider.notifier).refresh());
    c.invalidate(policyProvider);
    await pumpEventQueue(times: 50);
    unawaited(follow(c));
    await pumpEventQueue(times: 50);
    api.held.clear();
    gate.complete();
    await until(c, about(2));
  });

  test('a late server move never puts the old vault back', () async {
    final c = await open();
    api.moved = Uint8List.fromList([11]);
    final gate = api.held[1] = Completer();
    unawaited(c.read(proposalsProvider.notifier).refresh());
    await pumpEventQueue();
    unawaited(follow(c));
    await pumpEventQueue(times: 50);
    gate.complete();
    api.held.clear();
    await until(c, about(2));
    expect(c.read(vaultProvider).material, [2]);
  });

  test('a server move keeps what is shown', () async {
    final c = await open();
    final seen = <int>{};
    c
      ..listen(proposalsProvider, (_, next) => seen.add(next.items.length))
      ..listen(
        vaultProvider,
        (_, next) => seen.add(next.balance == null ? 0 : 1),
      );
    api.moved = Uint8List.fromList([11]);
    await c.read(proposalsProvider.notifier).refresh();
    await pumpEventQueue(times: 100);
    expect(c.read(vaultProvider).material, [11]);
    expect(seen, {1});
  });

  test('a saved backup is told to the new vault too', () async {
    api.backedUp = const [];
    await VaultSummaries.write(vaultId, backedUp: true);
    final c = await open();
    expect(api.attested, [1]);
    api.backedUp = const [];
    expect(c.read(backupStatusProvider).value, isTrue);
    await c
        .read(vaultProvider.notifier)
        .replaceMaterial(vaultId, [2], madeFrom: [1]);
    await c.read(proposalsProvider.notifier).refreshFresh();
    await until(c, about(2));
    expect(api.attested, [1, 2]);
  });

  test(
    'a backup the vault didn\'t hear of is told at the next refresh',
    () async {
      final c = await open();
      api
        ..backedUp = const []
        ..failedAttests = 1;
      await VaultSummaries.write(vaultId, backedUp: true);
      await c
          .read(vaultProvider.notifier)
          .replaceMaterial(vaultId, [3], madeFrom: [1]);
      await c.read(proposalsProvider.notifier).refreshFresh();
      await settled(() => api.attested.length == 1);
      expect(api.attested, [3]);
      await c.read(proposalsProvider.notifier).refresh();
      await settled(() => api.attested.length == 2);
      expect(api.attested, [3, 3]);
    },
  );

  test(
    'what was paid before and a newcomer\'s name follow the vault',
    () async {
      api.joiners = [joiner()];
      final c = await open();
      ProposalsState state() => c.read(proposalsProvider);
      expect(state().earlier!.payments.single.address, 'earlier1');
      expect(c.read(signerNamesProvider).shared[nina], 'Nina');
      expect(c.read(signerNamesProvider).isClaim(nina), isTrue);
      final gate = api.held[2] = Completer();
      unawaited(follow(c));
      await until(c, nothing);
      expect(state().earlier, isNull);
      expect(state().earlierPayments!.isKnown, isFalse);
      expect(state().serverClock, isNull);
      api.held.clear();
      gate.complete();
      await until(c, about(2));
      await pumpEventQueue(times: 50);
      expect(state().earlier!.payments.single.address, 'earlier2');
      expect(state().serverClock!.serverHeight, tipHeight + 2);
    },
  );

  test('a cancel shows while the vault\'s server is away', () async {
    final c = await open();
    api.relayDown = true;
    await c.read(proposalsProvider.notifier).cancelPayment('p1');
    final state = c.read(proposalsProvider);
    expect(state.error, relayDownError);
    expect(state.items.single.stage, rust.ProposalStage.cancelling);
    expect(state.items.single.canceller, me);
    api.relayDown = false;
    await c.read(proposalsProvider.notifier).refresh();
    expect(c.read(proposalsProvider).error, isNull);
  });

  test('a busy server keeps the list and says so', () async {
    final c = await open();
    final before = c.read(proposalsProvider).items;
    expect(before, isNotEmpty);
    await c.read(memberChangesProvider.notifier).refresh();
    expect(c.read(memberChangesProvider).changes, isNotEmpty);
    api.serverBusy = true;
    await c.read(proposalsProvider.notifier).refresh();
    await c.read(memberChangesProvider.notifier).refresh();
    expect(c.read(proposalsProvider).items, before);
    expect(c.read(proposalsProvider).error, relayBusyError);
    expect(c.read(memberChangesProvider).changes, isNotEmpty);
    expect(c.read(memberChangesProvider).isServerBusy, isTrue);
    api.serverBusy = false;
    await c.read(proposalsProvider.notifier).refresh();
    await c.read(memberChangesProvider.notifier).refresh();
    expect(c.read(proposalsProvider).error, isNull);
    expect(c.read(memberChangesProvider).isServerBusy, isFalse);
  });

  test(
    'a newcomer says their name until every compared phone has it',
    () async {
      await MyName.setPending(vaultId, 'Nina');
      Future<void> say({bool hasWords = true}) => sayMyName(
        vaultId,
        seeds: Uint8List(32),
        invite: 'zafe',
        step: members_api.JoinStep(
          peers: [
            for (final m in [maya, ravi])
              members_api.JoinPeer(
                member: m,
                isProposer: m == maya,
                words: hasWords ? 'one two three four' : null,
              ),
          ],
          wordsConfirmed: false,
        ),
      );
      await say(hasWords: false);
      expect(api.spoken, isEmpty);
      await say();
      await say();
      await say();
      expect(api.spoken, ['Nina', 'Nina']);
      expect(utf8.encode(nameThatFits('ж' * 40)), hasLength(64));
    },
  );

  test('a clock that can\'t be read is forgotten, not kept', () async {
    api.check = rust.HeightCheck.ahead;
    final c = await open();
    expect(c.read(proposalsProvider).serverClock!.check, api.check);
    api.offline.add(1);
    await c.read(proposalsProvider.notifier).refresh();
    expect(c.read(proposalsProvider).serverClock, isNull);
  });

  test('a new key without a backup asks for one by itself', () async {
    await VaultSummaries.write(vaultId, backedUp: true);
    final c = await open();
    await settled(() => c.read(backupStatusProvider).hasValue);
    expect(c.read(backupStatusProvider).value, isTrue);
    final saysSaved = <bool>[];
    c.listen(vaultProvider.select((v) => v.material?.first), (_, key) {
      if (key != 2) return;
      final kept = File('${support.path}/vaults/$vaultId/summary.json');
      saysSaved.add(kept.readAsStringSync().contains('"backedUp":true'));
    });
    await follow(c);
    expect(saysSaved, [false], reason: 'never the new key as backed up');
    await until(c, about(2));
    expect(c.read(backupStatusProvider).value, isFalse);
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => pumpEventQueue(times: 100));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> show(WidgetTester tester, ProviderContainer c, Widget screen) {
    tester.view.physicalSize = const Size(600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          home: AppTheme(data: AppThemeData.dark, child: screen),
        ),
      ),
    );
  }

  testWidgets('an open New payment is worked out again for the new vault', (
    tester,
  ) async {
    final c = (await tester.runAsync(() => open()))!;
    await show(
      tester,
      c,
      SendScreen(
        prefill: SendPrefill(
          payments: [
            rust.PaymentInput(address: payee, amountZat: zat(8), memo: ''),
          ],
        ),
      ),
    );
    await settle(tester);
    AppButton propose() =>
        tester.widget(find.widgetWithText(AppButton, 'Propose and approve'));
    expect(shownText(tester), contains('Waits until'));
    expect(propose().onPressed, isNotNull);

    final gate = api.held[2] = Completer();
    final before = c.read(vaultProvider).vaultKey;
    await tester.runAsync(() async {
      unawaited(follow(c));
      await settled(() => c.read(vaultProvider).vaultKey != before);
    });
    await tester.pump();
    expect(shownText(tester), isNot(contains('Waits until')));
    expect(propose().onPressed, isNull);

    api.held.clear();
    gate.complete();
    for (
      var i = 0;
      i < 1000 && (following > 0 || propose().onPressed == null);
      i++
    ) {
      await settle(tester);
    }
    await settle(tester);
    expect(shownText(tester), isNot(contains('Waits until')));
    expect(propose().onPressed, isNotNull);
    await tester.runAsync(() => until(c, about(2)));
  });

  for (final (name, screen, day) in [
    ('Activity', const ActivityScreen(), DateTime(2026, 12, 18)),
    ('Home', const HomeScreen(), DateTime(2026, 12, 21)),
  ]) {
    testWidgets('$name keeps what was sent before a change of signers', (
      tester,
    ) async {
      final c = (await tester.runAsync(
        () => open(
          overrides: [
            zecPriceProvider.overrideWith(FakePrice.new),
            appUpdateProvider.overrideWith(FakeUpdate.new),
            notificationsEnabledProvider.overrideWith((ref) async => true),
            hasScreenLockProvider.overrideWith((ref) async => true),
          ],
        ),
      ))!;
      await show(tester, c, screen);
      await settle(tester);
      expect(shownText(tester), isNot(contains('Moved to a new address')));
      await tester.runAsync(() {
        unawaited(follow(c));
        return pumpEventQueue(times: 100);
      });
      for (
        var i = 0;
        i < 1000 &&
            (following > 0 ||
                before(c).isEmpty ||
                c.read(chainClockProvider) == null);
        i++
      ) {
        await settle(tester);
      }
      await settle(tester);
      final text = shownText(tester);
      final rows = [
        'Q1 grants',
        'Moved to a new address',
        if (day.day < 21) ...['Venue deposit', kBeforeSignerChange, 'Audit'],
      ];
      for (final row in rows) {
        expect(row.allMatches(text), hasLength(1), reason: row);
      }
      expect(
        rows.map(text.indexOf).toList(),
        orderedEquals(rows.map(text.indexOf).toList()..sort()),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });
  }

  test('late answers and lost lines keep the earlier payments right', () async {
    final c = await open();
    final gate = api.held[1] = Completer();
    unawaited(c.read(sentBeforeProvider.notifier).refresh());
    await pumpEventQueue(times: 50);
    unawaited(follow(c));
    await pumpEventQueue(times: 50);
    api.held.clear();
    gate.complete();
    await until(c, about(2));
    await settled(() => before(c).isNotEmpty);
    expect(before(c), ['p2', 'move', 'stopped', 'paid']);
    api.offline.add(2);
    await c.read(sentBeforeProvider.notifier).refresh();
    expect(before(c), hasLength(4));
  });

  testWidgets('Home watches the new vault by itself', (tester) async {
    final c = (await tester.runAsync(
      () => open(
        overrides: [
          zecPriceProvider.overrideWith(FakePrice.new),
          appUpdateProvider.overrideWith(FakeUpdate.new),
          notificationsEnabledProvider.overrideWith((ref) async => true),
          hasScreenLockProvider.overrideWith((ref) async => true),
        ],
      ),
    ))!;
    await show(tester, c, const HomeScreen());
    await settle(tester);
    expect(api.watched.last, 1);
    await tester.runAsync(() {
      unawaited(follow(c));
      return pumpEventQueue(times: 100);
    });
    for (var i = 0; i < 1000 && (following > 0 || api.watched.last != 2); i++) {
      await settle(tester);
    }
    expect(api.watched.last, 2);
    await tester.runAsync(() => until(c, about(2)));
    await tester.pumpWidget(const SizedBox());
  });
}
