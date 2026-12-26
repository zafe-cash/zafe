import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../providers/setup_step.dart' show vaultMayExist;
import '../../rust/api/desktop_store.dart'
    show desktopStoreDelete, desktopStoreRead, desktopStoreWrite;
import '../security/desktop_secrets.dart' show usesSealedStore;
import 'join_invite.dart' show isJoinInvite;

class StoredVault {
  const StoredVault({
    required this.id,
    this.identity,
    this.invite,
    this.material,
    this.view,
  });

  final String id;
  final Uint8List? identity;
  final String? invite;

  final Uint8List? material;

  final Uint8List? view;

  bool get ready => material != null;

  bool get linked => material == null && view != null;

  bool get usable => ready || linked;
}

class KeyIsHere implements Exception {
  const KeyIsHere(this.vaultId);
  final String vaultId;

  @override
  String toString() => 'this device already holds a key to this vault';
}

enum KeyStage {
  unfinished(0),
  mayExist(1),
  finished(2),
  unsaved(2),
  linked(-1);

  const KeyStage(this._reach);
  final int _reach;

  bool covers(KeyStage now) =>
      now == this || this != linked && now != linked && now._reach <= _reach;
}

class ToldOfKey {
  const ToldOfKey(this.stage, {this.identity});
  final KeyStage stage;
  final List<int>? identity;
}

class KeyChanges {
  const KeyChanges._(this._store);
  final ZafeSecureStore _store;

  Future<StoredVault> read(String id) => _store.read(id);

  Future<List<StoredVault>> readAll() => _store.readAll();

  Future<KeyStage?> stageOf(String id) async {
    if (!(await _store.vaultIds()).contains(id)) return null;
    final v = await _store.read(id);
    if (v.ready) return KeyStage.finished;
    if (_store._unsaved.contains(id)) return KeyStage.unsaved;
    if (v.linked) return KeyStage.linked;
    return !isJoinInvite(v.invite) && await vaultMayExist(id)
        ? KeyStage.mayExist
        : KeyStage.unfinished;
  }

  Future<void> add({
    required String id,
    required List<int> identity,
    required String invite,
    String? createToken,
    List<int>? material,
  }) async {
    await _store._keepOtherKey(id, identity, mayReplaceReader: false);
    await _dropRemainsOfAnother(id, identity);
    await _store._writeBytes(_store._key(id, 'identity'), identity);
    await _store._storage.write(key: _store._key(id, 'invite'), value: invite);
    if (createToken != null) {
      await _store._storage.write(
        key: _store._key(id, 'createToken'),
        value: createToken,
      );
    }
    if (material != null) {
      await _store._writeBytes(_store._key(id, 'material'), material);
    }
    await _list(id);
  }

  Future<void> addLinked({
    required String id,
    required List<int> identity,
    required List<int> view,
  }) async {
    await _store._keepOtherKey(id, identity, mayReplaceReader: true);
    await _dropRemainsOfAnother(id, identity);
    await _store._writeBytes(_store._key(id, 'identity'), identity);
    await _store._writeBytes(_store._key(id, 'view'), view);
    await _list(id);
  }

  Future<void> _dropRemainsOfAnother(String id, List<int> identity) async {
    final before = await _store._readBytes(_store._key(id, 'identity'));
    if (listEquals(before, identity)) return;
    for (final field in _ofOneIdentity) {
      await _store._storage.delete(key: _store._key(id, field));
    }
    _store._unsaved.remove(id);
  }

  static const _ofOneIdentity = [
    'invite',
    'material',
    'view',
    'movedFrom',
    'createToken',
  ];

  Future<void> _list(String id) async {
    final ids = await _store.vaultIds();
    if (!ids.contains(id)) await _store._writeIds([...ids, id]);
  }

