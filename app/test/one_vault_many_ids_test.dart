import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/storage/zafe_paths.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/vault.dart';
import 'package:zafe/src/rust/frb_generated.dart';

import 'support/fakes.dart';
import 'support/payments.dart';

class _Api extends FakeApi {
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

  @override
  String crateApiVaultIdentityPublicKey({required List<int> seeds}) => maya;

  @override
  HeldIds crateApiVaultHeldVaultIds({required List<int> material}) =>
      switch (material.first) {
        1 => const HeldIds(current: 'aaa', earlier: []),
        2 => const HeldIds(current: 'aaa', earlier: [], next: 'bbb'),
        3 || 4 => const HeldIds(current: 'bbb', earlier: ['aaa']),
        _ => throw StateError('unreadable'),
      };

  @override
  VaultSummary crateApiVaultVaultSummary({required List<int> material}) =>
      VaultSummary(
        vaultId: material.first < 3 ? 'aaa' : 'bbb',
        name: 'Grants',
        network: 'main',
        threshold: 2,
        members: const [],
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _Api();
  final support = Directory.systemTemp.createTempSync('zafe-many-ids');
  final store = ZafeSecureStore.instance;

  setUpAll(() {
    RustLib.initMock(api: api);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => support.path,
        );
  });
  setUp(() {
    api.kept.clear();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    for (final entry in support.listSync()) {
      entry.deleteSync(recursive: true);
    }
  });
  tearDownAll(() => support.deleteSync(recursive: true));

