import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zafe/src/core/storage/zafe_secure_store.dart';
import 'package:zafe/src/features/old_vault/old_vault_words.dart';
import 'package:zafe/src/notifications/vault_watch.dart';
import 'package:zafe/src/rust/api/vault.dart' as rust;
import 'package:zafe/src/rust/frb_generated.dart';

const _vaultId = 'aa';

class _Api implements RustLibApi {
  final store = <String, String>{};

  @override
  Future<String?> crateApiDesktopStoreDesktopStoreRead({
    required String key,
  }) async => store[key];

  @override
  Future<void> crateApiDesktopStoreDesktopStoreWrite({
    required String key,
    required String value,
  }) async => store[key] = value;

  @override
  void crateApiAppInitLogCache({required String dir}) {}

  @override
  void crateApiSigningInitSigning({
    required String rootDir,
    required String appId,
  }) {}

  @override
  void crateApiSigningSetWindowShown({required bool shown}) {}

  @override
  rust.VaultSummary crateApiVaultVaultSummary({required List<int> material}) =>
      const rust.VaultSummary(
        vaultId: _vaultId,
        name: 'Ops fund',
        network: 'test',
        address: 'u1',
        threshold: 2,
        members: ['a', 'b', 'c'],
        birthdayHeight: 2,
      );

  @override
  Uint8List crateApiVaultWalletDbKey({
    required List<int> seeds,
    required String vaultId,
  }) => Uint8List(32);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('no server answers');
}

void main() {
  test('a vault with money hears about it while its server is down', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final support = Directory.systemTemp.createTempSync('zafe_server_down');
    addTearDown(() => support.deleteSync(recursive: true));
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => support.path,
    );
    final shown = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(
      const MethodChannel('dexterous.com/flutter/local_notifications'),
      (call) async {
        if (call.method == 'show') shown.add(call.arguments as Map);
        return true;
      },
    );
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    RustLib.initMock(api: _Api());
    final store = ZafeSecureStore.instance;
    await store.add(id: _vaultId, identity: Uint8List(64), invite: 'invite');
    await store.writeMaterial(_vaultId, [1]);
    await store.writeBalance(_vaultId, BigInt.from(5000000));

    await checkVaultAndNotify();
    await checkVaultAndNotify();

    expect(shown, hasLength(1));
    expect(shown.single['title'], 'Ops fund: move your money out now');
    final android = shown.single['platformSpecifics'] as Map;
    expect(android['style'], AndroidNotificationStyle.bigText.index);
    expect(
      (android['styleInformation'] as Map)['bigText'],
      kOldVaultWhy,
      reason: 'the reason is longer than one line',
    );
  });
}