  Future<bool> writeMaterial(
    String id,
    List<int> material, {
    required List<int>? over,
    List<int>? identity,
  }) async {
    if (!(await _store.vaultIds()).contains(id)) return false;
    final now = await _store.read(id);
    if (!listEquals(now.material, over)) return false;
    if (identity != null && !listEquals(now.identity, identity)) {
      _store._unsaved.remove(id);
      return false;
    }
    try {
      await _store._writeBytes(_store._key(id, 'material'), material);
      _store._unsaved.remove(id);
    } catch (_) {
      if (over == null) _store._unsaved.add(id);
      rethrow;
    }
    return true;
  }

  Future<KeyStage?> remove(String id, {required ToldOfKey told}) async {
    final now = await stageOf(id);
    if (now != null) {
      final here = await _store._readBytes(_store._key(id, 'identity'));
      final isSameKey =
          here == null ||
          told.identity == null ||
          listEquals(here, told.identity);
      if (!isSameKey || !told.stage.covers(now)) return now;
    }
    await _store._erase(id);
    return null;
  }
}

class KeysUnreadable implements Exception {
  const KeysUnreadable(this.cause);
  final Object cause;

  @override
  String toString() => 'the saved keys can\'t be read';
}

class ZafeSecureStore {
  ZafeSecureStore._();
  static final instance = ZafeSecureStore._();

  static const _registryKey = 'zafe_vaults';

  final _SecretStorage _storage = usesSealedStore
      ? const _SealedStorage()
      : const _PatientStorage(
          FlutterSecureStorage(
            aOptions: AndroidOptions(resetOnError: false),
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
            mOptions: MacOsOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
              synchronizable: false,
            ),
          ),
        );

  static const _vaultPrefix = 'zafe_vault_';

  String _key(String id, String field) => '$_vaultPrefix${id}_$field';

  Future<Uint8List?> _readBytes(String key) async {
    final value = await _storage.read(key: key);
    return value == null ? null : base64Decode(value);
  }

  Future<void> _writeBytes(String key, List<int> bytes) =>
      _storage.write(key: key, value: base64Encode(bytes));

  Future<List<String>> vaultIds() async {
    final raw = await _storage.read(key: _registryKey);
    return raw == null ? [] : List<String>.from(jsonDecode(raw) as List);
  }

  Future<void> _writeIds(List<String> ids) =>
      _storage.write(key: _registryKey, value: jsonEncode(ids));

  Future<StoredVault> read(String id) async {
    final identity = await _readBytes(_key(id, 'identity'));
    final invite = await _storage.read(key: _key(id, 'invite'));
    final material = await _readBytes(_key(id, 'material'));
    return StoredVault(
      id: id,
      identity: identity,
      invite: invite,
      material: material,
      view: await _readBytes(_key(id, 'view')),
    );
  }

  Future<List<StoredVault>> readAll() async => [
    for (final id in await vaultIds()) await read(id),
  ];

  Future<void> _keepOtherKey(
    String id,
    List<int> identity, {
    required bool mayReplaceReader,
  }) async {
    if (!(await vaultIds()).contains(id)) return;
    final here = await _readBytes(_key(id, 'identity'));
    if (here == null || listEquals(here, identity)) return;
    final isReader =
        await _storage.read(key: _key(id, 'invite')) == null &&
        await _storage.read(key: _key(id, 'material')) == null;
    if (!isReader || !mayReplaceReader) throw KeyIsHere(id);
  }

  final _unsaved = <String>{};

  void expectMaterial(String id) => _unsaved.add(id);

  bool awaitsMaterial(String id) => _unsaved.contains(id);

  Future<void> _turn = Future.value();

  Future<T> change<T>(Future<T> Function(KeyChanges keys) act) {
    final done = _turn.then((_) => act(KeyChanges._(this)));
    _turn = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  @visibleForTesting
  void forgetTurns() {
    _turn = Future.value();
    _unsaved.clear();
  }

  Future<void> add({
    required String id,
    required List<int> identity,
    required String invite,
    String? createToken,
    List<int>? material,
  }) => change(
    (keys) => keys.add(
      id: id,
      identity: identity,
      invite: invite,
      createToken: createToken,
      material: material,
    ),
  );

  Future<void> addLinked({
    required String id,
    required List<int> identity,
    required List<int> view,
  }) =>
      change((keys) => keys.addLinked(id: id, identity: identity, view: view));

  Future<Uint8List?> readMovedFrom(String id) =>
      _readBytes(_key(id, 'movedFrom'));

  Future<void> writeMovedFrom(String id, List<int>? material) =>
      material == null
      ? _storage.delete(key: _key(id, 'movedFrom'))
      : _writeBytes(_key(id, 'movedFrom'), material);

  Future<String?> readLinks(String id) => _storage.read(key: _key(id, 'links'));

  Future<void> writeLinks(String id, String json) =>
      _storage.write(key: _key(id, 'links'), value: json);

  Future<String?> readTries(String id) => _storage.read(key: _key(id, 'tries'));

  Future<void> writeTries(String id, String? json) => json == null
      ? _storage.delete(key: _key(id, 'tries'))
      : _storage.write(key: _key(id, 'tries'), value: json);

  Future<String?> readNote(String key) => _storage.read(key: key);

  Future<void> writeNote(String key, String? value) async {
    final isVaultField =
        key.startsWith(_vaultPrefix) &&
        _vaultFields.any((field) => key.endsWith('_$field'));
    if (key == _registryKey || isVaultField) {
      throw ArgumentError('a note never changes a vault\'s own keys');
    }
    value == null
        ? await _storage.delete(key: key)
        : await _storage.write(key: key, value: value);
  }

  static const _pendingLinkKey = 'zafe_pending_link';

  Future<String?> readPendingLink() => _storage.read(key: _pendingLinkKey);

  Future<void> writePendingLink(String? json) => json == null
      ? _storage.delete(key: _pendingLinkKey)
      : _storage.write(key: _pendingLinkKey, value: json);

  Future<String?> setupCreateToken(String id) =>
      _storage.read(key: _key(id, 'createToken'));

  Future<void> forgetSetupCreateToken(String id) =>
      _storage.delete(key: _key(id, 'createToken'));

  Future<BigInt?> balance(String id) async {
    final raw = await _storage.read(key: _key(id, 'balance'));
    return raw == null ? null : BigInt.tryParse(raw);
  }

  Future<void> writeBalance(String id, BigInt zat) =>
      _storage.write(key: _key(id, 'balance'), value: zat.toString());

  static const _vaultFields = [
    'identity',
    'invite',
    'material',
    'balance',
    'createToken',
    'view',
    'links',
    'tries',
    'movedFrom',
    'walletKey',
  ];

  Future<void> _erase(String id) async {
    for (final field in _vaultFields) {
      await _storage.delete(key: _key(id, field));
    }
    await _writeIds([
      for (final x in await vaultIds())
        if (x != id) x,
    ]);
    _unsaved.remove(id);
  }
}

