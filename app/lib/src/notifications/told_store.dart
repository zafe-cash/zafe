import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'notices.dart';

class ToldStore {
  ToldStore(Directory vaultDir)
    : _file = File('${vaultDir.path}/told.json'),
      _lock = File('${vaultDir.path}/told.lock');

  final File _file;
  final File _lock;

  static const _staleAfter = Duration(seconds: 30);
  static const _retryEvery = Duration(milliseconds: 50);

  static final _turns = <String, Future<void>>{};

  @visibleForTesting
  static void forgetTurns() => _turns.clear();

  Future<Told?> read() async {
    try {
      return Told.fromJson(jsonDecode(await _file.readAsString()));
    } catch (_) {
      return null;
    }
  }

  Future<void> change(Future<Told> Function(Told? before) act) {
    final before = _turns[_file.path] ?? Future<void>.value();
    final turn = before.then((_) => _locked(act));
    _turns[_file.path] = turn.catchError((_) {});
    return turn;
  }

  Future<void> _locked(Future<Told> Function(Told? before) act) async {
    await _file.parent.create(recursive: true);
    await _take();
    try {
      final after = await act(await read());
      final tmp = File('${_file.path}.tmp');
      await tmp.writeAsString(jsonEncode(after.toJson()), flush: true);
      await tmp.rename(_file.path);
    } finally {
      try {
        await _lock.delete();
      } catch (_) {}
    }
  }

  Future<void> _take() async {
    while (true) {
      try {
        await _lock.create(exclusive: true);
        return;
      } on FileSystemException {
        try {
          final age = DateTime.now().difference(await _lock.lastModified());
          if (age > _staleAfter) {
            await _lock.delete();
            continue;
          }
        } on FileSystemException {
          if (!await _file.parent.exists()) rethrow;
        }
        await Future<void>.delayed(_retryEvery);
      }
    }
  }
}
