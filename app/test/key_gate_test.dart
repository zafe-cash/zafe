import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/storage/join_invite.dart';
import 'package:zafe/src/core/storage/vault_summaries.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/providers/vault_provider.dart';
import 'package:zafe/src/rust/api/link.dart' as link_api;
import 'package:zafe/src/rust/api/members.dart' as members_api;
import 'package:zafe/src/rust/frb_generated.dart';

import 'support/fakes.dart';

class _Api extends FakeApi {
  final kept = <String, String>{};
  Future<void> Function(String key)? beforeWrite;
  Future<void> Function(String key)? beforeDelete;
  Future<void> Function(String key)? beforeRead;
  Completer<members_api.JoinStep>? join;
  final mayExist = <String>{};
  int unlinked = 0;

  @override
  Future<String?> crateApiDesktopStoreDesktopStoreRead({
    required String key,
  }) async {
    await beforeRead?.call(key);
    return kept[key];
  }

  @override
  Future<void> crateApiDesktopStoreDesktopStoreWrite({
    required String key,
    required String value,
  }) async {
    await beforeWrite?.call(key);
    kept[key] = value;
  }

  @override
  Future<void> crateApiDesktopStoreDesktopStoreDelete({
    required String key,
  }) async {
    await beforeDelete?.call(key);
    kept.remove(key);
  }

  @override
  Future<bool> crateApiVaultVaultMayExist({required String stateDir}) async =>
      mayExist.any((id) => stateDir.contains('/vaults/$id/'));

  @override
  Future<members_api.JoinStep> crateApiMembersJoinStep({
    required List<int> seeds,
    required String invite,
    required String stateDir,
    required String confirmedWords,
  }) => join!.future;

  @override
  Future<List<link_api.LinkedComputer>> crateApiLinkLinkedComputers({
    required List<int> seeds,
    required List<int> material,
  }) async => const [];

  @override
  Future<void> crateApiLinkedUnlinkThisComputer({
    required List<int> seeds,
    required List<int> view,
  }) async => unlinked++;

  @override
  Future<void> crateApiLinkedForgetLinkedVault({
    required List<int> view,
  }) async {}
}

final _me = List.filled(32, 1);
final _other = List.filled(32, 2);

