import '../../core/formatting/chain_day.dart';
import '../../core/formatting/zec_amount.dart';
import '../../rust/api/vault.dart' show SpendingPolicy;
import '../../rust/api/vault_ops.dart' as rust;
import '../payments/payment_page_model.dart' show daysText, zecText;

int shownDelayDays(SpendingPolicy policy) => policy.delayDays + 1;

String limitText(SpendingPolicy policy) => zecText(policy.limitZat);

String limitNumber(SpendingPolicy policy) =>
    ZecAmount.fromZatoshi(policy.limitZat).activity.amountText;

String policyShort(SpendingPolicy? policy) => policy == null
    ? 'Off'
    : '${limitText(policy)} in ${daysText(policy.periodDays)}';

enum PolicyChangeKind { looser, stricter, off }

PolicyChangeKind changeKind(SpendingPolicy? next, {required bool waits}) =>
    next == null
    ? PolicyChangeKind.off
    : waits
    ? PolicyChangeKind.looser
    : PolicyChangeKind.stricter;

String changeVerb(
  SpendingPolicy? now,
  SpendingPolicy? next,
  PolicyChangeKind kind,
) {
  if (next == null) return 'turns off the limit';
  if (now == null) return 'sets a limit';
  final amountOnly =
      next.periodDays == now.periodDays && next.delayDays == now.delayDays;
  return switch (kind) {
    PolicyChangeKind.looser =>
      amountOnly ? 'raises the limit' : 'loosens the limit',
    _ => amountOnly ? 'lowers the limit' : 'tightens the limit',
  };
}

String changeTag(
  SpendingPolicy? now,
  SpendingPolicy? next,
  PolicyChangeKind kind,
) {
  final verb = changeVerb(now, next, kind);
  return '${verb[0].toUpperCase()}${verb.substring(1)}';
}

const kTurnOff = 'Turn off the limit';

List<String> changedParts(SpendingPolicy? now, SpendingPolicy? next) {
  if (next == null) return const [kTurnOff];
  if (now == null) {
    return ['Up to ${limitText(next)} in ${daysText(next.periodDays)}'];
  }
  return [
    if (next.limitZat != now.limitZat)
      'Limit ${limitNumber(now)} \u2192 ${limitText(next)}',
    if (next.periodDays != now.periodDays)
      'Counted over ${now.periodDays} \u2192 ${daysText(next.periodDays)}',
    if (next.delayDays != now.delayDays)
      'Wait ${shownDelayDays(now)} \u2192 ${daysText(shownDelayDays(next))}',
  ];
}

String unchangedParts(SpendingPolicy? now, SpendingPolicy? next) {
  if (now == null) {
    return next == null
        ? ''
        : 'Larger payments wait ${daysText(shownDelayDays(next))}.';
  }
  if (next == null) {
    return 'Now ${limitText(now)} in ${daysText(now.periodDays)}, and larger payments wait ${daysText(shownDelayDays(now))}.';
  }
  return [
    if (next.limitZat == now.limitZat) 'The limit stays ${limitText(now)}.',
    if (next.periodDays == now.periodDays)
      'Still counted over ${daysText(now.periodDays)}.',
    if (next.delayDays == now.delayDays)
      'Larger payments still wait ${daysText(shownDelayDays(now))}.',
  ].join(' ');
}

String approveInTime(SpendingPolicy policy) =>
    'Waits ${daysText(shownDelayDays(policy))}, and any signer can cancel. Approve it in the first day, so ${daysText(policy.delayDays)} ${policy.delayDays == 1 ? 'is' : 'are'} left to cancel.';

const kOneCantStopChange = 'One signer alone can\'t stop it.';

String stopsWhen(ChainClock? clock, int at, int k, int n) =>
    'Stops when $k of $n agree${clock == null ? '' : ', before ${clock.day(at)}'}. $kOneCantStopChange';

String sayNo({
  required String? tell,
  required int threshold,
  required bool goesAhead,
}) => [
  'To say no, don\'t approve.',
  goesAhead
      ? 'Without $threshold approvals the change goes ahead.'
      : 'Without $threshold approvals nothing changes.',
  if (tell != null) tellYourself(tell),
].join(' ');

String tellYourself(String who) => 'Zafe doesn\'t tell the others: call $who.';

String changeSummary(SpendingPolicy? now, SpendingPolicy? next) {
  if (next == null) return kTurnOff;
  if (now == null) return policyShort(next);
  final parts = changedParts(now, next);
  return parts.isEmpty ? policyShort(next) : parts.join(' · ');
}

bool changeOpen(rust.PolicyChangeInfo change) =>
    !change.accepted && !change.lapsed;