  Future<VaultNotifier> open(Map<String, int> vaults) async {
    for (final MapEntry(key: id, value: material) in vaults.entries) {
      await store.add(
        id: id,
        identity: Uint8List(32),
        invite: 'zafe-invite-v4:00',
      );
      await store.change(
        (keys) => keys.writeMaterial(id, [material], over: null),
      );
    }
    final container = ProviderContainer(
      overrides: [
        vaultBootstrapProvider.overrideWithValue(
          VaultBootstrap(
            activeId: vaults.keys.first,
            vaults: await store.readAll(),
          ),
        ),
      ],
    );
    addTearDown(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      container.dispose();
    });
    return container.read(vaultProvider.notifier);
  }

  File at(String path) => File('${support.path}/$path');

  void keepFiles(String id) {
    for (final path in [
      'vaults/$id/state/me/nonces',
      'vaults/$id/summary.json',
      'log/$id.log',
      'log/$id.head',
    ]) {
      at(path)
        ..createSync(recursive: true)
        ..writeAsStringSync(id);
    }
  }

  Matcher exists(bool yes) => predicate<File>(
    (f) => f.existsSync() == yes,
    yes ? 'is kept' : 'is gone',
  );

  test('removing a restored copy keeps the live vault\'s state', () async {
    final vaults = await open({'aaa': 3, 'bbb': 4});
    keepFiles('aaa');
    keepFiles('bbb');
    await vaults.removeVault('bbb', told: const ToldOfKey(KeyStage.finished));
    expect(at('vaults/bbb/state/me/nonces'), exists(true));
    expect(at('log/bbb.log'), exists(true));
    expect(at('log/bbb.head'), exists(true));
    expect(at('vaults/bbb/summary.json'), exists(false));
    expect(at('vaults/aaa/summary.json'), exists(true));
    expect(at('log/aaa.log'), exists(true));
  });

  test('removing the older entry keeps what the copy uses', () async {
    final vaults = await open({'aaa': 3, 'bbb': 4});
    keepFiles('aaa');
    keepFiles('bbb');
    await vaults.removeVault('aaa', told: const ToldOfKey(KeyStage.finished));
    expect(at('vaults/bbb/state/me/nonces'), exists(true));
    expect(at('vaults/bbb/summary.json'), exists(true));
    expect(at('log/bbb.log'), exists(true));
    expect(at('vaults/aaa/summary.json'), exists(false));
  });

  test('removing the only entry takes the files of every id it had', () async {
    final vaults = await open({'aaa': 3});
    keepFiles('aaa');
    keepFiles('bbb');
    await vaults.removeVault('aaa', told: const ToldOfKey(KeyStage.finished));
    for (final id in ['aaa', 'bbb']) {
      expect(at('vaults/$id/state/me/nonces'), exists(false));
      expect(at('log/$id.log'), exists(false));
    }
  });

  test('beside a vault that can\'t be read, nothing shared goes', () async {
    final vaults = await open({'aaa': 3, 'zzz': 9});
    keepFiles('aaa');
    keepFiles('bbb');
    await vaults.removeVault('aaa', told: const ToldOfKey(KeyStage.finished));
    expect(at('vaults/bbb/state/me/nonces'), exists(true));
    expect(at('log/bbb.log'), exists(true));
    expect(at('vaults/aaa/state/me/nonces'), exists(true));
    expect(at('vaults/aaa/summary.json'), exists(false));
  });

  test('a vault is found by its earlier, current and next id', () async {
    final vaults = [
      StoredVault(id: 'aaa', material: Uint8List.fromList([2])),
      StoredVault(id: 'zzz', material: Uint8List.fromList([9])),
    ];
    expect(vaultWithId(vaults, 'aaa')!.id, 'aaa');
    expect(vaultWithId(vaults, 'bbb')!.id, 'aaa', reason: 'the next id');
    expect(vaultWithId(vaults, 'zzz')!.id, 'zzz', reason: 'by where it is');
    expect(vaultWithId(vaults, 'ccc'), isNull);
    expect(everyVaultId(vaults), ['aaa', 'bbb', 'zzz']);
    final after = [
      StoredVault(id: 'aaa', material: Uint8List.fromList([3])),
    ];
    expect(vaultWithId(after, 'aaa')!.id, 'aaa');
    expect(vaultWithId(after, 'bbb')!.id, 'aaa');
  });

  test('a restored backup of a vault already here is refused', () async {
    final vaults = await open({'aaa': 3});
    await expectLater(
      vaults.addRestoredVault(
        vaultId: 'bbb',
        identity: Uint8List(32),
        material: Uint8List.fromList([4]),
        invite: 'zafe-invite-v4:00',
      ),
      throwsA(anything),
    );
    expect((await store.readAll()).map((v) => v.id), ['aaa']);
  });

  test('keys made from an older copy never replace newer ones', () async {
    final vaults = await open({'aaa': 1});
    expect(await vaults.replaceMaterial('aaa', [3], madeFrom: [1]), isTrue);
    expect(await vaults.replaceMaterial('aaa', [2], madeFrom: [1]), isFalse);
    expect((await store.read('aaa')).material, [3]);
  });

  test('only the open app writes keys, one write at a time', () {
    final writers = [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            f.readAsStringSync().contains('writeMaterial('))
          f.path.split('/').last,
    ]..sort();
    expect(writers, ['vault_provider.dart', 'zafe_secure_store.dart']);
  });

  test('a cancelled setup hands its limit to the next one', () async {
    await store.add(
      id: vaultId,
      identity: Uint8List(32),
      invite: 'zafe-invite-v4:00',
    );
    final container = ProviderContainer(
      overrides: [
        vaultBootstrapProvider.overrideWithValue(
          VaultBootstrap(activeId: vaultId, vaults: await store.readAll()),
        ),
      ],
    );
    addTearDown(container.dispose);
    final done = await container
        .read(vaultProvider.notifier)
        .cancelSetup(vaultId);
    expect(done.creator, isTrue);
    expect(container.read(createPrefillProvider)!.policy, policy50);
  });

  test('paths of a vault alone go with it', () async {
    await open({'aaa': 1});
    keepFiles('aaa');
    await (await ZafePaths.get()).deleteVault('aaa');
    expect(at('vaults/aaa/state/me/nonces'), exists(false));
    expect(at('log/aaa.log'), exists(false));
  });
}
