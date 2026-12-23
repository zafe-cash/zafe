import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/layout/detail_pane.dart';
import '../../core/feedback/payment_feedback.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/action_button.dart';
import '../../core/widgets/app_confirm.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_loading_icon.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/payment_sounds_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/tx_chain_facts_provider.dart';
import '../receipt/receipt.dart';
import '../../core/security/unlock_gate.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/vault_ops.dart' as rust;
import '../send/send_screen.dart' show SendPrefill;
import 'proposal_parts.dart';
import 'proposal_status.dart';
import '../../core/security/desktop_secrets.dart';
import '../../desktop/desk_home.dart' show linkedAside;
import '../../desktop/desk_review.dart';
import '../../desktop/desktop_frame.dart';
import '../../desktop/desktop_kit.dart';
import '../../desktop/desktop_page.dart';

class ProposalScreen extends ConsumerStatefulWidget {
  const ProposalScreen({super.key, required this.id});
  final String id;

  @override
  ConsumerState<ProposalScreen> createState() => _ProposalScreenState();
}

class _ProposalScreenState extends ConsumerState<ProposalScreen> {
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(proposalsProvider.notifier).refresh());
    _poll = Timer.periodic(const Duration(seconds: 5), (_) {
      final send = ref.read(proposalsProvider).sends[widget.id];
      if (!(send?.running ?? false)) {
        ref.read(proposalsProvider.notifier).refresh();
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  bool _holdRequest = false;
  rust.ApproveResult? _approved;

  Future<void> _approveRequest() async {
    setState(() => _holdRequest = true);
    try {
      if (!await confirmUnlock(
        context,
        ref,
        reason: 'Approve this payment. It can\'t be undone.',
        action: 'Approve',
      )) {
        throw const ActionCancelled();
      }
      final r = await ref.read(proposalsProvider.notifier).approve(widget.id);
      _approved = r;
      unawaited(
        PaymentFeedback.play(
          approvalMoment(completed: r.completed),
          sound: ref.read(paymentSoundsProvider),
        ),
      );
    } catch (_) {
      if (mounted) setState(() => _holdRequest = false);
      rethrow;
    }
  }

  void _afterApprove() {
    final r = _approved;
    if (!mounted || r == null) return;
    if (r.completed) {
      context.push('/proposal/${widget.id}/send');
    } else {
      _leave();
    }
  }

  Future<void> _declineRequest() async {
    setState(() => _holdRequest = true);
    try {
      await ref.read(proposalsProvider.notifier).reject(widget.id);
    } catch (_) {
      if (mounted) setState(() => _holdRequest = false);
      rethrow;
    }
  }

  void _leave() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/home');
    }
  }

  Future<void> _startSend() async {
    if (!await confirmUnlock(
      context,
      ref,
      reason: 'Unlock to send this payment',
      action: 'Unlock',
    )) {
      return;
    }
    if (mounted) context.push('/proposal/${widget.id}/send');
  }

  Future<void> _cancel(rust.ProposalInfo p) async {
    final cancel = await showAppConfirm(
      context,
      title: 'Cancel this payment?',
      body: p.oneMemberCancels
          ? 'It stops for everyone and the funds stay in the vault. This can\'t be undone.'
          : p.approvals.any((a) => a != p.author)
          ? 'Someone else already approved it, so cancelling needs ${p.threshold} approvals too. Until then it can still be sent.'
          : 'Signers stop working on it and its funds become available for new '
                'payments. This can\'t be undone.',
      confirmLabel: 'Cancel payment',
      cancelLabel: 'Keep it',
    );
    if (!cancel || !mounted) throw const ActionCancelled();
    if (!await confirmUnlock(
      context,
      ref,
      reason: 'Cancel this payment',
      action: 'Cancel payment',
    )) {
      throw const ActionCancelled();
    }
    final cancelId = await ref
        .read(proposalsProvider.notifier)
        .cancel(widget.id);
    if (!mounted) return;
    if (cancelId == null) {
      _leave();
    } else {
      openProposal(context, cancelId);
    }
  }

  void _proposeAgain(rust.ProposalInfo p) {
    context.push(
      '/send',
      extra: SendPrefill(
        payments: [
          for (final x in p.payments)
            rust.PaymentInput(
              address: x.address,
              amountZat: x.amountZat,
              memo: x.memo,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final vault = ref.watch(vaultProvider);
    final proposals = ref.watch(proposalsProvider);
    final p = proposals.byId(widget.id);
    final me = vault.myKeyHex;
    final height = vault.balance?.height;

    if (isDesktopPlatform) return _desk(p, proposals, vault, me, height);

    if (p == null) {
      return ZafeScreen(
        title: 'Payment',
        children: [
          const SizedBox(height: 120),
          Center(
            child: proposals.loaded
                ? Text(
                    'Proposal not found',
                    style: AppTypography.bodyMedium.copyWith(
                      color: colors.text.secondary,
                    ),
                  )
                : AppLoadingIcon(size: 24, color: colors.icon.muted),
          ),
        ],
      );
    }

    final closed = proposalClosed(p);
    final send = closed ? null : proposals.sends[p.id];
    final sending = send?.running ?? false;
    final sent = proposalSent(p) || send?.txid != null;

    final request =
        _holdRequest ||
        !sent &&
            send == null &&
            p.stage == rust.ProposalStage.open &&
            p.myVote == rust.MyVote.none &&
            !proposalExpired(p, height);
    if (request) {
      final review = ref.watch(proposalReviewProvider(p.id));
      final verified = review.value?.verified == true;
      return ZafeScreen(
        title: 'Payment request',
        bottom: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ActionButton(
              label: 'Approve',
              icon: AppIcons.check,
              doneLabel: 'Approved',
              enabled: verified || _holdRequest,
              onPressed: _approveRequest,
              onDone: _afterApprove,
            ),
            const SizedBox(height: AppSpacing.xs),
            ActionButton(
              label: 'Decline',
              variant: AppButtonVariant.ghost,
              doneLabel: 'Declined',
              onPressed: _declineRequest,
              onDone: () {
                if (mounted) _leave();
              },
            ),
          ],
        ),
        children: [
          PaymentRequestView(
            proposal: p,
            members: vault.summary!.members,
            me: me,
            names: ref.watch(signerNamesProvider),
            height: height,
          ),
        ],
      );
    }

    return PopScope(
      canPop: !sending,
      child: ZafeScreen(
        title: sending ? 'Sending...' : _screenTitle(p, height),
        showBack: !sending,
        children: [
          ProposalBody(
            proposal: p,
            members: vault.summary!.members,
            me: me,
            send: send,
            height: height,
            names: ref.watch(signerNamesProvider),
          ),
          const SizedBox(height: AppSpacing.lg),
          ..._actions(p, sent: sent, send: send, height: height),
        ],
      ),
    );
  }

  List<Widget> _actions(
    rust.ProposalInfo p, {
    required bool sent,
    required SendState? send,
    required int? height,
  }) {
    final colors = context.colors;
    if (sent) {
      final txid = p.txid ?? send?.txid;
      if (txid == null || p.payments.isEmpty) return const [];
      return [
        ShareReceiptButton(
          receipt: () {
            final facts = ref.read(txChainFactsProvider(txid)).value;
            final mined = facts != null && facts.minedHeight > 0;
            return Receipt(
              sent: true,
              amountZat: p.totalZat,
              txid: txid,
              to: p.payments.first.address,
              recipients: p.payments.length,
              at: mined && facts.blockTimeSecs > 0
                  ? DateTime.fromMillisecondsSinceEpoch(
                      facts.blockTimeSecs * 1000,
                    )
                  : null,
              block: mined ? facts.minedHeight : null,
            );
          },
        ),
      ];
    }
    final note = AppTypography.bodySmall.copyWith(color: colors.text.secondary);

    final sending = send?.running ?? false;
    if (send != null) {
      return [
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (sending)
                    AppLoadingIcon(size: 20, color: colors.icon.accent),
                  if (!sending)
                    AppIcon(
                      AppIcons.warning,
                      size: 20,
                      color: colors.icon.destructive,
                      patina: colors.icon.destructive,
                    ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      sending ? 'Sending...' : 'Not sent yet',
                      style: AppTypography.labelLarge.copyWith(
                        color: colors.text.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                sending
                    ? 'Every approval is in. Building the transaction; keep Zafe open.'
                    : send.error!,
                style: AppTypography.bodySmall.copyWith(
                  color: sending
                      ? colors.text.secondary
                      : colors.text.destructive,
                ),
              ),
            ],
          ),
        ),
        if (!sending) ...[
          const SizedBox(height: AppSpacing.sm),
          AppButton(
            expand: true,
            leading: const AppIcon(AppIcons.renew, size: 20),
            onPressed: _startSend,
            child: const Text('Try again'),
          ),
          if (p.isMine) ...[
            const SizedBox(height: AppSpacing.s),
            ActionButton(
              label: 'Cancel payment',
              variant: AppButtonVariant.ghost,
              onPressed: () => _cancel(p),
            ),
          ],
        ],
      ];
    }

    if (proposalExpired(p, height)) {
      return [
        Text(
          'This payment expired before it was sent. Nothing left the vault.',
          textAlign: TextAlign.center,
          style: note,
        ),
        const SizedBox(height: AppSpacing.sm),
        AppButton(
          expand: true,
          leading: const AppIcon(AppIcons.renew, size: 20),
          onPressed: () => _proposeAgain(p),
          child: const Text('Propose again'),
        ),
      ];
    }

    final footer = [
      if (height != null && p.expiryHeight > 0) ...[
        const SizedBox(height: AppSpacing.sm),
        Text(
          'Expires in ${expiresIn(p, height)} if it isn\'t sent.',
          textAlign: TextAlign.center,
          style: note,
        ),
      ],
      if (_cancellable(p)) ...[
        const SizedBox(height: AppSpacing.s),
        ActionButton(
          label: 'Cancel payment',
          variant: AppButtonVariant.ghost,
          onPressed: () => _cancel(p),
        ),
      ],
    ];

    if (_beingCancelled(p)) {
      return [
        Text(_cancelNote, textAlign: TextAlign.center, style: note),
        const SizedBox(height: AppSpacing.s),
        AppButton(
          expand: true,
          variant: AppButtonVariant.secondary,
          onPressed: () => openProposal(context, p.replacedBy!),
          child: const Text('Open the cancellation'),
        ),
      ];
    }

    switch (p.stage) {
      case rust.ProposalStage.open:
        if (p.myVote != rust.MyVote.none) {
          final missing = p.threshold - p.approvals.length;
          return [
            Text(
              'You ${p.myVote == rust.MyVote.approved ? 'approved' : 'rejected'} this payment. '
              'Waiting for $missing more approval${missing == 1 ? '' : 's'}.',
              textAlign: TextAlign.center,
              style: AppTypography.bodySmall.copyWith(
                color: colors.text.secondary,
              ),
            ),
            ...footer,
          ];
        }
        return footer;
      case rust.ProposalStage.approved:
        return [
          AppButton(
            expand: true,
            leading: const AppIcon(AppIcons.plane, size: 20),
            onPressed: _startSend,
            child: const Text('Send now'),
          ),
          ...footer,
        ];
      case rust.ProposalStage.waiting:
        return [
          Text(
            'Zafe sends it by itself.',
            textAlign: TextAlign.center,
            style: note,
          ),
          ...footer.skipWhile((w) => w is! ActionButton),
        ];
      case rust.ProposalStage.cancelling:
      case rust.ProposalStage.notApproved:
      case rust.ProposalStage.expired:
      case rust.ProposalStage.rejected:
      case rust.ProposalStage.stopped:
      case rust.ProposalStage.lost:
      case rust.ProposalStage.cancelled:
      case rust.ProposalStage.sending:
      case rust.ProposalStage.sent:
        return const [];
    }
  }
}

