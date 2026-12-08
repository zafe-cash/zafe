import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/config/network_upgrade.dart';
import '../core/errors/zafe_error_copy.dart';
import '../core/formatting/member_label.dart';
import '../core/formatting/zec_amount.dart';
import '../core/privacy/amount_display.dart';
import '../core/privacy/privacy_mask.dart';
import '../core/security/desktop_secrets.dart' show thisDevice;
import '../core/storage/member_names.dart' show SignerNames;
import '../core/theme/app_theme.dart';
import '../core/widgets/action_button.dart' show ActionCancelled;
import '../core/widgets/mobile/zafe_detail.dart' show SignerTile;
import '../features/proposals/proposal_status.dart';
import '../providers/privacy_mode_provider.dart';
import '../providers/proposals_provider.dart';
import '../rust/api/error.dart';
import '../rust/api/proposals.dart' as rust;
import '../rust/api/signing.dart' show AnchorKind;
import 'desk_security_chip.dart' show anchorStateProvider;
import 'desk_activity_parts.dart';
import 'desktop_kit.dart';

String _zec(BigInt zat, {bool hide = false}) =>
    amountWithTicker(ZecAmount.fromZatoshi(zat).balance.amountText, hide: hide);

class DeclineRefusals extends Notifier<Map<String, AnchorKind>> {
  @override
  Map<String, AnchorKind> build() => const {};

  void refuse(String id, AnchorKind kind) => state = {...state, id: kind};
}

final declineRefusedProvider =
    NotifierProvider<DeclineRefusals, Map<String, AnchorKind>>(
      DeclineRefusals.new,
    );

Future<void> deskDecline(
  WidgetRef ref,
  String id,
  Future<void> Function() decline,
) async {
  try {
    await decline();
  } on ZafeError catch (e) {
    if (e.kind != ZafeErrorKind.alreadySigned) rethrow;
    ref.invalidate(anchorStateProvider);
    final anchor = await ref
        .read(anchorStateProvider.future)
        .catchError((_) => null);
    if (anchor == null || !anchor.failClosed) rethrow;
    ref.read(declineRefusedProvider.notifier).refuse(id, anchor.kind);
    throw const ActionCancelled();
  }
}

String declineRefusedNote(
  AnchorKind kind, {
  required String proposer,
  required bool mine,
}) {
  final why = kind == AnchorKind.tpm
      ? 'This computer\'s security chip lost its signing record, so it can\'t decline.'
      : 'This computer restarted or slept since this payment came in, so it can\'t decline.';
  return mine ? '$why Cancel it instead.' : '$why $proposer can cancel.';
}

class DeskReviewDocument extends ConsumerWidget {
  const DeskReviewDocument({
    super.key,
    required this.proposal,
    required this.members,
    required this.me,
    required this.names,
    required this.height,
    this.checkLive = true,
  });

