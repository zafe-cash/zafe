import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'zafe_paths.dart';
import 'zafe_secure_store.dart';

class VaultSummaryInfo {
  const VaultSummaryInfo({
    this.balanceZat,
    this.actionable = 0,
    this.backedUp = false,
    this.backedUpAt,
    this.syncedAt,
  });
  final BigInt? balanceZat;
  final int actionable;

  final bool backedUp;

  final DateTime? backedUpAt;

  final DateTime? syncedAt;
}

class VaultSummaries {
  static final ValueNotifier<int> changes = ValueNotifier(0);

  static Future<bool> anyWaiting(Iterable<String> vaultIds) async {
    for (final id in vaultIds) {
      if ((await _readFile(id)).actionable > 0) return true;
    }
    return false;
  }

  static Future<bool> anyWaitingHere() async {
    final dir = Directory((await ZafePaths.get()).vaultsDir);
    if (!await dir.exists()) return false;
    return anyWaiting([
      await for (final entry in dir.list())
        if (entry is Directory) entry.path.split(Platform.pathSeparator).last,
    ]);
  }

  static Future<File> _file(String vaultId) async =>
      File('${(await ZafePaths.get()).vaultDir(vaultId)}/summary.json');

  static Future<VaultSummaryInfo> read(String vaultId) async {
    final file = await _readFile(vaultId);
    return VaultSummaryInfo(
      balanceZat: await _balance(vaultId),
      actionable: file.actionable,
      backedUp: file.backedUp,
      backedUpAt: file.backedUpAt,
      syncedAt: file.syncedAt,
    );
  }

  static Future<BigInt?> _balance(String vaultId) async {
    try {
      return await ZafeSecureStore.instance.balance(vaultId);
    } catch (_) {
      return null;
    }
  }

  static Future<VaultSummaryInfo> _readFile(String vaultId) async {
    try {
      final j = jsonDecode(await (await _file(vaultId)).readAsString()) as Map;
      return VaultSummaryInfo(
        actionable: (j['actionable'] as int?) ?? 0,
        backedUp: (j['backedUp'] as bool?) ?? false,
        backedUpAt: _dateOf(j['backedUpAt']),
        syncedAt: _dateOf(j['syncedAt']),
      );
    } catch (_) {
      return const VaultSummaryInfo();
    }
  }

  static DateTime? _dateOf(Object? millis) =>
      millis is int ? DateTime.fromMillisecondsSinceEpoch(millis) : null;

  static Future<void> _queue = Future.value();

  @visibleForTesting
  static void forgetQueue() => _queue = Future.value();

  static Future<void> write(
    String vaultId, {
    BigInt? balanceZat,
    int? actionable,
    bool? backedUp,
    DateTime? backedUpAt,
    DateTime? syncedAt,
  }) {
    final next = _queue.then((_) async {
      try {
        if (balanceZat != null && balanceZat != await _balance(vaultId)) {
          await ZafeSecureStore.instance.writeBalance(vaultId, balanceZat);
        }
        final old = await _readFile(vaultId);
        final f = await _file(vaultId);
        await f.parent.create(recursive: true);
        final tmp = File(
          '${f.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
        );
        await tmp.writeAsString(
          jsonEncode({
            'actionable': actionable ?? old.actionable,
            'backedUp': backedUp ?? old.backedUp,
            'backedUpAt': (backedUp == null ? old.backedUpAt : backedUpAt)
                ?.millisecondsSinceEpoch,
            'syncedAt': (syncedAt ?? old.syncedAt)?.millisecondsSinceEpoch,
          }),
        );
        await tmp.rename(f.path);
        changes.value++;
      } catch (_) {}
    });
    _queue = next;
    return next;
  }
}
