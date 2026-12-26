import '../../core/formatting/quoted_message.dart';
import '../../core/formatting/chain_day.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/security/unlock_act.dart';
import '../../rust/api/vault_ops.dart' as rust;
import 'payment_page_model.dart' show kAnyCanCancel, paymentWaits;

const kNow = 'Now';
const kNoUndo = 'It can\'t be undone.';
const kApprovalStands = 'You can\'t take your approval back.';
const kFeeOnly = 'Back to the vault';

UnlockAct paymentAct(
  rust.ProposalInfo p, {
  required String title,
  List<(String, String)> facts = const [],
  String? line,
  bool hide = false,
}) => UnlockAct(
  title: title,
  amount: hide || p.payments.isEmpty
      ? null
      : ZecAmount.fromZatoshi(p.totalZat).receipt.amountText,
  address: p.payments.length == 1 ? p.payments.first.address : null,
  payees: [
    if (p.payments.length > 1 && !hide)
      for (final x in p.payments)
        (x.address, ZecAmount.fromZatoshi(x.amountZat).receipt.amountText),
  ],
  facts: [
    if (p.payments.isEmpty)
      ('To', kFeeOnly)
    else if (p.payments.length > 1)
      ('To', '${p.payments.length} recipients'),
    ...facts,
  ],
  line: line,
);

String goesOutIfApproved(rust.ProposalInfo p, ChainClock? clock) {
  final missing = p.threshold - p.approvals.length - 1;
  if (missing > 0) {
    final day = _waitDay(p, clock);
    final others = 'when $missing more approve${missing == 1 ? 's' : ''}';
    return day == null ? 'W${others.substring(1)}' : '$day, $others';
  }
  if (!paymentWaits(p)) return kNow;
  return _waitDay(p, clock) ?? 'After the wait';
}

String? _waitDay(rust.ProposalInfo p, ChainClock? clock) {
  final at = p.sendsAtHeight;
  if (at == null || clock == null) return null;
  final day = clock.day(at);
  return day.isEmpty ? null : _capital(day);
}

UnlockAct approveAct(rust.ProposalInfo p, {required ChainClock? clock}) =>
    paymentAct(
      p,
      title: 'Approve this payment',
      facts: [('Goes out', goesOutIfApproved(p, clock))],
      line: paymentWaits(p)
          ? p.oneMemberCancels
                ? kAnyCanCancel
                : null
          : p.approvals.length + 1 < p.threshold
          ? kApprovalStands
          : kNoUndo,
    );

UnlockAct sendAct(rust.ProposalInfo p, {required ChainClock? clock}) =>
    paymentAct(
      p,
      title: 'Send this payment',
      facts: const [('Goes out', kNow)],
    );

UnlockAct cancelAct(
  rust.ProposalInfo p, {
  required String action,
  bool hide = false,
}) => paymentAct(
  p,
  hide: hide,
  title: '$action this payment',
  facts: [
    if (p.approvals.length < p.threshold)
      ('Approvals', '${p.approvals.length} of ${p.threshold}'),
  ],
);

UnlockAct namedPayment(rust.ProposalInfo p, {bool hide = false}) => paymentAct(
  p,
  hide: hide,
  title: '',
  facts: [
    if (p.payments.length == 1)
      if (quotedMessage(p.payments.single.memo) case final said?)
        ('Message', said),
  ],
);

UnlockAct proposeAct(
  List<rust.PaymentInput> payments,
  rust.PaymentQuote quote,
  ChainClock? clock,
) {
  final at = quote.sendsAtHeight;
  final total = payments.fold(BigInt.zero, (sum, p) => sum + p.amountZat);
  return UnlockAct(
    title: 'Propose and approve this payment',
    amount: ZecAmount.fromZatoshi(total).receipt.amountText,
    address: payments.length == 1 ? payments.first.address : null,
    payees: [
      if (payments.length > 1)
        for (final p in payments)
          (p.address, ZecAmount.fromZatoshi(p.amountZat).receipt.amountText),
    ],
    facts: [
      if (payments.length > 1) ('To', '${payments.length} recipients'),
      if (at != null && clock != null) ('Goes out', _capital(clock.day(at))),
    ],
    line: at == null ? null : kAnyCanCancel,
  );
}

String _capital(String text) =>
    text.isEmpty ? text : '${text[0].toUpperCase()}${text.substring(1)}';
