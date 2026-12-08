import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../rust/api/desktop_store.dart'
    show desktopStoreDelete, desktopStoreRead, desktopStoreWrite;
import '../security/desktop_secrets.dart' show usesSealedStore;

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

class ZafeSecureStore {
  ZafeSecureStore._();
  static final instance = ZafeSecureStore._();

  static const _registryKey = 'zafe_vaults';

  static const _legacyIdentityKey = 'zafe_identity_seeds';
  static const _legacyInviteKey = 'zafe_invite';
  static const _legacyMaterialKey = 'zafe_vault_material';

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

  Future<StoredVault> read(String id) async => StoredVault(
    id: id,
    identity: await _readBytes(_key(id, 'identity')),
    invite: await _storage.read(key: _key(id, 'invite')),
    material: await _readBytes(_key(id, 'material')),
    view: await _readBytes(_key(id, 'view')),
  );

  Future<List<StoredVault>> readAll() async => [
    for (final id in await vaultIds()) await read(id),
  ];

  Future<void> add({
    required String id,
    required List<int> identity,
    required String invite,
    String? createToken,
  }) async {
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

  static const _pendingLinkKey = 'zafe_pending_link';

  Future<String?> readPendingLink() => _storage.read(key: _pendingLinkKey);

  Future<void> writePendingLink(String? json) => json == null
      ? _storage.delete(key: _pendingLinkKey)
      : _storage.write(key: _pendingLinkKey, value: json);

  Future<String?> setupCreateToken(String id) =>
      _storage.read(key: _key(id, 'createToken'));

  Future<void> forgetSetupCreateToken(String id) =>
      _storage.delete(key: _key(id, 'createToken'));

  static const _recoveryKey = 'zafe_recovery_identity';

  Future<Uint8List?> readRecoveryIdentity() => _readBytes(_recoveryKey);

  Future<void> writeRecoveryIdentity(List<int> seeds) =>
      _writeBytes(_recoveryKey, seeds);

  Future<void> deleteRecoveryIdentity() async {
    await _storage.delete(key: _recoveryKey);
    await _storage.delete(key: _recoveryLinkKey);
    await _storage.delete(key: _recoveryConfirmedKey);
  }

  static const _recoveryConfirmedKey = 'zafe_recovery_confirmed';

  Future<List<String>> readRecoveryConfirmed() async {
    final raw = await _storage.read(key: _recoveryConfirmedKey);
    return raw == null || raw.isEmpty ? const [] : raw.split(',');
  }

  Future<void> writeRecoveryConfirmed(List<String> keys) =>
      _storage.write(key: _recoveryConfirmedKey, value: keys.join(','));

  static const _recoveryLinkKey = 'zafe_recovery_seat_link';

  Future<String?> readRecoveryLink() => _storage.read(key: _recoveryLinkKey);

  Future<void> writeRecoveryLink(String? link) => link == null
      ? _storage.delete(key: _recoveryLinkKey)
      : _storage.write(key: _recoveryLinkKey, value: link);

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
      'walletKey',
      'balance',
      'createToken',
      'view',
      'links',
      'movedFrom',
    ]) {
      await _storage.delete(key: _key(id, field));
    }
    await _writeIds([
      for (final x in await vaultIds())
        if (x != id) x,
    ]);
  }

  Future<StoredVault?> migrateLegacy(
    String Function(String invite) vaultIdOf,
  ) async {
    final invite = await _storage.read(key: _legacyInviteKey);
    final identity = await _readBytes(_legacyIdentityKey);
    if (invite == null || identity == null) return null;
    final id = vaultIdOf(invite);
    await add(id: id, identity: identity, invite: invite);
    final material = await _readBytes(_legacyMaterialKey);
    if (material != null) await writeMaterial(id, material);
    for (final key in [
      _legacyIdentityKey,
      _legacyInviteKey,
      _legacyMaterialKey,
    ]) {
      await _storage.delete(key: key);
    }
    return read(id);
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
