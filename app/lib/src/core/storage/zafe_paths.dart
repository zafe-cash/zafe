import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../config/network_config.dart';

class ZafePaths {
  const ZafePaths._(this.dbDir, this._support);

  final String dbDir;
  final String _support;

  String get vaultsDir => '$_support/vaults';

  String vaultDir(String vaultId) => '$vaultsDir/$vaultId';

  Future<String> stateDir(String vaultId) async {
    final dir = Directory('${vaultDir(vaultId)}/state');
    await dir.create(recursive: true);
    return dir.path;
  }

  String get logDir => '$_support/log';

  String get torDir => '$_support/tor';

  String get diagnosticsDir => '$_support/diagnostics';

  String get notificationsDir => '$_support/notifications';

  static ZafePaths? _cached;

  static Future<ZafePaths> get() async {
    final cached = _cached;
    if (cached != null) return cached;
    final support = await _supportDir();
    return _cached = ZafePaths._(support, support);
  }

  static Future<String> _supportDir() async {
    final local = Platform.isWindows
        ? Platform.environment['LOCALAPPDATA']
        : null;
    if (local == null || local.isEmpty) {
      return (await getApplicationSupportDirectory()).path;
    }
    final dir = Directory('$local\\Zafe\\$kDesktopAppId');
    await dir.create(recursive: true);
    return dir.path;
  }

  Future<void> deleteVault(String vaultId) async {
    final dir = Directory(vaultDir(vaultId));
    if (await dir.exists()) await dir.delete(recursive: true);
    final log = File('$logDir/$vaultId.log');
    if (await log.exists()) await log.delete();
  }
}
