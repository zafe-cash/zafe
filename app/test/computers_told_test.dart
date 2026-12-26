import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/features/link/link_records.dart';
import 'package:zafe/src/features/vaults/vault_actions.dart';
import 'package:zafe/src/providers/linked_computers_provider.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/link.dart' as rust_link;
import 'package:zafe/src/rust/api/vault.dart' show HeldIds, VaultSummary;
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
    if (offline) throw offlineError,
    for (final reader in listed)
      rust_link.LinkedComputer(
        readerHex: reader,
        grantedDay: 1,
        lastSeenDay: 1,
        revoked: false,
      ),
  ];

  @override
  HeldIds crateApiVaultHeldVaultIds({required List<int> material}) =>
      HeldIds(current: 'vault ${material.first}', earlier: const []);

  @override
  VaultSummary crateApiVaultVaultSummary({required List<int> material}) =>
      VaultSummary(
        vaultId: 'vault ${material.first}',
        name: 'Grants',
        network: 'main',
        threshold: 2,
        members: members3,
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

  Future<void> told(int times) async {
    final late = DateTime.now().add(const Duration(seconds: 20));
    while (api.tells.length < times && DateTime.now().isBefore(late)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(api.tells, hasLength(times));
  }

  late ProviderContainer opened;

  Future<VaultNotifier> open() async {
    await store.add(id: vaultId, identity: Uint8List(32), invite: 'zafe');
    await store.change((keys) => keys.writeMaterial(vaultId, [1], over: null));
    final container = ProviderContainer(
      overrides: [
        vaultBootstrapProvider.overrideWithValue(
          VaultBootstrap(activeId: vaultId, vaults: await store.readAll()),
        ),
      ],
    );
    addTearDown(container.dispose);
    opened = container;
    return container.read(vaultProvider.notifier);
  }

  test('the vault moved from is kept before the new one is saved', () async {
    final vaults = await open();
    api.movedFromWasKeptFirst = false;
    await vaults.replaceMaterial(vaultId, [2], madeFrom: [1]);
    expect(await store.readMovedFrom(vaultId), [1]);
    expect(api.movedFromWasKeptFirst, isTrue);
    await told(1);
  });

  test('a late answer about one change keeps the next one to tell', () async {
    final vaults = await open();
    await vaults.replaceMaterial(vaultId, [2], madeFrom: [1]);
    await told(1);
    await vaults.replaceMaterial(vaultId, [3], madeFrom: [2]);
    await told(2);
    api.tells[1].completeError(offlineError);
    await pumpEventQueue();
    api.tells[0].complete(1);
    await pumpEventQueue();
    expect(await store.readMovedFrom(vaultId), [
      1,
    ], reason: 'the computers were not told of the second change');
    unawaited(vaults.retryReadersMoved(vaultId));
    await told(3);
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
    expect(await vaults.unlinkEveryComputer(vaultId), (
      left: 1,
      isListed: false,
    ));
    expect(await LinkRecords.read(vaultId), hasLength(1));
    api.offline = false;
    expect(await vaults.unlinkEveryComputer(vaultId), (
      left: 0,
      isListed: true,
    ));
    expect(await LinkRecords.read(vaultId), isEmpty);
  });

  test('a computer this phone doesn\'t know is unlinked too', () async {
    final vaults = await open();
    await link('aa');
    api.listed.add('cc');
    expect(await vaults.unlinkEveryComputer(vaultId), (
      left: 0,
      isListed: true,
    ));
    expect(api.unlinked, [(1, 'aa'), (1, 'cc')]);
  });

  test('offline with only an unknown computer isn\'t taken for none', () async {
    final vaults = await open();
    api
      ..listed.add('cc')
      ..offline = true;
    final unlinked = await vaults.unlinkEveryComputer(vaultId);
    expect(unlinked, (left: 0, isListed: false));
    expect(stillLinkedText(unlinked), isNotNull);
  });

  Future<LinkedComputersState> refreshed(ProviderContainer container) async {
    container.listen(linkedComputersProvider, (_, _) {});
    await container.read(linkedComputersProvider.notifier).refresh();
    await pumpEventQueue();
    return container.read(linkedComputersProvider);
  }

  test('a list that can\'t load shows this phone\'s own record', () async {
    await open();
    await link('aa');
    api.offline = true;
    final state = await refreshed(opened);
    expect(state.loaded, isFalse);
    expect(state.error, isNotNull);
    expect(state.shown.single.reader, 'aa');
    expect(state.linkedCount, 1);
  });

  test('a computer not told of a change stays listed with Unlink', () async {
    await open();
    await link('aa');
    await store.writeMovedFrom(vaultId, [9]);
    final state = await refreshed(opened);
    final row = state.shown.single;
    expect(row.reader, 'aa');
    expect(row.beingTold, isTrue);
    expect(row.revoked, isFalse);
    expect(row.detail(DateTime(2026, 12, 25)), contains('not told yet'));
  });

  test('once told, a computer the server doesn\'t list is gone', () async {
    await open();
    await link('aa');
    final state = await refreshed(opened);
    expect(state.shown, isEmpty);
  });

  test('removing anyway doesn\'t wait for the server again', () async {
    final vaults = await open();
    await link('aa');
    await vaults.removeVault(
      vaultId,
      told: const ToldOfKey(KeyStage.finished),
      leaveComputers: true,
    );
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
    await vaults.removeVault(vaultId, told: const ToldOfKey(KeyStage.finished));
    expect(api.unlinked, [(1, 'aa'), (9, 'aa'), (1, 'bb'), (9, 'bb')]);
    expect(await store.readAll(), isEmpty);
  });
}
