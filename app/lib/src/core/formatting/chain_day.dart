import '../../rust/api/vault_ops.dart' as rust;

const kBlockSeconds = 25;

const _behindAfterSeconds = 20 * kBlockSeconds;

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String _two(int n) => n.toString().padLeft(2, '0');

String dayOf(DateTime t) =>
    '${_weekdays[t.weekday - 1]}, ${_months[t.month - 1]}\u00a0${t.day}';

String momentOf(DateTime t) =>
    '${_months[t.month - 1]}\u00a0${t.day}, ${_two(t.hour)}:${_two(t.minute)}';

String momentOfSeconds(BigInt unixSeconds) =>
    momentOf(DateTime.fromMillisecondsSinceEpoch(unixSeconds.toInt() * 1000));

class ChainClock {
  const ChainClock({
    required this.height,
    required this.tipTimeSecs,
    required this.now,
  });

  final int height;
  final int tipTimeSecs;
  final DateTime now;

  static ChainClock? of(rust.Balance? balance, {DateTime? now}) =>
      balance == null || balance.tipTimeSecs == BigInt.zero
      ? null
      : ChainClock(
          height: balance.height,
          tipTimeSecs: balance.tipTimeSecs.toInt(),
          now: now ?? DateTime.now(),
        );

  DateTime get tip => DateTime.fromMillisecondsSinceEpoch(tipTimeSecs * 1000);

  bool get behind => now.difference(tip).inSeconds > _behindAfterSeconds;

  DateTime at(int atHeight) =>
      tip.add(Duration(seconds: (atHeight - height) * kBlockSeconds));

  bool reached(int atHeight) => atHeight <= height;

  String day(int atHeight) {
    final t = at(atHeight);
    final ahead = t.difference(now);
    final text = !ahead.isNegative && ahead < const Duration(hours: 24)
        ? '${t.day == now.day ? 'today' : 'tomorrow'}, around\u00a0${_two(t.hour)}:00'
        : dayOf(t);
    return behind && !text.contains('around') ? 'about $text' : text;
  }

  double share(int fromHeight, int toHeight) {
    if (toHeight <= fromHeight) return 1;
    return ((height - fromHeight) / (toHeight - fromHeight)).clamp(0.0, 1.0);
  }

  int heightAt(BigInt unixSeconds) =>
      height - ((tipTimeSecs - unixSeconds.toInt()) / kBlockSeconds).round();
}