  final rust.ProposalInfo proposal;
  final List<String> members;
  final String? me;
  final SignerNames names;
  final int? height;
  final bool checkLive;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final p = proposal;
    final hide = ref.watch(privacyModeProvider);
    final review = checkLive ? ref.watch(proposalReviewProvider(p.id)) : null;
    final r = review?.value;
    final sweep = p.payments.isEmpty;
    final amountZat = sweep
        ? (r?.verified == true ? r!.changeZat : null)
        : p.totalZat;
    final who = memberLabel(p.author, me: me, names: names);
    final asks = p.author == me
        ? (sweep ? 'You proposed moving funds' : 'You proposed sending')
        : (sweep ? '$who asks to move funds' : '$who asks to send');
    return Container(
      decoration: BoxDecoration(
        color: d.surface,
        borderRadius: BorderRadius.circular(24),
        boxShadow: deskRaisedShadow(d),
      ),
      clipBehavior: Clip.antiAlias,
      child: SelectionArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(36, 30, 36, 26),
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment.topRight,
                  radius: 1.4,
                  colors: [
                    d.goldGlow.withValues(alpha: 0.16),
                    d.goldGlow.withValues(alpha: 0),
                  ],
                  stops: const [0, 0.55],
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SignerTile(keyHex: p.author, size: 28),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          asks,
                          style: DesktopType.body.copyWith(color: d.muted),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (amountZat != null)
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Zec(
                        amount: hide
                            ? fixedPrivacyMask()
                            : ZecAmount.fromZatoshi(
                                amountZat,
                              ).receipt.amountText,
                        style: DesktopType.reviewAmount,
                        tickerStyle: DesktopType.reviewTicker,
                      ),
                    )
                  else
                    Text(
                      '…',
                      style: DesktopType.reviewAmount.copyWith(color: d.muted),
                    ),
                  const SizedBox(height: 6),
                  Text(
                    r == null
                        ? 'Network fee …'
                        : 'Network fee ${_zec(r.feeZat, hide: hide)}',
                    style: DesktopType.body.copyWith(color: d.muted),
                  ),
                ],
              ),
            ),
            if (sweep)
              _Well(
                label: 'Move funds back to the vault',
                icon: DeskIcons.shield,
                child: Text(
                  'Moves a cancelled payment\'s funds back to this vault so it can '
                  'never be sent. Only the network fee leaves.',
                  style: DesktopType.body.copyWith(color: d.inkSecondary),
                ),
              ),
            for (var i = 0; i < p.payments.length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              _Well(
                label: p.payments.length > 1
                    ? 'Recipient ${i + 1} · ${_zec(p.payments[i].amountZat, hide: hide)}'
                    : 'To a shielded address',
                icon: DeskIcons.shield,
                copy: p.payments[i].address,
                footer: p.payments.length > 1 && p.payments[i].memo.isNotEmpty
                    ? '“${p.payments[i].memo}”'
                    : null,
                child: GroupedAddress(address: p.payments[i].address),
              ),
            ],
            if (p.payments.length == 1 && p.payments.first.memo.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(36, 18, 36, 0),
                child: Text(
                  '“${p.payments.first.memo}”',
                  style: DesktopType.quote.copyWith(color: d.ink),
                ),
              ),
            _Approvals(proposal: p, members: members, me: me, names: names),
            _Facts(
              proposal: p,
              review: review,
              height: height,
              onRetry: () => ref.invalidate(proposalReviewProvider(p.id)),
            ),
          ],
        ),
      ),
    );
  }
}

class _Well extends StatelessWidget {
  const _Well({
    required this.label,
    required this.icon,
    required this.child,
    this.copy,
    this.footer,
  });

  final String label;
  final String icon;
  final Widget child;
  final String? copy;
  final String? footer;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 36),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: d.window,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              DeskIcon(icon, size: 14, color: d.muted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: DesktopType.body.copyWith(color: d.muted),
                ),
              ),
              if (copy != null) CopyLink(text: copy!),
            ],
          ),
          const SizedBox(height: 8),
          child,
          if (footer != null) ...[
            const SizedBox(height: 8),
            Text(footer!, style: DesktopType.bodyMedium.copyWith(color: d.ink)),
          ],
        ],
      ),
    );
  }
}

class _Approvals extends StatelessWidget {
  const _Approvals({
    required this.proposal,
    required this.members,
    required this.me,
    required this.names,
  });

  final rust.ProposalInfo proposal;
  final List<String> members;
  final String? me;
  final SignerNames names;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final p = proposal;
    return Container(
      margin: const EdgeInsets.fromLTRB(36, 24, 36, 0),
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(
        border: Border.symmetric(horizontal: BorderSide(color: d.line)),
      ),
      child: Wrap(
        spacing: 16,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Wrap(
            spacing: 14,
            runSpacing: 10,
            children: [
              for (final m in members)
                _Approver(
                  keyHex: m,
                  label: memberLabel(m, me: me, names: names),
                  approved: p.approvals.contains(m),
                  rejected: p.rejections.contains(m),
                ),
            ],
          ),
          ProgressDots(done: p.approvals.length, of: p.threshold),
        ],
      ),
    );
  }
}

class _Approver extends StatelessWidget {
  const _Approver({
    required this.keyHex,
    required this.label,
    required this.approved,
    required this.rejected,
  });

