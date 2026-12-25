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
    for (final ending in const ['head', 'log']) {
      final kept = File('$logDir/$vaultId.$ending');
      if (await kept.exists()) await kept.delete();
    }
  }

  Future<void> deleteOldVault(String vaultId) async {
    await deleteVault(vaultId);
    await _deleteNamed(dbDir, 'vault-$vaultId.sqlite');
    await _deleteNamed(logDir, '$vaultId.');
  }

  Future<void> deleteOldRecovery() async {
    final dir = Directory('$_support/recovery');
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  static Future<void> _deleteNamed(String dir, String prefix) async {
    if (!await Directory(dir).exists()) return;
    final found = [
      await for (final entry in Directory(dir).list())
        if (entry.path.split(Platform.pathSeparator).last.startsWith(prefix))
          entry,
    ];
    for (final entry in found) {
      await entry.delete(recursive: true);
    }
  }
}
