import '../errors/sync_failure.dart' show fromUnixSeconds;

String? dayOf(BigInt? secs) {
  final at = fromUnixSeconds(secs);
  if (at == null) return null;
  const months = [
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
  return '${months[at.month - 1]} ${at.day}';
}