extension on _ProposalScreenState {
  Widget _desk(
    rust.ProposalInfo? p,
    ProposalsState proposals,
    VaultState vault,
    String? me,
    int? height,
  ) {
    final d = context.desk;
    final crumb = DeskLocation.of(context)?.place.label ?? 'Home';
    if (p == null) {
      return DeskPushedPage(
        title: crumb,
        child: Center(
          child: proposals.loaded
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Proposal not found',
                      style: DesktopType.section.copyWith(color: d.ink),
                    ),
                    const SizedBox(height: 14),
                    DeskButton(
                      label: 'All activity',
                      kind: DeskButtonKind.secondary,
                      onPressed: () => context.go('/activity'),
                    ),
                  ],
                )
              : const CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    final closed = proposalClosed(p);
    final send = closed ? null : proposals.sends[p.id];
    final sent = proposalSent(p) || send?.txid != null;
    final request =
        _holdRequest ||
        !sent &&
            send == null &&
            p.stage == rust.ProposalStage.open &&
            p.myVote == rust.MyVote.none &&
            !proposalExpired(p, height);
    final linked = !vault.canSign;
    final aside = linked ? linkedAside(p) : null;
    final (note, actions, warn) = linked
        ? (
            proposalExpired(p, height)
                ? 'This payment expired before it was sent. Nothing left the vault.'
                : sent
                ? (p.sentAnyway
                      ? 'Sent anyway'
                      : 'Sent. It confirms on-chain shortly.')
                : null,
            <Widget>[
              if (aside != null && !proposalExpired(p, height))
                Text(
                  aside,
                  style: DesktopType.bodyMedium.copyWith(color: d.muted),
                ),
            ],
            false,
          )
        : request
        ? _deskRequestBar(p)
        : _deskBar(p, sent: sent, send: send, height: height);
    return PopScope(
      canPop: !(send?.running ?? false),
      child: DeskPushedPage(
        title: crumb,
        bar: note == null && actions.isEmpty
            ? null
            : DeskBarRow(
                note: note,
                noteColor: warn ? d.destructiveText : null,
                actions: actions,
              ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(40, 66, 40, 40),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: DeskReviewDocument(
                proposal: p,
                members: vault.summary!.members,
                me: me,
                names: ref.watch(signerNamesProvider),
                height: height,
                checkLive: !linked,
              ),
            ),
          ),
        ),
      ),
    );
  }

  (String?, List<Widget>, bool) _deskRequestBar(rust.ProposalInfo p) {
    final review = ref.watch(proposalReviewProvider(p.id));
    final verified = review.value?.verified == true;
    final failed = review.hasValue && !verified;
    final note = review.isLoading
        ? 'Checking on $thisDevice...'
        : review.hasError
        ? 'Couldn\'t check. Check again before you approve.'
        : !verified
        ? 'This transaction does not do what the request says. Don\'t approve it.'
        : 'Approving signs this payment on $thisDevice. It can\'t be withdrawn.';
    return (
      note,
      [
        DeskActionButton(
          label: 'Decline',
          kind: DeskButtonKind.ghost,
          doneLabel: 'Declined',
          onPressed: _declineRequest,
          onDone: () {
            if (mounted) _leave();
          },
        ),
        DeskActionButton(
          label: 'Approve',
          large: true,
          doneLabel: 'Approved',
          enabled: verified || _holdRequest,
          onPressed: _approveRequest,
          onDone: _afterApprove,
        ),
      ],
      failed,
    );
  }

  (String?, List<Widget>, bool) _deskBar(
    rust.ProposalInfo p, {
    required bool sent,
    required SendState? send,
    required int? height,
  }) {
    if (sent) {
      return (
        p.sentAnyway ? 'Sent anyway' : 'Sent. It confirms on-chain shortly.',
        const [],
        false,
      );
    }
    final cancel = _cancellable(p)
        ? DeskActionButton(
            label: 'Cancel payment',
            kind: DeskButtonKind.ghost,
            onPressed: () => _cancel(p),
          )
        : null;
    final expires = height != null && p.expiryHeight > 0
        ? 'Expires in ${expiresIn(p, height)} if it isn\'t sent.'
        : null;
    if (send != null) {
      final sending = send.running;
      if (sending) {
        return (
          'Every approval is in. Building the transaction; keep Zafe open.',
          const [],
          false,
        );
      }
      final failed =
          '${send.error ?? 'Not sent yet'} Nothing was sent; the vault\'s funds haven\'t moved.';
      return (
        failed,
        [
          ?cancel,
          DeskButton(
            label: 'Try again',
            large: true,
            onPressed: () => unawaited(_startSend()),
          ),
        ],
        true,
      );
    }
    if (proposalExpired(p, height)) {
      return (
        'This payment expired before it was sent. Nothing left the vault.',
        [
          DeskButton(
            label: 'Propose again',
            large: true,
            onPressed: () => _proposeAgain(p),
          ),
        ],
        false,
      );
    }
    if (_beingCancelled(p)) {
      return (
        _cancelNote,
        [
          DeskButton(
            label: 'Open the cancellation',
            kind: DeskButtonKind.secondary,
            onPressed: () => openProposal(context, p.replacedBy!),
          ),
        ],
        false,
      );
    }
    switch (p.stage) {
      case rust.ProposalStage.open:
        final missing = p.threshold - p.approvals.length;
        final verb = p.myVote == rust.MyVote.approved ? 'approved' : 'rejected';
        return (
          'You $verb this payment. Waiting for $missing more approval${missing == 1 ? '' : 's'}.',
          [?cancel],
          false,
        );
      case rust.ProposalStage.approved:
        return (
          expires,
          [
            ?cancel,
            DeskButton(
              label: 'Send now',
              large: true,
              onPressed: () => unawaited(_startSend()),
            ),
          ],
          false,
        );
      case rust.ProposalStage.waiting:
        return (
          '${sendsIn(p, height)}. Zafe sends it by itself.',
          [?cancel],
          false,
        );
      case rust.ProposalStage.notApproved:
      case rust.ProposalStage.expired:
        return (null, const [], false);
      case rust.ProposalStage.rejected:
        return ('Rejected. It won\'t be sent.', const [], false);
      case rust.ProposalStage.cancelling:
        return ('The funds are going back to the vault.', const [], false);
      case rust.ProposalStage.stopped:
      case rust.ProposalStage.lost:
      case rust.ProposalStage.cancelled:
        return ('Cancelled. It won\'t be sent.', const [], false);
      case rust.ProposalStage.sending:
      case rust.ProposalStage.sent:
        return (null, const [], false);
    }
  }
}

const _cancelNote =
    'A cancellation is waiting for approvals. Until it goes through, this payment can still be sent.';

bool _beingCancelled(rust.ProposalInfo p) =>
    p.replacedBy != null && !proposalClosed(p);

bool _cancellable(rust.ProposalInfo p) =>
    p.payments.isNotEmpty &&
    (p.isMine ||
        p.stage == rust.ProposalStage.waiting ||
        p.oneMemberCancels && p.myVote == rust.MyVote.approved);

String _screenTitle(rust.ProposalInfo p, int? height) =>
    proposalExpired(p, height)
    ? 'Expired'
    : switch (p.stage) {
        rust.ProposalStage.open =>
          p.myVote == rust.MyVote.none ? 'Review payment' : 'Awaiting votes',
        _ => proposalTitle(p),
      };
