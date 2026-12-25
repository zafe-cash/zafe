import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/features/link/link_records.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/link.dart' as rust_link;
import 'package:zafe/src/rust/api/vault.dart' show VaultSummary;
import 'package:zafe/src/rust/frb_generated.dart';

import '../tool/screens/ui3_kit.dart' show me;
import 'support/fakes.dart';
import 'support/payments.dart' show members3;

class _Api implements RustLibApi {
  final kept = <String, String>{};
  final unlinked = <(int, String)>[];
  final tells = <Completer<int>>[];
  var movedFromWasKeptFirst = false;

  @override
  Future<String?> crateApiDesktopStoreDesktopStoreRead({
    required String key,
  }) async => kept[key];

  @override
  Future<void> crateApiDesktopStoreDesktopStoreWrite({
    required String key,
    required String value,
  }) async {
    if (key.contains('aterial')) {
      movedFromWasKeptFirst = kept.keys.any((k) => k.contains('movedFrom'));
    }
    kept[key] = value;
  }

  @override
  Future<void> crateApiDesktopStoreDesktopStoreDelete({
    required String key,
  }) async => kept.remove(key);

  @override
  Future<int> crateApiLinkNotifyReadersMoved({
    required String stateDir,
    required List<int> seeds,
    required List<int> oldMaterial,
    required List<int> newMaterial,
  }) {
    final tell = Completer<int>();
    tells.add(tell);
    return tell.future;
  }

  @override
  Future<void> crateApiLinkUnlinkComputer({
    required String stateDir,
    required List<int> seeds,
    required List<int> material,
    required String readerHex,
  }) async {
    if (offline) throw offlineError;
    unlinked.add((material.first, readerHex));
  }

  var offline = false;
  final listed = <String>[];

  @override
  Future<List<rust_link.LinkedComputer>> crateApiLinkLinkedComputers({
    required List<int> seeds,
    required List<int> material,
  }) async => [
    for (final reader in listed)
      rust_link.LinkedComputer(
        readerHex: reader,
        grantedDay: 1,
        lastSeenDay: 1,
        revoked: false,
      ),
  ];

  @override
  VaultSummary crateApiVaultVaultSummary({required List<int> material}) =>
      VaultSummary(
        vaultId: 'vault ${material.first}',
        name: 'Grants',
        network: 'main',
        threshold: 2,
        members: members3,
        birthdayHeight: 2,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString();
    if (name.contains('IdentityPublicKey')) return me;
    return Future<Never>.error(offlineError);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _Api();
  final support = Directory.systemTemp.createTempSync('zafe-computers-told');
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
    api
      ..kept.clear()
      ..unlinked.clear()
      ..tells.clear()
      ..listed.clear()
      ..offline = false
      ..movedFromWasKeptFirst = false;
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });
  tearDownAll(() => support.deleteSync(recursive: true));

  Future<VaultNotifier> open() async {
    await store.add(id: vaultId, identity: Uint8List(32), invite: 'zafe');
    await store.writeMaterial(vaultId, [1]);
    final container = ProviderContainer(
      overrides: [
        vaultBootstrapProvider.overrideWithValue(
          VaultBootstrap(activeId: vaultId, vaults: await store.readAll()),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container.read(vaultProvider.notifier);
  }

  test('the vault moved from is kept before the new one is saved', () async {
    final vaults = await open();
    api.movedFromWasKeptFirst = false;
    await vaults.replaceMaterial(vaultId, [2]);
    expect(await store.readMovedFrom(vaultId), [1]);
    final wasKeptFirst = api.movedFromWasKeptFirst;
    await pumpEventQueue();
    expect(wasKeptFirst, isTrue);
  });

  test('a late answer about one change keeps the next one to tell', () async {
    final vaults = await open();
    await vaults.replaceMaterial(vaultId, [2]);
    await pumpEventQueue();
    await vaults.replaceMaterial(vaultId, [3]);
    await pumpEventQueue();
    expect(api.tells, hasLength(2));
    api.tells[1].completeError(offlineError);
    await pumpEventQueue();
    api.tells[0].complete(1);
    await pumpEventQueue();
    expect(await store.readMovedFrom(vaultId), [
      1,
    ], reason: 'the computers were not told of the second change');
    unawaited(vaults.retryReadersMoved(vaultId));
    await pumpEventQueue();
    api.tells[2].complete(1);
    await pumpEventQueue();
    expect(await store.readMovedFrom(vaultId), isNull);
  });

  Future<void> link(String reader) => LinkRecords.put(
    vaultId,
    LinkRecord(
      reader: reader,
      device: rust_link.LinkDevice.linux,
      at: DateTime(2026, 12, 24),
      state: LinkState.linked,
    ),
  );

  test('offline, the computers stay on the list as still linked', () async {
    final vaults = await open();
    await link('aa');
    api.offline = true;
    expect(await vaults.unlinkEveryComputer(vaultId), 1);
    expect(await LinkRecords.read(vaultId), hasLength(1));
    api.offline = false;
    expect(await vaults.unlinkEveryComputer(vaultId), 0);
    expect(await LinkRecords.read(vaultId), isEmpty);
  });

  test('a computer this phone doesn\'t know is unlinked too', () async {
    final vaults = await open();
    await link('aa');
    api.listed.add('cc');
    expect(await vaults.unlinkEveryComputer(vaultId), 0);
    expect(api.unlinked, [(1, 'aa'), (1, 'cc')]);
  });

  test('removing anyway doesn\'t wait for the server again', () async {
    final vaults = await open();
    await link('aa');
    await vaults.removeVault(vaultId, leaveComputers: true);
    expect(api.unlinked, isEmpty);
    expect(await store.readAll(), isEmpty);
  });

  test('removing a vault unlinks the computers linked from here', () async {
    final vaults = await open();
    await store.writeMovedFrom(vaultId, [9]);
    for (final reader in ['aa', 'bb']) {
      await LinkRecords.put(
        vaultId,
        LinkRecord(
          reader: reader,
          device: rust_link.LinkDevice.linux,
          at: DateTime(2026, 12, 24),
          state: LinkState.linked,
          noticeAt: DateTime(2026, 12, 24, 2),
        ),
      );
    }
    await vaults.removeVault(vaultId);
    expect(api.unlinked, [(1, 'aa'), (9, 'aa'), (1, 'bb'), (9, 'bb')]);
    expect(await store.readAll(), isEmpty);
  });
}
