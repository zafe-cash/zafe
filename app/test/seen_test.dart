import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/notifications/seen.dart';
import 'package:zafe/src/providers/device_lock_provider.dart';
import 'package:zafe/src/providers/linked_computers_provider.dart';
import 'package:zafe/src/providers/member_changes_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/received_provider.dart';
import 'package:zafe/src/providers/unapproved_spends_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';

class _NoVault extends VaultNotifier {
  @override
  VaultState build() => const VaultState();
}

class _Lock extends AppLockedNotifier {
  @override
  bool build() => true;

  @override
  void unlock() => state = false;
}

final _inView = Provider.autoDispose<bool>(appInView);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test('an item counts as seen only in front of an unlocked person', () {
    final container = ProviderContainer(
      overrides: [appLockedProvider.overrideWith(_Lock.new)],
    );
    addTearDown(container.dispose);
    bool inView() => container.refresh(_inView);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(inView(), isFalse);
    container.read(appLockedProvider.notifier).unlock();
    expect(inView(), isTrue);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(inView(), isFalse);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  test('the real providers record together without a cycle', () {
    final container = ProviderContainer(
      overrides: [
        vaultProvider.overrideWith(_NoVault.new),
        appLockedProvider.overrideWith(_Lock.new),
      ],
    );
    addTearDown(container.dispose);
    container.listen(memberChangesProvider, (_, _) {});
    container.listen(linkedComputersProvider, (_, _) {});
    container.listen(linkDraftsProvider, (_, _) {});
    container.read(appLockedProvider.notifier).unlock();
    container.read(proposalsProvider.notifier).recordInView();
    container.read(memberChangesProvider.notifier).recordInView();
    container.read(receivedProvider.notifier).recordInView();
    container.read(unapprovedSpendsProvider.notifier).recordInView();
    container.read(linkedComputersProvider.notifier).recordInView();
    container.read(linkDraftsProvider.notifier).recordInView();
    expect(container.read(proposalsProvider).items, isEmpty);
  });
}