ToldOfKey told(KeyStage stage) => ToldOfKey(stage, identity: _me);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _Api();
  final store = ZafeSecureStore.instance;
  final support = Directory.systemTemp.createTempSync('zafe-key-gate');
  setUpAll(() {
    RustLib.initMock(api: api);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => support.path,
        );
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    VaultSummaries.forgetQueue();
    store.forgetTurns();
    api
      ..kept.clear()
      ..mayExist.clear()
      ..unlinked = 0
      ..beforeWrite = null
      ..beforeDelete = null
      ..beforeRead = null
      ..join = null;
  });
  tearDownAll(() => support.deleteSync(recursive: true));

  Future<VaultNotifier> open() async {
    final c = ProviderContainer(
      overrides: [
        vaultBootstrapProvider.overrideWithValue(
          VaultBootstrap(vaults: await store.readAll()),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.listen(vaultProvider, (_, _) {});
    return c.read(vaultProvider.notifier);
  }

  Future<void> put(KeyStage stage) async {
    if (stage == KeyStage.linked) {
      return store.addLinked(id: 'a', identity: _me, view: [5]);
    }
    await store.add(id: 'a', identity: _me, invite: 'a');
    switch (stage) {
      case KeyStage.mayExist:
        api.mayExist.add('a');
      case KeyStage.unsaved:
        store.expectMaterial('a');
      case KeyStage.finished:
        await store.change((k) => k.writeMaterial('a', [7], over: null));
      case KeyStage.unfinished || KeyStage.linked:
        break;
    }
  }

  Future<void> expectKept([List<int>? identity]) async =>
      expect((await store.read('a')).identity, identity ?? _me);

  const covered = {
    KeyStage.unfinished: {KeyStage.unfinished},
    KeyStage.mayExist: {KeyStage.unfinished, KeyStage.mayExist},
    KeyStage.finished: {
      KeyStage.unfinished,
      KeyStage.mayExist,
      KeyStage.unsaved,
      KeyStage.finished,
    },
    KeyStage.linked: {KeyStage.linked},
  };
  for (final MapEntry(key: said, value: may) in covered.entries) {
    for (final now in KeyStage.values) {
      final goes = may.contains(now);
      test('told ${said.name}, stored ${now.name}: '
          '${goes ? 'deleted' : 'kept'}', () async {
        await put(now);
        final vaults = await open();
        final left = await vaults.removeVault('a', told: told(said));
        expect(left == SetupLeft.gone, goes);
        if (goes) {
          expect(api.kept.keys.where((k) => k.contains('_a_')), isEmpty);
          expect(await store.vaultIds(), isEmpty);
        } else {
          await expectKept();
        }
      });
    }
  }

  test('a key written while the deletion waited its turn is kept', () async {
    await put(KeyStage.unfinished);
    final vaults = await open();
    final held = Completer<void>();
    unawaited(
      store.change((keys) async {
        await held.future;
        await keys.writeMaterial('a', [7], over: null);
      }),
    );
    final left = vaults.removeVault('a', told: told(KeyStage.unfinished));
    await pumpEventQueue();
    held.complete();
    expect(await left, SetupLeft.finished);
    expect((await store.read('a')).material, [7]);
  });

  test('another key under the same vault is never deleted', () async {
    await store.add(id: 'a', identity: _other, invite: 'a');
    final vaults = await open();
    expect(
      await vaults.removeVault('a', told: told(KeyStage.finished)),
      SetupLeft.changed,
    );
    await expectKept(_other);
  });

  test('a store that can\'t be read deletes nothing and says so', () async {
    await put(KeyStage.finished);
    final vaults = await open();
    api.beforeRead = (key) async =>
        key.endsWith('_material') ? throw StateError('unreadable') : null;
    await expectLater(
      vaults.removeVault('a', told: told(KeyStage.finished)),
      throwsStateError,
    );
    api.beforeRead = null;
    await expectKept();
    expect((await store.read('a')).material, [7]);
  });

  test('a deletion that stopped halfway can be tried again', () async {
    await put(KeyStage.finished);
    final vaults = await open();
    api.beforeDelete = (key) async =>
        key.endsWith('_material') ? throw StateError('no room') : null;
    await expectLater(
      vaults.removeVault('a', told: told(KeyStage.finished)),
      throwsStateError,
    );
    expect(await store.vaultIds(), ['a'], reason: 'still listed');
    api.beforeDelete = null;
    expect(
      await vaults.removeVault('a', told: told(KeyStage.finished)),
      SetupLeft.gone,
    );
    expect(api.kept.keys.where((k) => k.contains('_a_')), isEmpty);
  });

  const joined = members_api.JoinStep(peers: [], wordsConfirmed: true);
  members_api.JoinStep joinMade(int m) => members_api.JoinStep(
    peers: const [],
    wordsConfirmed: true,
    material: Uint8List.fromList([m]),
  );

  Future<VaultNotifier> joining() async {
    await store.add(id: 'a', identity: _me, invite: '${kJoinInvitePrefix}a');
    await JoinWords.write('a', 'some words');
    api.join = Completer();
    return open();
  }

  test('a join whose vault arrives while it is left is kept', () async {
    final vaults = await joining();
    final step = vaults.joinStep('a', 'some words', isOpen: false);
    await pumpEventQueue();
    final left = vaults.abandonSetup('a');
    await pumpEventQueue();
    api.join!.complete(joinMade(7));
    await step;
    expect(await left, SetupLeft.finished);
    expect((await store.read('a')).material, [7]);
    await expectKept();
  });

  test('a join whose vault can\'t be saved is kept, words too', () async {
    final vaults = await joining();
    api.beforeWrite = (key) async =>
        key.endsWith('_material') ? throw StateError('no room') : null;
    final step = expectLater(
      vaults.joinStep('a', 'some words', isOpen: false),
      throwsStateError,
    );
    await pumpEventQueue();
    final left = vaults.abandonSetup('a');
    api.join!.complete(joinMade(7));
    await step;
    expect(await left, SetupLeft.unsaved);
    await expectKept();
    expect(await JoinWords.read('a'), 'some words');
  });

  test('a join that is still waiting is left', () async {
    final vaults = await joining();
    api.join!.complete(joined);
    await vaults.joinStep('a', 'some words', isOpen: false);
    expect(await vaults.abandonSetup('a'), SetupLeft.gone);
    expect((await store.read('a')).identity, isNull);
  });

  test('a late join answer never replaces newer keys', () async {
    final vaults = await joining();
    final step = vaults.joinStep('a', 'some words', isOpen: false);
    await pumpEventQueue();
    await vaults.replaceMaterial('a', [8], madeFrom: null);
    api.join!.complete(joinMade(7));
    await step;
    expect((await store.read('a')).material, [8]);
  });

  test('leaving that fails keeps the confirmed words', () async {
    final vaults = await joining();
    api.beforeDelete = (_) async => throw StateError('no room');
    await expectLater(vaults.abandonSetup('a'), throwsStateError);
    await expectKept();
    expect(await JoinWords.read('a'), 'some words');
  });

  test('new keys never reach a vault being removed', () async {
    await put(KeyStage.finished);
    final vaults = await open();
    Future<bool>? replaced;
    api.beforeDelete = (_) async {
      replaced ??= vaults.replaceMaterial('a', [8], madeFrom: [7]);
    };
    final left = await vaults.removeVault('a', told: told(KeyStage.finished));
    expect(left, SetupLeft.gone);
    expect(await replaced, isFalse);
    expect(api.kept.keys.where((k) => k.contains('_a_')), isEmpty);
  });

  test('a followed vault never comes back after it was removed', () async {
    await put(KeyStage.linked);
    final vaults = await open();
    final removed = vaults.removeVault('a', told: told(KeyStage.linked));
    await removed;
    await vaults.replaceView('a', [6]);
    expect(await store.vaultIds(), isEmpty);
    expect(api.kept.keys.where((k) => k.contains('_a_')), isEmpty);
  });

  test('a computer that became a signer keeps its key', () async {
    await put(KeyStage.linked);
    final vaults = await open();
    await store.change((keys) => keys.writeMaterial('a', [7], over: null));
    expect(
      await vaults.removeVault('a', told: const ToldOfKey(KeyStage.linked)),
      SetupLeft.finished,
    );
    expect((await store.read('a')).material, [7]);
    expect(api.unlinked, 0);
  });

  test('a restore that can\'t save its keys lists no vault', () async {
    final vaults = await open();
    api.beforeWrite = (key) async =>
        key.endsWith('_material') ? throw StateError('no room') : null;
    Future<void> restore() => vaults.addRestoredVault(
      vaultId: 'a',
      identity: _me,
      material: [7],
      invite: 'a',
    );
    await expectLater(restore(), throwsStateError);
    expect(await store.vaultIds(), isEmpty);
    api.beforeWrite = null;
    await restore();
    expect((await store.read('a')).material, [7]);
    await pumpEventQueue(times: 200);
  });

  test('a new key never meets the material of an earlier one', () async {
    final vaults = await open();
    api.beforeWrite = (key) async =>
        key.endsWith('_vaults') ? throw StateError('no room') : null;
    await expectLater(
      vaults.addRestoredVault(
        vaultId: 'a',
        identity: _me,
        material: [7],
        invite: 'a',
      ),
      throwsStateError,
    );
    api.beforeWrite = null;
    await store.add(id: 'a', identity: _other, invite: 'x');
    expect((await store.read('a')).material, isNull);
  });

  test('a link never meets the remains of an earlier key', () async {
    api.beforeWrite = (key) async =>
        key.endsWith('_vaults') ? throw StateError('no room') : null;
    await expectLater(
      store.add(id: 'a', identity: _me, invite: 'a', material: [7]),
      throwsStateError,
    );
    api.beforeWrite = null;
    await store.addLinked(id: 'a', identity: _other, view: [5]);
    final now = await store.read('a');
    expect(now.linked, isTrue);
    expect(now.material, isNull);
  });

  test('a note never touches a vault\'s own keys', () async {
    await put(KeyStage.finished);
    for (final key in ['zafe_vault_a_identity', 'zafe_vaults']) {
      await expectLater(store.writeNote(key, null), throwsArgumentError);
    }
    await expectKept();
  });

  for (final what in ['setup', 'join', 'link']) {
    test('a $what never replaces a stored key', () async {
      await put(KeyStage.finished);
      final id = vaultId;
      await store.add(id: id, identity: _me, invite: 'zafe-invite-v4:00');
      await store.change((k) => k.writeMaterial(id, [7], over: null));
      final vaults = await open();
      try {
        await switch (what) {
          'setup' => vaults.joinVault('zafe-invite-v4:00'),
          'join' => vaults.joinChange('${kJoinInvitePrefix}00'),
          _ => vaults.addLinkedVault(vaultId: id, identity: _other, view: [5]),
        };
      } on KeyIsHere catch (_) {
        expect(what, 'link');
      }
      final now = await store.read(id);
      expect(now.identity, _me);
      expect(now.material, [7]);
      await pumpEventQueue(times: 200);
    });
  }

  test('keys that can\'t be read at launch are reported, not lost', () async {
    await put(KeyStage.finished);
    api.beforeRead = (_) async => throw StateError('unreadable');
    await expectLater(VaultBootstrap.load(), throwsA(isA<KeysUnreadable>()));
    api.beforeRead = null;
    expect((await store.read('a')).material, [7]);
  });

  test('a new key never lands on a stored one', () async {
    await put(KeyStage.finished);
    await expectLater(
      store.add(id: 'a', identity: _other, invite: 'x'),
      throwsA(isA<KeyIsHere>()),
    );
    await expectLater(
      store.addLinked(id: 'a', identity: _other, view: [5]),
      throwsA(isA<KeyIsHere>()),
    );
    await expectKept();
  });

  test('every deletion of a key goes through the gate', () {
    List<String> naming(Pattern p) => [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            !f.path.contains('/rust/') &&
            f.readAsStringSync().contains(p))
          f.path.split('/').last,
    ]..sort();
    expect(naming(RegExp(r'desktopStoreDelete|FlutterSecureStorage\(')), [
      'zafe_secure_store.dart',
    ]);
    expect(naming('_erase('), ['zafe_secure_store.dart']);
    expect(naming('ToldOfKey('), [
      'desk_unlinked.dart',
      'vault_actions.dart',
      'vault_provider.dart',
      'zafe_secure_store.dart',
    ]);
    expect(
      File('lib/src/core/storage/zafe_secure_store.dart').readAsStringSync(),
      contains('AndroidOptions(resetOnError: false)'),
      reason: 'the plugin otherwise deletes every key when one read fails',
    );
    expect(
      File('rust/src/api/desktop_store.rs').readAsStringSync(),
      isNot(contains('delete_all')),
    );
  });
}
