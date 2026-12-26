import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/providers/member_changes_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/members.dart' as rust;
import 'package:zafe/src/rust/api/vault_ops.dart' show VaultSource;
import 'package:zafe/src/rust/frb_generated.dart';

String? _invite;

class _Api implements RustLibApi {
  @override
  Future<rust.MemberChangeProposed> crateApiMembersProposeMemberChange({
    required VaultSource source,
    required String lightwalletdUrl,
    required List<String> leaving,
    required int joining,
    required int threshold,
  }) async => rust.MemberChangeProposed(id: 'c1', invite: _invite);

  @override
  Future<void> crateApiDesktopStoreDesktopStoreWrite({
    required String key,
    required String value,
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Vault extends VaultNotifier {
  @override
  VaultState build() => VaultState(
    vaults: [
      StoredVault(id: 'v1', identity: Uint8List(32), material: Uint8List(32)),
    ],
    activeId: 'v1',
  );

  @override
  void markDirty() {}
}

class _Proposals extends ProposalsNotifier {
  @override
  ProposalsState build() => const ProposalsState();

  @override
  void refreshSoon() {}
}

final _readAgain = Completer<void>();

class _SlowChanges extends MemberChangesNotifier {
  @override
  MemberChangesState build() => const MemberChangesState();

  @override
  Future<void> refresh() => _readAgain.future;
}

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    RustLib.initMock(api: _Api());
  });

  test(
    'a new invite shows without waiting for the whole vault again',
    () async {
      final container = ProviderContainer(
        overrides: [
          vaultProvider.overrideWith(_Vault.new),
          proposalsProvider.overrideWith(_Proposals.new),
          memberChangesProvider.overrideWith(_SlowChanges.new),
        ],
      );
      addTearDown(container.dispose);
      var isDone = false;
      Future<void> propose() async {
        isDone = false;
        unawaited(
          container
              .read(memberChangeActionsProvider)
              .propose(leaving: const ['a'], joining: 1, threshold: 2)
              .then((_) => isDone = true),
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }

      _invite = 'zafe-join:x';
      await propose();
      expect(isDone, isTrue);

      _invite = null;
      await propose();
      expect(isDone, isFalse);
      _readAgain.complete();
      await Future<void>.delayed(Duration.zero);
      expect(isDone, isTrue);
    },
  );
}
