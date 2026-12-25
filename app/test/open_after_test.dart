import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/services/desktop_update.dart';

void main() {
  late Directory folder;
  late File opened;
  late String program;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('zafe_open_after');
    opened = File('${folder.path}/opened');
    program = '${folder.path}/zafe';
    await File(program).writeAsString('#!/bin/sh\n: > "${opened.path}"\n');
    await Process.run('chmod', ['755', program]);
  });

  tearDown(() => folder.delete(recursive: true));

  Future<bool> opensWithin(Duration limit) async {
    final watch = Stopwatch()..start();
    while (watch.elapsed < limit) {
      if (opened.existsSync()) return true;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return false;
  }

  test('the new version opens only once the old one has closed', () async {
    final old = await Process.start('sleep', ['30']);
    await openAfter(program, old.pid);
    expect(await opensWithin(const Duration(seconds: 1)), isFalse);
    old.kill();
    expect(await opensWithin(const Duration(seconds: 5)), isTrue);
  }, skip: !Platform.isLinux);

  test('an app that hides its executable still counts as open', () async {
    const init = 1;
    final sees = await Process.run('/bin/sh', ['-c', '[ -e /proc/$init/exe ]']);
    if (sees.exitCode == 0) {
      markTestSkipped('this user can read every executable');
      return;
    }
    final waiting = await openAfter(program, init);
    addTearDown(() => Process.killPid(waiting.pid));
    expect(await opensWithin(const Duration(seconds: 2)), isFalse);
  }, skip: !Platform.isLinux);
}
