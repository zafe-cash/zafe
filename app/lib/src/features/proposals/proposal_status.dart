import '../../core/formatting/chain_day.dart';
import '../../rust/api/vault_ops.dart' as rust;

int blocksToSeconds(int from, int to) =>
    to <= from ? 0 : (to - from) * kBlockSeconds;

bool proposalSent(rust.ProposalInfo? p) =>
    p?.stage == rust.ProposalStage.sending ||
    p?.stage == rust.ProposalStage.sent;

bool proposalClosed(rust.ProposalInfo p) => switch (p.stage) {
  rust.ProposalStage.rejected ||
  rust.ProposalStage.notApproved ||
  rust.ProposalStage.stopped ||
  rust.ProposalStage.cancelled ||
  rust.ProposalStage.lost ||
  rust.ProposalStage.expired => true,
  _ => false,
};

String blocksIn(int from, int to) {
  final seconds = blocksToSeconds(from, to);
  final minutes = (seconds / 60).round();
  final hours = (seconds / 3600).round();
  final days = (seconds / 86400).round();
  String n(int v, String unit) => '$v $unit${v == 1 ? '' : 's'}';
  if (minutes < 60) return 'about ${n(minutes < 1 ? 1 : minutes, 'minute')}';
  if (hours < 36) return 'about ${n(hours, 'hour')}';
  return 'about ${n(days, 'day')}';
}

bool needsMyAction(rust.ProposalInfo p, {int? height, bool isMoving = false}) =>
    !(height != null && p.expiryHeight > 0 && height >= p.expiryHeight) &&
    ((p.stage == rust.ProposalStage.open &&
            p.myVote == rust.MyVote.none &&
            !(p.proposedAgain?.iApproved ?? false) &&
            !isMoving) ||
        p.stage == rust.ProposalStage.approved);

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

String formatTimestamp(BigInt unixSeconds) {
  final t = DateTime.fromMillisecondsSinceEpoch(unixSeconds.toInt() * 1000);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${_months[t.month - 1]} ${t.day}, ${two(t.hour)}:${two(t.minute)}';
}
