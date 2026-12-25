import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/features/home/server_trust.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/vault_log.dart';
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';

import 'support/desk_states.dart';
import 'support/fakes.dart';
import 'support/payments.dart';

class _Api extends FakeApi {
  @override
  Future<VaultLog> crateApiLinkedLoadLinkedVaultLog({
    required List<int> seeds,
    required List<int> view,
  }) async => const VaultLog(
    newerVersionEntries: 0,
    sharedNames: [],
    backedUp: [],
    moves: [],
  );

  @override
  Future<List<rust.ProposalInfo>> crateApiVaultOpsListProposals({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) async => const [];

  @override
  Future<rust.ChainClockInfo> crateApiVaultOpsChainClock({
    required rust.VaultSource source,
    required String lightwalletdUrl,
  }) async => serverClock(rust.HeightCheck.wrongTime);

  @override
  Future<rust.ContactInfo?> crateApiVaultOpsVaultContact({
    required rust.VaultSource source,
    required BigInt nowSecs,
  }) async => rust.ContactInfo(
    readAt: secs(now),
    others: const [rust.HeardFrom(signer: maya, knowsOtherEntries: true)],
  );
}

class _Vault extends FakeVault {
  _Vault() : super(LinkedVaultState());

  @override
  void markDirty() {}

  @override
  Future<void> sync({bool force = true}) async {}
}

void main() {
  setUpAll(() {
    RustLib.initMock(api: _Api());
    emptyPreferences();
  });

  testWidgets('a linked computer reads the height check and vault contact', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [vaultProvider.overrideWith(_Vault.new)],
    );
    addTearDown(container.dispose);
    container.listen(proposalsProvider, (_, _) {});
    await tester.runAsync(container.read(proposalsProvider.notifier).refresh);
    expect(container.read(clockTroubleProvider)?.canCheck, isFalse);
    expect(container.read(hiddenActivityProvider), isNotNull);
  });
}