abstract interface class _SecretStorage {
  Future<String?> read({required String key});

  Future<void> write({required String key, required String? value});

  Future<void> delete({required String key});
}

class _SealedStorage implements _SecretStorage {
  const _SealedStorage();

  @override
  Future<String?> read({required String key}) => desktopStoreRead(key: key);

  @override
  Future<void> write({required String key, required String? value}) =>
      value == null
      ? desktopStoreDelete(key: key)
      : desktopStoreWrite(key: key, value: value);

  @override
  Future<void> delete({required String key}) => desktopStoreDelete(key: key);
}

class _PatientStorage implements _SecretStorage {
  const _PatientStorage(this._inner);
  final FlutterSecureStorage _inner;

  static const _timeout = Duration(seconds: 10);

  Future<T> _call<T>(String what, Future<T> Function() op) async {
    try {
      return await op().timeout(_timeout);
    } on TimeoutException {
      debugPrint(
        'secure storage: no answer to $what in ${_timeout.inSeconds}s, retrying',
      );
      return await op().timeout(_timeout);
    }
  }

  @override
  Future<String?> read({required String key}) =>
      _call('read', () => _inner.read(key: key));

  @override
  Future<void> write({required String key, required String? value}) =>
      _call('write', () => _inner.write(key: key, value: value));

  @override
  Future<void> delete({required String key}) =>
      _call('delete', () => _inner.delete(key: key));
}
