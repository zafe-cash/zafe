import 'package:zafe/src/core/formatting/chain_day.dart';
import 'package:zafe/src/core/storage/member_names.dart';
import 'package:zafe/src/features/payments/cancel_words.dart';
import 'package:zafe/src/features/payments/payment_page_model.dart';
import 'package:zafe/src/rust/api/error.dart';
import 'package:zafe/src/rust/api/payees.dart' show PayeeCheck;
import 'package:zafe/src/rust/api/vault_ops.dart' as rust;

const me = 'a3f09c41d2e87b5566c0de19f4a2b7c8e1d0937a6b5c4d3e2f1a0b9c8d7e6f50';
const maya = '5e17b2c9a4d86f3310ab77e2c4d9f1086b3a2c5d7e9f0a1b2c3d4e5f6a7b8c9d';
const ravi = 'c84d1e0f2a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5d6e7f8091a2be8d7';
const members3 = [me, maya, ravi];
final names = SignerNames(
  local: const {maya: 'Maya', ravi: 'Ravi'},
  shared: const {},
);
const payee =
    'u1k3v8m2q9x7h5f4d6s8a0p2o4i6u8y0t2r4e6w8q0z9x7c5v3b1n2m4l6k8j0h2g4f6d8s0a';
const fullAddress =
    'u1l8xunezsvhq8fgzfl7404m450nwnd76zshscn6nfys7vyz2ywyh4cc5daaq0c7q2su5lqfh23sp7fkf3kt27ve5948mzpfdvckzaect2jtte308mkwlycj2u0eac077wu70vqcetkxf6nx4rv7n4fvqtxkhd9hk98j4pp7rhukz2';
final toFullAddress = rust.PaymentInfo(
  address: fullAddress,
  amountZat: zat(80),
  memo: 'Q1 grants',
);
final longMessage = List.filled(
  10,
  'Grant for the spring audit, second half.',
).join(' ');
final manyPayments = [
  for (var i = 1; i <= 12; i++)
    rust.PaymentInfo(
      address: '$payee$i',
      amountZat: zat(i),
      memo: 'Grant $i of the spring round, paid once the report is in',
    ),
];
const tipHeight = 3700000;

final now = DateTime(2026, 12, 22, 14, 5);
final proposedAt = DateTime(2026, 12, 22, 10);
final approveBy = DateTime(2026, 12, 23, 10);
final goesOut = DateTime(2026, 12, 24, 10);
final expires = DateTime(2026, 12, 26, 10);

BigInt secs(DateTime t) => BigInt.from(t.millisecondsSinceEpoch ~/ 1000);

int heightAt(DateTime t) =>
    tipHeight + t.difference(now).inSeconds ~/ kBlockSeconds;

ChainClock clockAt([DateTime? at]) => ChainClock(
  height: at == null ? tipHeight : heightAt(at),
  tipTimeSecs: secs(at ?? now).toInt(),
  now: at ?? now,
);

BigInt zat(num amount) => BigInt.from((amount * 100000000).round());

rust.ProposalStepInfo step(
  rust.ProposalStep kind,
  String author,
  DateTime at,
) => rust.ProposalStepInfo(step: kind, author: author, at: secs(at));

rust.ProposalInfo pay(
  String id, {
  num amount = 80,
  String memo = 'Q1 grants',
  String author = maya,
  rust.ProposalStage stage = rust.ProposalStage.open,
  List<String> approvals = const [maya],
  List<String> rejections = const [],
  bool waits = true,
  List<rust.ProposalStepInfo> steps = const [],
  List<String> cancelSigners = const [],
  rust.SpenderInfo? spender,
  DateTime? settled,
  DateTime? asked,
  bool sentAnyway = false,
  String? canceller,
  List<String> competesWith = const [],
  bool nobodyAsked = false,
  String? txid,
  num holds = 100,
  List<rust.PaymentInfo>? payments,
  int? mayGoOutUntil,
  rust.ServerDoubt? doubt,
  int threshold = 2,
  rust.ProposedAgainInfo? again,
}) => rust.ProposalInfo(
  proposedAgain: again,
  serverDoubt: doubt,
  mayGoOutUntilHeight: mayGoOutUntil,
  id: id,
  author: author,
  isMine: author == me,
  payments:
      payments ??
      [rust.PaymentInfo(address: payee, amountZat: zat(amount), memo: memo)],
  totalZat: zat(amount),
  stage: stage,
  approvals: approvals,
  rejections: rejections,
  myVote: approvals.contains(me)
      ? rust.MyVote.approved
      : rejections.contains(me)
      ? rust.MyVote.rejected
      : rust.MyVote.none,
  threshold: threshold,
  rejectionThreshold: 2,
  createdAt: secs(asked ?? proposedAt),
  txid: txid,
  expiryHeight: heightAt(expires),
  sendsAtHeight: waits ? heightAt(goesOut) : null,
  holdsZat: zat(holds),
  steps: steps,
  cancelSigners: cancelSigners,
  spender: spender,
  settledHeight: settled == null ? null : heightAt(settled),
  settledTimeSecs: settled == null ? null : secs(settled),
  sentAnyway: sentAnyway,
  oneMemberCancels: waits,
  canceller: canceller,
  competesWith: competesWith,
  approveByHeight: waits ? heightAt(approveBy) : null,
  nobodyAskedToCancel: nobodyAsked,
);