  final String keyHex;
  final String label;
  final bool approved;
  final bool rejected;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final waiting = !approved && !rejected;
    return Semantics(
      label:
          '$label, ${approved
              ? 'approved'
              : rejected
              ? 'rejected'
              : 'waiting'}',
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 30,
              height: 30,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Opacity(
                    opacity: waiting ? 0.45 : 1,
                    child: SignerTile(keyHex: keyHex, size: 26),
                  ),
                  if (!waiting)
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          color: approved ? d.brandText : d.destructiveText,
                          shape: BoxShape.circle,
                          border: Border.all(color: d.surface, width: 2),
                        ),
                        alignment: Alignment.center,
                        child: DeskIcon(
                          approved ? DeskIcons.check : DeskIcons.cross,
                          size: 10,
                          stroke: 3,
                          color: d.primary.label,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: DesktopType.body.copyWith(color: d.inkSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

class _Facts extends ConsumerWidget {
  const _Facts({
    required this.proposal,
    required this.review,
    required this.height,
    required this.onRetry,
  });

  final rust.ProposalInfo proposal;
  final AsyncValue<rust.ReviewInfo>? review;
  final int? height;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final p = proposal;
    final hide = ref.watch(privacyModeProvider);
    final rows = <(String, Widget)>[];
    final checking =
        p.stage == rust.ProposalStage.open ||
        p.stage == rust.ProposalStage.approved;
    final review = this.review;
    if (checking && review != null) {
      final checked = 'Checked on $thisDevice';
      rows.add((
        checked,
        review.when(
          loading: () => Text(
            'Checking on $thisDevice...',
            style: DesktopType.body.copyWith(color: d.muted),
          ),
          error: (e, _) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  zafeErrorMessage(e, fallback: 'Couldn\'t check.'),
                  textAlign: TextAlign.end,
                  style: DesktopType.body.copyWith(color: d.destructiveText),
                ),
              ),
              const SizedBox(width: 10),
              DeskButton(
                label: 'Check again',
                kind: DeskButtonKind.secondary,
                height: 32,
                onPressed: onRetry,
              ),
            ],
          ),
          data: (r) => Text(
            r.verified ? 'Matches' : 'Does not match',
            textAlign: TextAlign.end,
            style: DesktopType.bodyMedium.copyWith(
              color: r.verified ? d.okText : d.destructiveText,
            ),
          ),
        ),
      ));
      if (review.value case final r? when r.verified && p.payments.isNotEmpty) {
        rows.add((
          'Change to vault',
          _value(context, _zec(r.changeZat, hide: hide)),
        ));
      }
    }
    if (checking && height != null && p.expiryHeight > 0) {
      final left = height! >= p.expiryHeight
          ? 'Expired'
          : 'In ${expiresIn(p, height!, nu7Height: nu7ActivationHeight())}';
      rows.add((
        'Expires',
        _value(context, '$left · block ${_thousands(p.expiryHeight)}'),
      ));
    }
    if (p.txid case final txid?) {
      rows.add(('Tx ID', _TxId(txid: txid)));
    }
    final problem = review?.value;
    return Padding(
      padding: const EdgeInsets.fromLTRB(36, 6, 36, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 200,
                    child: Text(
                      label,
                      style: DesktopType.body.copyWith(color: d.muted),
                    ),
                  ),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: value,
                    ),
                  ),
                ],
              ),
            ),
          if (checking && problem != null && !problem.verified)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'This transaction does not do what the request says. Don\'t '
                'approve it. (${problem.problem})',
                style: DesktopType.body.copyWith(color: d.destructiveText),
              ),
            ),
        ],
      ),
    );
  }

  Widget _value(BuildContext context, String text) => Text(
    text,
    textAlign: TextAlign.end,
    style: DesktopType.body.copyWith(color: context.desk.ink),
  );
}

String _thousands(int n) {
  final s = n.toString();
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write(',');
    out.write(s[i]);
  }
  return out.toString();
}

class _TxId extends StatelessWidget {
  const _TxId({required this.txid});

  final String txid;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            txid,
            textAlign: TextAlign.end,
            style: DesktopType.monoShort.copyWith(color: d.inkSecondary),
          ),
        ),
        const SizedBox(width: 10),
        DeskHover(
          semanticsLabel: 'Copy Tx ID',
          onTap: () => Clipboard.setData(ClipboardData(text: txid)),
          builder: (context, hover) => DeskIcon(
            DeskIcons.copy,
            size: 16,
            color: hover ? d.ink : d.muted,
          ),
        ),
      ],
    );
  }
}
