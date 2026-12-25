import 'dart:convert';
import 'dart:io';

class FailedChecks {
  FailedChecks(Directory vaultDir)
    : _file = File('${vaultDir.path}/failed_checks.json');

  final File _file;

  static const tellAfterDays = 3;

  Future<bool> failed(DateTime now) async {
    final secs = now.millisecondsSinceEpoch ~/ 1000;
    final kept = await _read();
    final before = kept == null || kept.since > secs ? null : kept;
    final since = before?.since ?? secs;
    final days = {...?before?.days, _dayOf(secs)};
    await _file.parent.create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(
      jsonEncode({'version': 1, 'since': since, 'days': days.toList()}),
      flush: true,
    );
    await tmp.rename(_file.path);
    return days.length >= tellAfterDays &&
        secs - since >= const Duration(days: tellAfterDays).inSeconds;
  }

  Future<bool> worked() async {
    final hadFailed = await _file.exists();
    if (hadFailed) await _file.delete();
    return hadFailed;
  }

  static int _dayOf(int secs) => secs ~/ const Duration(days: 1).inSeconds;

  Future<({int since, Set<int> days})?> _read() async {
    try {
      final json = jsonDecode(await _file.readAsString());
      return switch (json) {
        {'version': 1, 'since': final int since, 'days': final List days} => (
          since: since,
          days: days.whereType<int>().toSet(),
        ),
        _ => null,
      };
    } catch (_) {
      return null;
    }
  }
}