rust.ProposalInfo atOld(rust.ProposalInfo p) => rust.ProposalInfo(
  id: p.id,
  author: p.author,
  isMine: p.isMine,
  payments: p.payments,
  totalZat: p.totalZat,
  stage: p.stage,
  approvals: p.approvals,
  rejections: p.rejections,
  myVote: p.myVote,
  threshold: p.threshold,
  rejectionThreshold: p.rejectionThreshold,
  createdAt: p.createdAt,
  txid: p.txid,
  expiryHeight: p.expiryHeight,
  sendsAtHeight: p.sendsAtHeight,
  holdsZat: p.holdsZat,
  steps: p.steps,
  cancelSigners: p.cancelSigners,
  spender: p.spender,
  settledHeight: p.settledHeight,
  settledTimeSecs: p.settledTimeSecs,
  sentAnyway: p.sentAnyway,
  oneMemberCancels: p.oneMemberCancels,
  canceller: p.canceller,
  replacedBy: p.replacedBy,
  competesWith: p.competesWith,
  approveByHeight: p.approveByHeight,
  nobodyAskedToCancel: p.nobodyAskedToCancel,
  isAtTheOldAddress: true,
);

rust.ProposalInfo withHeld(rust.ProposalInfo p, rust.StillHeld held) =>
    rust.ProposalInfo(
      id: p.id,
      author: p.author,
      isMine: p.isMine,
      payments: p.payments,
      totalZat: p.totalZat,
      stage: p.stage,
      approvals: p.approvals,
      rejections: p.rejections,
      myVote: p.myVote,
      threshold: p.threshold,
      rejectionThreshold: p.rejectionThreshold,
      createdAt: p.createdAt,
      txid: p.txid,
      expiryHeight: p.expiryHeight,
      sendsAtHeight: p.sendsAtHeight,
      holdsZat: p.holdsZat,
      steps: p.steps,
      cancelSigners: p.cancelSigners,
      spender: p.spender,
      settledHeight: p.settledHeight,
      settledTimeSecs: p.settledTimeSecs,
      sentAnyway: p.sentAnyway,
      oneMemberCancels: p.oneMemberCancels,
      canceller: p.canceller,
      replacedBy: p.replacedBy,
      competesWith: p.competesWith,
      approveByHeight: p.approveByHeight,
      nobodyAskedToCancel: p.nobodyAskedToCancel,
      stillHeld: held,
    );

PaymentPageInput inputOf(
  rust.ProposalInfo p, {
  List<rust.ProposalInfo> all = const [],
  CancelFailure? cancelFailed,
  bool? replacesOld,
  String? cancelFirst,
  ChainClock? clock,
  rust.EarlierPayments? earlier,
  rust.UnapprovedSpendDetail? unapproved,
  bool hasLimit = false,
  List<PayeeCheck> payees = const [],
  bool isServerDown = false,
  int? maySendTwiceUntil,
  bool asksASecond = false,
}) => PaymentPageInput(
  maySendTwiceUntil: maySendTwiceUntil,
  asksASecond: asksASecond,
  isServerDown: isServerDown,
  hasLimit: hasLimit,
  proposal: p,
  me: me,
  members: members3,
  names: names,
  clock: clock ?? clockAt(),
  all: all,
  cancelFailed: cancelFailed,
  replacesOld: replacesOld,
  cancelFirst: cancelFirst,
  earlier: earlier,
  unapproved: unapproved,
  payees: payees,
);

