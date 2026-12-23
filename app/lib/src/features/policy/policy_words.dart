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

String kindLabel(PolicyChangeKind kind) => switch (kind) {
  PolicyChangeKind.looser => 'Looser',
  PolicyChangeKind.stricter => 'Stricter',
  PolicyChangeKind.off => 'Off',
};

List<String> changedParts(SpendingPolicy? now, SpendingPolicy? next) {
  if (next == null) return const ['No spending policy'];
  if (now == null) {
    return ['Up to ${limitText(next)} in ${daysText(next.periodDays)}'];
  }
  return [
    if (next.limitZat != now.limitZat)
      'Limit ${limitNumber(now)} \u2192 ${limitText(next)}',
    if (next.periodDays != now.periodDays)
      'Every ${now.periodDays} \u2192 ${daysText(next.periodDays)}',
    if (next.delayDays != now.delayDays)
      'Out after ${shownDelayDays(now)} \u2192 ${daysText(shownDelayDays(next))}',
  ];
}

String unchangedParts(SpendingPolicy? now, SpendingPolicy? next) {
  if (now == null) {
    return next == null
        ? ''
        : 'Over it, out after ${daysText(shownDelayDays(next))}';
  }
  if (next == null) {
    return 'Now ${limitText(now)} every ${daysText(now.periodDays)}, out after ${daysText(shownDelayDays(now))}';
  }
  final same = [
    if (next.limitZat == now.limitZat) 'limit ${limitText(now)}',
    if (next.periodDays == now.periodDays) 'every ${daysText(now.periodDays)}',
    if (next.delayDays == now.delayDays)
      'out after ${daysText(shownDelayDays(now))}',
  ];
  return same.isEmpty ? '' : 'Still ${same.join(', ')}';
}

String changeSummary(SpendingPolicy? now, SpendingPolicy? next) {
  if (next == null) return 'No spending policy';
  if (now == null) return policyShort(next);
  final parts = [
    if (next.limitZat != now.limitZat)
      'Limit ${limitText(next)}, now ${limitNumber(now)}',
    if (next.periodDays != now.periodDays)
      'Every ${daysText(next.periodDays)}, now ${now.periodDays}',
    if (next.delayDays != now.delayDays)
      'Out after ${daysText(shownDelayDays(next))}, now ${shownDelayDays(now)}',
  ];
  return parts.isEmpty ? policyShort(next) : parts.join(' · ');
}

bool changeOpen(rust.PolicyChangeInfo change) =>
    !change.accepted && !change.lapsed;
