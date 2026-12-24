import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/notifications/notices.dart';
import 'package:zafe/src/notifications/seen.dart';
import 'package:zafe/src/notifications/told_store.dart';
import 'package:zafe/src/providers/device_lock_provider.dart';
import 'package:zafe/src/providers/linked_computers_provider.dart';
import 'package:zafe/src/providers/member_changes_provider.dart';
import 'package:zafe/src/providers/proposals_provider.dart';
import 'package:zafe/src/providers/received_provider.dart';
import 'package:zafe/src/providers/unapproved_spends_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';

import 'support/fakes.dart';
import 'support/proposals.dart';

class _Lock extends AppLockedNotifier {
  @override
  bool build() => true;

  @override
  void unlock() => state = false;
}

final _inView = Provider.autoDispose<bool>(appInView);

void main() {
  setUpAll(mockBridge);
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

  test('the real providers record what they show without a cycle', () async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final dir = Directory.systemTemp.createTempSync('seen');
    addTearDown(() => dir.deleteSync(recursive: true));
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    final container = ProviderContainer(
      overrides: [
        vaultBootstrapProvider.overrideWithValue(const VaultBootstrap()),
        ...vaultOverrides(items: [proposal('p1')], calls: []),
        ...homeOverrides(),
      ],
    );
    addTearDown(container.dispose);
    expect(container.exists(appLockedProvider), isFalse);
    container.read(proposalsProvider.notifier).recordInView();
    expect(container.exists(appLockedProvider), isTrue);
    container.read(memberChangesProvider.notifier).recordInView();
    container.read(receivedProvider.notifier).recordInView();
    container.read(unapprovedSpendsProvider.notifier).recordInView();
    container.read(linkedComputersProvider.notifier).recordInView();
    container.read(linkDraftsProvider.notifier).recordInView();
    Told? told;
    for (var i = 0; i < 200 && !(told?.kinds.length == 5); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final files = dir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('told.json'));
      if (files.isNotEmpty) told = await ToldStore(files.single.parent).read();
    }
    expect(told!.items['p1'], contains('asks'));
    expect(told.kinds, containsAll(['payments', 'signers', 'received']));
  });
}
