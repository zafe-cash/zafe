import 'package:zafe/src/rust/api/vault_ops.dart';

ProposalInfo proposal(
  String id, {
  ProposalStage stage = ProposalStage.open,
  MyVote myVote = MyVote.none,
  bool isMine = false,
  int expiryHeight = 0,
  String author = 'aa',
  List<String> rejections = const [],
  bool sentAnyway = false,
  String? canceller,
  int? sendsAtHeight,
  int? approveByHeight,
  bool oneMemberCancels = false,
  bool nobodyAskedToCancel = false,
}) => ProposalInfo(
  id: id,
  author: author,
  isMine: isMine,
  payments: [
    PaymentInfo(
      address: 'uregtest1abcdefghijklmnopqrstuvwxyz0123456789',
      amountZat: BigInt.from(150000000),
      memo: '',
    ),
  ],
  totalZat: BigInt.from(150000000),
  stage: stage,
  approvals: const [],
  rejections: rejections,
  myVote: myVote,
  threshold: 2,
  rejectionThreshold: 2,
  createdAt: BigInt.zero,
  expiryHeight: expiryHeight,
  sendsAtHeight: sendsAtHeight,
  approveByHeight: approveByHeight,
  holdsZat: BigInt.zero,
  steps: const [],
  cancelSigners: const [],
  sentAnyway: sentAnyway,
  oneMemberCancels: oneMemberCancels,
  competesWith: const [],
  nobodyAskedToCancel: nobodyAskedToCancel,
  canceller: canceller,
);

ReceivedInfo receipt(String txid, {bool coinbase = false}) => ReceivedInfo(
  txid: txid,
  amountZat: BigInt.from(250000000),
  minedHeight: 10,
  blockTimeSecs: 1700000000,
  confirmations: 3,
  memo: '',
  isCoinbase: coinbase,
);
