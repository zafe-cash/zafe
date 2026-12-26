import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../rust/api/desktop_store.dart'
    show desktopStoreDelete, desktopStoreRead, desktopStoreWrite;
import '../security/desktop_secrets.dart' show usesSealedStore;
import 'old_vault.dart';

const kOldRecoveryId = 'old-recovery';

class StoredVault {
  const StoredVault({
    required this.id,
    this.identity,
    this.invite,
    this.material,
    this.view,
    this.old,
  });

  final String id;
  final Uint8List? identity;
  final String? invite;

  final Uint8List? material;

  final Uint8List? view;

  final OldVault? old;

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

class ZafeSecureStore {
  ZafeSecureStore._();
  static final instance = ZafeSecureStore._();

  static const _registryKey = 'zafe_vaults';

  final _SecretStorage _storage = usesSealedStore
      ? const _SealedStorage()
      : const _PatientStorage(
          FlutterSecureStorage(
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
            mOptions: MacOsOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
              synchronizable: false,
            ),
          ),
        );

  String _key(String id, String field) => 'zafe_vault_${id}_$field';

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
    final old = OldVault.of(
      identity: identity,
      material: material,
      invite: invite,
    );
    if (old != null) return StoredVault(id: id, old: old);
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
    if (await _hasOldRecovery())
      const StoredVault(id: kOldRecoveryId, old: OldVault.recovery),
  ];

  static const _oldRecoveryFields = [
    'zafe_recovery_seat_link',
    'zafe_recovery_confirmed',
    'zafe_recovery_identity',
  ];

  Future<bool> _hasOldRecovery() async {
    for (final key in _oldRecoveryFields.take(2)) {
      if ((await _storage.read(key: key) ?? '').isNotEmpty) return true;
    }
    return false;
  }

  Future<void> removeOldRecovery() async {
    for (final key in _oldRecoveryFields) {
      await _storage.delete(key: key);
    }
  }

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

  Future<void> add({
    required String id,
    required List<int> identity,
    required String invite,
    String? createToken,
  }) async {
    await _keepOtherKey(id, identity, mayReplaceReader: false);
    await _writeBytes(_key(id, 'identity'), identity);
    await _storage.write(key: _key(id, 'invite'), value: invite);
    if (createToken != null) {
      await _storage.write(key: _key(id, 'createToken'), value: createToken);
    }
    final ids = await vaultIds();
    if (!ids.contains(id)) await _writeIds([...ids, id]);
  }

  Future<void> writeMaterial(String id, List<int> material) =>
      _writeBytes(_key(id, 'material'), material);

  Future<void> addLinked({
    required String id,
    required List<int> identity,
    required List<int> view,
  }) async {
    await _keepOtherKey(id, identity, mayReplaceReader: true);
    await _writeBytes(_key(id, 'identity'), identity);
    await _writeBytes(_key(id, 'view'), view);
    final ids = await vaultIds();
    if (!ids.contains(id)) await _writeIds([...ids, id]);
  }

  Future<Uint8List?> readMovedFrom(String id) =>
      _readBytes(_key(id, 'movedFrom'));

  Future<void> writeMovedFrom(String id, List<int>? material) =>
      material == null
      ? _storage.delete(key: _key(id, 'movedFrom'))
      : _writeBytes(_key(id, 'movedFrom'), material);

  Future<String?> readLinks(String id) => _storage.read(key: _key(id, 'links'));

  Future<void> writeLinks(String id, String json) =>
      _storage.write(key: _key(id, 'links'), value: json);

  Future<String?> readNote(String key) => _storage.read(key: key);

  Future<void> writeNote(String key, String? value) => value == null
      ? _storage.delete(key: key)
      : _storage.write(key: key, value: value);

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

  Future<void> remove(String id) async {
    for (final field in [
      'identity',
      'invite',
      'material',
      'balance',
      'createToken',
      'view',
      'links',
      'movedFrom',
      'walletKey',
    ]) {
      await _storage.delete(key: _key(id, field));
    }
    await _writeIds([
      for (final x in await vaultIds())
        if (x != id) x,
    ]);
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