rust.UnapprovedSpendDetail spent(
  String txid, {
  int minedHeight = tipHeight - 3,
  num left = 4.2,
  int blockTimeSecs = 0,
  List<rust.SpendPayee> payees = const [],
  bool hidden = false,
}) => rust.UnapprovedSpendDetail(
  txid: txid,
  minedHeight: minedHeight,
  leftZat: zat(left),
  blockTimeSecs: blockTimeSecs,
  payees: payees,
  hasHiddenPayees: hidden,
);

rust.ChainClockInfo serverClock(rust.HeightCheck check) => rust.ChainClockInfo(
  check: check,
  serverHeight: tipHeight + 90000,
  height: tipHeight + 40,
  waitsFromHeight: tipHeight,
  readToHeight: tipHeight + 90000,
);

rust.ChainClockInfo readUntil(
  int readTo,
  int height, {
  DateTime? lastFullCheck,
}) => rust.ChainClockInfo(
  check: rust.HeightCheck.fits,
  serverHeight: height,
  height: height,
  waitsFromHeight: height,
  readToHeight: readTo,
  unchecked: lastFullCheck == null
      ? null
      : rust.UncheckedInfo(sinceSecs: secs(lastFullCheck)),
);

const stillReading = ZafeError(
  kind: ZafeErrorKind.stillReading,
  message: '',
  endpoint: ZafeEndpoint.lightwalletd,
  reading: ReadProgress(readToHeight: 3543000, serverHeight: 3543405),
);

rust.ContactInfo contactWith({
  List<String> knowMore = const [],
  Map<String, DateTime> heard = const {},
  DateTime? quietSince,
  DateTime? readAt,
}) => rust.ContactInfo(
  readAt: secs(readAt ?? now),
  others: [
    for (final m in [maya, ravi])
      rust.HeardFrom(
        signer: m,
        lastHeardAt: heard[m] == null ? null : secs(heard[m]!),
        knowsOtherEntries: knowMore.contains(m),
      ),
  ],
  quietSince: quietSince == null ? null : secs(quietSince),
);

final sentBeforeTheChange = rust.SentBefore(
  payments: [
    for (final (kind, p) in [
      (
        rust.PastKind.movedToNewSigners,
        pay(
          'move',
          payments: const [],
          approvals: [maya, me],
          stage: rust.ProposalStage.sent,
          settled: DateTime(2026, 12, 21, 9, 12),
          txid:
              '7d1c90ab4e7d1c90ab4e7d1c90ab4e7d1c90ab4e7d1c90ab4e7d1c90ab4e0011',
        ),
      ),
      (
        rust.PastKind.cancelled,
        pay(
          'stopped',
          amount: 7,
          memo: 'Venue deposit',
          author: me,
          approvals: [me, ravi],
          stage: rust.ProposalStage.cancelled,
          canceller: me,
          settled: DateTime(2026, 12, 20, 16, 40),
        ),
      ),
      (
        rust.PastKind.broughtFromOldAddress,
        pay(
          'home',
          payments: const [],
          approvals: [maya, me],
          stage: rust.ProposalStage.sent,
          settled: DateTime(2026, 12, 17, 9),
          txid: 'home',
        ),
      ),
      (
        rust.PastKind.paid,
        pay(
          'paid',
          amount: 11,
          memo: 'Audit',
          approvals: [maya, ravi],
          stage: rust.ProposalStage.sent,
          settled: DateTime(2026, 12, 9, 11, 2),
          txid:
              '1190ab4e7d1c90ab4e7d1c90ab4e7d1c90ab4e7d1c90ab4e7d1c90ab4e7d22c4',
        ),
      ),
    ])
      rust.PastPayment(kind: kind, proposal: p, feeZat: zat(0.0002)),
  ],
  unlogged: [
    for (final (txid, amount, day, unapproved) in [
      ('gone', 3, DateTime(2026, 12, 19, 9), false),
      ('theft', 5, DateTime(2026, 12, 15, 9), true),
    ])
      rust.UnloggedSpend(
        txid: txid,
        leftZat: zat(amount),
        minedHeight: heightAt(day),
        blockTimeSecs: secs(day).toInt(),
        confirmations: 200,
        isUnapproved: unapproved,
      ),
  ],
);
