import '../core/formatting/member_label.dart';
import '../core/formatting/zec_amount.dart';
import '../core/privacy/amount_display.dart';
import '../features/proposals/proposal_status.dart' show needsMyAction;
import '../rust/api/members.dart' as rust_members;
import '../rust/api/payments.dart' as rust;
import '../rust/api/vault_ops.dart' as rust;

class VaultUpdate {
  const VaultUpdate({
    required this.proposalId,
    required this.title,
    required this.body,
  });

  final String proposalId;
  final String title;
  final String body;

  @override
  String toString() => 'VaultUpdate($proposalId, $title, $body)';
}

typedef SeenSnapshot = Map<String, String>;

const kReceivedPrefix = 'rx:';

const kReceivedMarker = 'rx:*';

String receivedKey(String txid) => '$kReceivedPrefix$txid';

const kUnapprovedPrefix = 'sp:';

String unapprovedKey(String txid) => '$kUnapprovedPrefix$txid';

const kUnapprovedSpendText = 'Check with the other signers now.';

String seenKey(rust.ProposalInfo p) => '${p.stage.name}/${p.myVote.name}';

List<VaultUpdate> vaultUpdates({
  required SeenSnapshot? previous,
  required List<rust.ProposalInfo> proposals,
  required String vaultName,
  required bool hideAmounts,
  List<rust.ReceivedInfo> received = const [],
  Map<String, String> names = const {},
  List<rust.UnapprovedSpendInfo> unapprovedSpends = const [],
}) {
  String? nameOf(String keyHex) {
    final n = names[keyHex]?.trim();
    return n == null || n.isEmpty ? null : '$n (${shortKey(keyHex)})';
  }

  final out = <VaultUpdate>[];
  for (final s in unapprovedSpends) {
    if (previous?.containsKey(unapprovedKey(s.txid)) ?? false) continue;
    out.add(
      VaultUpdate(
        proposalId: unapprovedKey(s.txid),
        title: '$vaultName: money left without approval',
        body:
            'A transaction spent this vault\'s funds with no approved payment. '
            'Open Zafe and check with the other signers now.',
      ),
    );
  }
  if (previous == null) return out;
  if (previous.containsKey(kReceivedMarker)) {
    for (final r in received) {
      if (previous.containsKey(receivedKey(r.txid))) continue;
      final amount = amountWithTicker(
        ZecAmount.fromZatoshi(r.amountZat).activity.amountText,
        hide: hideAmounts,
      );
      out.add(
        VaultUpdate(
          proposalId: receivedKey(r.txid),
          title:
              '$vaultName: ${r.isCoinbase ? 'mining reward' : 'payment'} received',
          body: hideAmounts ? 'Open Zafe to see it.' : '+$amount',
        ),
      );
    }
  }
  for (final p in proposals) {
    final before = previous[p.id];
    if (before == seenKey(p)) continue;
    final beforeStage = before?.split('/').first;
    final amount = amountWithTicker(
      ZecAmount.fromZatoshi(p.totalZat).activity.amountText,
      hide: hideAmounts,
    );
    final to = p.payments.length == 1
        ? compactAddress(p.payments.first.address)
        : '${p.payments.length} recipients';
    final what = p.payments.isEmpty
        ? 'Cancels a payment'
        : hideAmounts
        ? 'A payment'
        : '$amount to $to';
    VaultUpdate update(String title, String body) =>
        VaultUpdate(proposalId: p.id, title: '$vaultName: $title', body: body);

    switch (p.stage) {
      case rust.ProposalStage.open:
        if (before == null && !p.isMine && p.myVote == rust.MyVote.none) {
          final by = nameOf(p.author);
          out.add(
            update(
              'payment needs your approval',
              by == null
                  ? what
                  : '$by proposed ${hideAmounts ? 'a payment' : what}.',
            ),
          );
        }
      case rust.ProposalStage.notApproved:
      case rust.ProposalStage.expired:
        break;
      case rust.ProposalStage.waiting:
        if (beforeStage == rust.ProposalStage.waiting.name) break;
        out.add(
          update('payment approved', '$what. It sends itself after the delay.'),
        );
      case rust.ProposalStage.approved:
        if (beforeStage == rust.ProposalStage.approved.name) break;
        out.add(
          update('payment ready to send', '$what. Any signer can send it.'),
        );
      case rust.ProposalStage.sending:
      case rust.ProposalStage.sent:
        out.add(update('payment sent', what));
      case rust.ProposalStage.rejected:
        final by = [
          for (final k in p.rejections)
            if (nameOf(k) != null) nameOf(k)!,
        ];
        out.add(
          update(
            'payment rejected',
            by.isEmpty ? what : '$what. Rejected by ${by.join(', ')}.',
          ),
        );
      case rust.ProposalStage.cancelling:
      case rust.ProposalStage.stopped:
      case rust.ProposalStage.lost:
      case rust.ProposalStage.cancelled:
        if (beforeStage == rust.ProposalStage.cancelling.name) break;
        final canceller = p.canceller;
        final by = canceller == null ? null : nameOf(canceller);
        out.add(
          update(
            'payment cancelled',
            by == null ? what : '$what. Cancelled by $by.',
          ),
        );
    }
  }
  return out;
}

