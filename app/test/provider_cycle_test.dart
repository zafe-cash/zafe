import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/providers/member_changes_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';

class _NoVault extends VaultNotifier {
  @override
  VaultState build() => const VaultState();
}

class _Proposals extends ProposalsNotifier {
  @override
  ProposalsState build() {
    ref.watch(vaultProvider.select((v) => v.activeId));
    return const ProposalsState();
  }

  MemberChangesState get changes => ref.read(memberChangesProvider);
}

void main() {
  test(
    'payments read the open signer changes without waiting on themselves',
    () {
      final container = ProviderContainer(
        overrides: [
          vaultProvider.overrideWith(_NoVault.new),
          proposalsProvider.overrideWith(_Proposals.new),
        ],
      );
      addTearDown(container.dispose);
      container.listen(memberChangesProvider, (_, _) {});
      final proposals =
          container.read(proposalsProvider.notifier) as _Proposals;
      expect(proposals.changes.changes, isEmpty);
    },
  );
}