SeenSnapshot snapshotOf(
  List<rust.ProposalInfo>? proposals, {
  List<rust.ReceivedInfo>? received,
  List<rust.UnapprovedSpendInfo>? unapprovedSpends,
  SeenSnapshot previous = const {},
}) => {
  if (proposals == null)
    for (final e in previous.entries)
      if (!e.key.startsWith(kReceivedPrefix) &&
          !e.key.startsWith(kUnapprovedPrefix))
        e.key: e.value,
  if (unapprovedSpends == null)
    for (final e in previous.entries)
      if (e.key.startsWith(kUnapprovedPrefix)) e.key: e.value,
  if (unapprovedSpends != null)
    for (final s in unapprovedSpends) unapprovedKey(s.txid): '',
  if (proposals != null)
    for (final p in proposals) p.id: seenKey(p),
  if (received == null)
    for (final e in previous.entries)
      if (e.key.startsWith(kReceivedPrefix)) e.key: e.value,
  if (received != null) ...{
    kReceivedMarker: '',
    for (final r in received) receivedKey(r.txid): '',
  },
};

int changeStepsWaiting(List<rust_members.MemberChangeInfo> changes) => changes
    .where(
      (c) =>
          !c.isPutAway &&
          switch (c.action) {
            rust_members.MemberChangeAction.compareWords ||
            rust_members.MemberChangeAction.saveAndBackUp => true,
            rust_members.MemberChangeAction.approve => c.blockers.isEmpty,
            rust_members.MemberChangeAction.follow => c.canFollow,
            _ => false,
          },
    )
    .length;

int actionableCount(
  List<rust.ProposalInfo> proposals, {
  int? height,
  rust.PolicyInfo? policy,
  List<rust_members.MemberChangeInfo> changes = const [],
}) =>
    changeStepsWaiting(changes) +
    proposals.where((p) => needsMyAction(p, height: height)).length +
    (policy?.changes
            .where((c) => !c.accepted && !c.lapsed && !c.approvedByMe)
            .length ??
        0);

VaultUpdate draftUpdate({
  required String vaultName,
  required String cursor,
  required List<rust.ScannedPayment> payments,
  required bool hideAmounts,
}) {
  final total = payments.fold(BigInt.zero, (sum, p) => sum + p.amountZat);
  final what = payments.length == 1
      ? compactAddress(payments.first.address)
      : '${payments.length} recipients';
  return VaultUpdate(
    proposalId: 'draft:$cursor',
    title: '$vaultName: payment from your computer',
    body: hideAmounts || payments.isEmpty
        ? 'Open Zafe to check it.'
        : '${amountWithTicker(ZecAmount.fromZatoshi(total).activity.amountText, hide: false)} to $what. Open Zafe to check it.',
  );
}

VaultUpdate unknownComputerUpdate({required String vaultName}) => VaultUpdate(
  proposalId: 'linked-computers',
  title: '$vaultName: a computer you didn\'t link',
  body:
      'It can see the balance and payments. If you restored this phone, it may be your own computer. Open Zafe to check.',
);

VaultUpdate linkedComputerUpdate({
  required String vaultName,
  required String computer,
  required String when,
}) => VaultUpdate(
  proposalId: 'linked-computers',
  title: '$vaultName: you linked a computer',
  body: '$computer, $when. Not you? Open Zafe to unlink it.',
);
