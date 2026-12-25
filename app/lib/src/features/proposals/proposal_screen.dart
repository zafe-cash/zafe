import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'tell_sheet.dart';
import '../../providers/vault_names_provider.dart';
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
import '../../providers/member_changes_provider.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/payment_sounds_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/sent_before_provider.dart';
import '../../providers/tx_chain_facts_provider.dart';
import '../receipt/receipt.dart';
import '../../core/security/unlock_gate.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/vault_ops.dart' as rust;
import '../send/send_screen.dart' show SendPrefill;
import '../../core/errors/sync_failure.dart';
import '../../core/errors/zafe_error_copy.dart';
import '../../core/formatting/member_label.dart';
import '../../providers/chain_clock_provider.dart';
import '../../providers/policy_provider.dart';
import '../../providers/privacy_mode_provider.dart';
import '../../providers/unapproved_spends_provider.dart';
import '../home/server_trust.dart' show hiddenActivityProvider;
import '../payments/payment_acts.dart';
import '../payments/payment_page.dart';
import '../payments/payment_page_model.dart';
import '../payments/payment_widgets.dart';
import 'package:flutter/services.dart';
import '../signers/change_model.dart' show changeHoldsPayments;
import 'past_words.dart';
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

  Future<void> _approveRequest({bool hold = true}) async {
    if (_voting) throw const ActionCancelled();
    _voting = true;
    if (hold) setState(() => _holdRequest = true);
    try {
      if (!await confirmUnlock(
        context,
        ref,
        reason: _approveReason(),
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
    } finally {
      _voting = false;
    }
  }

  String _approveReason() {
    final p = ref.read(proposalsProvider).byId(widget.id);
    return p == null
        ? 'Approve this payment'
        : [
            'Approve this payment.',
            ?approveAct(p, clock: ref.read(chainClockProvider)).line,
          ].join(' ');
  }

  void _afterApprove() {
    final r = _approved;
    if (!mounted || r == null) return;
    setState(() => _holdRequest = false);
    if (r.completed) {
      context.push('/proposal/${widget.id}/send');
    } else {
      _leave();
    }
  }

  bool _voting = false;

  Future<void> _declineRequest() async {
    if (_voting) throw const ActionCancelled();
    final p = ref.read(proposalsProvider).byId(widget.id);
    if (p != null && p.rejections.length + 1 >= p.rejectionThreshold) {
      final yes = await showCancelConfirm(
        context,
        title: 'Decline this payment?',
        body:
            'Yours is the last decline needed. It closes the payment in Zafe for every signer.',
        confirmLabel: 'Decline',
      );
      if (!yes || !mounted) throw const ActionCancelled();
    }
    _voting = true;
    setState(() => _holdRequest = true);
    try {
      await ref.read(proposalsProvider.notifier).reject(widget.id);
    } catch (_) {
      if (mounted) setState(() => _holdRequest = false);
      rethrow;
    } finally {
      _voting = false;
    }
  }

  void _leave() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/home');
    }
  }

  bool _starting = false;

  Future<void> _startSend() async {
    if (_starting) return;
    _starting = true;
    try {
      await _unlockAndSend();
    } finally {
      _starting = false;
    }
  }

  Future<void> _unlockAndSend() async {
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
    final now = proposals.byId(widget.id);
    final before = ref.watch(sentBeforeProvider);
    final past = now == null ? before.byId(widget.id) : null;
    final p = now ?? past?.proposal;
    final me = vault.myKeyHex;
    final height = vault.balance?.height;

    if (isDesktopPlatform) return _desk(p, past, proposals, vault, me, height);

    if (p == null) {
      if (proposals.loaded && before.loaded) return const _NotHere();
      return ZafeScreen(
        title: 'Payment',
        children: [
          const SizedBox(height: 120),
          Center(child: AppLoadingIcon(size: 24, color: colors.icon.muted)),
        ],
      );
    }

    final closed = proposalClosed(p);
    final send = closed ? null : proposals.sends[p.id];
    final sending = send?.running ?? false;
    final clock = ref.watch(chainClockProvider);
    final names = ref.watch(signerNamesProvider);
    PaymentPageInput input({rust.PaymentQuote? quote}) => PaymentPageInput(
      proposal: p,
      me: me,
      members: vault.summary!.members,
      names: names,
      clock: clock,
      all: proposals.items,
      hideAmounts: ref.watch(privacyModeProvider),
      cancelFailed: _cancelFailed,
      replacesOld: quote?.replaces.contains(p.id),
      cancelFirst: quote?.cancelFirst,
      earlier: proposals.earlierPayments,
      hasLimit:
          p.mayGoOutUntilHeight != null && ref.watch(policyNowProvider) != null,
      unapproved: isDesktopPlatform
          ? null
          : ref
                .watch(unapprovedSpendsProvider)
                .where((s) => s.txid == p.spender?.id)
                .firstOrNull,
      isServerDown:
          !isDesktopPlatform &&
          proposals.error != null &&
          classifySyncFailure(
                proposals.error!,
                fallback: SyncEndpoint.relay,
              ).kind ==
              SyncFailureKind.relayUnreachable,
    );

    final request =
        _holdRequest ||
        send == null &&
            p.stage == rust.ProposalStage.open &&
            p.myVote == rust.MyVote.none &&
            !p.isMine &&
            !p.isAtTheOldAddress &&
            !pastExpiry(p, clock);
    if (request) {
      final review = ref.watch(proposalReviewProvider(p.id));
      final model = requestModel(
        input(),
        review: review.value,
        policy: ref.watch(policyProvider).value?.now,
        counted: ref.watch(policyProvider).value?.countedZat,
        isMoving:
            !_holdRequest &&
            ref.watch(
              memberChangesProvider.select(
                (c) => c.changes.any(changeHoldsPayments),
              ),
            ),
      );
      final large = ZafeScreen.largeText(context);
      final asks = model.asksToApprove || _holdRequest;
      final decline = ActionButton(
        label: 'Decline',
        variant: asks ? AppButtonVariant.secondary : AppButtonVariant.ghost,
        doneLabel: 'Declined',
        onPressed: _declineRequest,
        onDone: () {
          if (mounted) setState(() => _holdRequest = false);
        },
      );
      final cancel = model.canCancel
          ? AskThenActButton(
              label: cancelLabel(p),
              doneLabel: 'Cancel asked',
              ask: _askCancel,
              act: () => _cancelPayment('Cancel'),
            )
          : null;
      final noteText = large ? model.shortNote : model.note;
      final note = noteText == null ? null : PageNote(noteText);
      return ZafeScreen(
        title: 'Payment request',
        pinAtLargeText: true,
        commits: true,
        bottom: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (asks) ...[
              ActionButton(
                label: model.approveLabel,
                variant: ref.watch(hiddenActivityProvider) == null
                    ? AppButtonVariant.primary
                    : AppButtonVariant.secondary,
                icon: AppIcons.check,
                doneLabel: 'Approved',
                enabled: model.canApprove || _holdRequest,
                afterSeen: true,
                onPressed: _approveRequest,
                onDone: _afterApprove,
              ),
              const SizedBox(height: AppSpacing.xs),
            ] else if (cancel != null) ...[
              cancel,
              const SizedBox(height: AppSpacing.xs),
            ],
            if (large || cancel == null || !asks)
              decline
            else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 2, child: decline),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(flex: 3, child: cancel),
                ],
              ),
            if (note != null) ...[const SizedBox(height: AppSpacing.xs), note],
            if (large && cancel != null && asks) ...[
              const SizedBox(height: AppSpacing.xs),
              cancel,
            ],
          ],
        ),
        children: [
          if (_cancelFailed case final failed?) ...[
            AlertCard(kCancelNotSent, body: failed),
            const SizedBox(height: AppSpacing.s),
          ],
          PaymentRequestBody(input: input(), model: model),
        ],
      );
    }

    final first = pastPage(paymentPage(input()), past?.kind);
    final again = first.buttons.any((b) => b.act == PageAct.proposeAgain);
    final model =
        again && past == null && p.stage != rust.ProposalStage.cancelling
        ? paymentPage(input(quote: ref.watch(proposeAgainProvider(p.id)).value))
        : first;
    final actions = _actions(p, model, send: send);
    final asks =
        !isDesktopPlatform &&
        model.buttons.any((b) => _commits.contains(b.act));
    return PopScope(
      canPop: !sending,
      child: ZafeScreen(
        title: sending ? 'Sending...' : model.title,
        showBack: !sending,
        commits: asks,
        pinAtLargeText: _cancelFailed != null,
        bottom: actions.isEmpty
            ? null
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: actions,
              ),
        children: [
          PaymentPageBody(
            input: input(),
            model: model,
            past: past,
            send: send,
            asks: asks,
            onAlert: model.alert?.opens == null
                ? null
                : model.alert!.isUrgent
                ? () => context.push('/unapproved')
                : () => openProposal(context, model.alert!.opens!),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
      ),
    );
  }

  String? _cancelFailed;

  Future<bool> _askCancel() {
    final vault = ref.read(vaultProvider);
    final p = ref.read(proposalsProvider).byId(widget.id);
    final isOld = p?.isAtTheOldAddress ?? false;
    final rest = [
      for (final m in vault.summary!.members)
        if (m != vault.myKeyHex && !isOld)
          memberLabel(
            m,
            me: vault.myKeyHex,
            names: ref.read(signerNamesProvider),
          ),
    ];
    return showCancelConfirm(
      context,
      confirmLabel: p == null ? 'Cancel payment' : cancelLabel(p),
      body: [
        if (rest.isNotEmpty)
          '${joinAnd(rest)} ${rest.length == 1 ? 'sees' : 'see'} that you asked.',
        if (p != null) cancelWarning(p, vault.myKeyHex),
      ].join(' '),
    );
  }

  Future<bool> _askTakeBack() => showCancelConfirm(
    context,
    title: 'Take back this payment?',
    body: 'Other software could still send it until it expires.',
    confirmLabel: 'Take back',
  );

  static const _commits = {
    PageAct.approve,
    PageAct.approveInstead,
    PageAct.sendNow,
  };

  bool _cancelling = false;

  void _showCancelFailed(String? why) {
    setState(() => _cancelFailed = why);
    if (why == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final scroll = PrimaryScrollController.maybeOf(context);
      if (scroll == null || !scroll.hasClients) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        scroll.jumpTo(0);
      } else {
        unawaited(
          scroll.animateTo(
            0,
            duration: const Duration(milliseconds: 320),
            curve: Curves.easeInOutCubic,
          ),
        );
      }
    });
  }

  Future<bool> _cancelPayment(String action) async {
    if (_cancelling) return false;
    _cancelling = true;
    try {
      if (!mounted ||
          !await confirmUnlock(
            context,
            ref,
            reason: '$action this payment',
            action: action,
          )) {
        return false;
      }
      final result = await ref
          .read(proposalsProvider.notifier)
          .cancelPayment(widget.id);
      if (!mounted) return false;
      final problem = cancelProblem(result);
      _showCancelFailed(problem);
      if (problem == null) {
        unawaited(HapticFeedback.lightImpact());
      }
      if (result.replacedBy case final cancelId?) {
        openProposal(context, cancelId);
        return false;
      }
      return problem == null;
    } catch (e) {
      if (mounted) {
        _showCancelFailed(
          zafeErrorMessage(e, fallback: 'Couldn\'t reach the server.'),
        );
      }
      return false;
    } finally {
      _cancelling = false;
    }
  }

  Future<void> _tellThem(rust.ProposalInfo p) => showTellSheet(
    context,
    tellText(
      p,
      vaultName:
          ref.read(activeVaultNameProvider) ??
          ref.read(vaultProvider).summary?.name ??
          'Zafe',
    ),
  );

  Widget _button(rust.ProposalInfo p, PageButton b) {
    final variant = switch (b.style) {
      PageButtonStyle.filled => AppButtonVariant.primary,
      PageButtonStyle.quiet => AppButtonVariant.secondary,
      PageButtonStyle.ghost => AppButtonVariant.ghost,
    };
    switch (b.act) {
      case PageAct.approve || PageAct.approveInstead:
        return ActionButton(
          label: b.label,
          icon: b.style == PageButtonStyle.filled ? AppIcons.check : null,
          variant: variant,
          doneLabel: 'Approved',
          afterSeen: true,
          onPressed: () => _approveRequest(hold: false),
          onDone: () {
            if (!mounted) return;
            if (_approved?.completed ?? false) {
              context.push('/proposal/${widget.id}/send');
            }
          },
        );
      case PageAct.cancel:
        return AskThenActButton(
          label: cancelLabel(p),
          variant: variant,
          doneLabel: 'Cancel asked',
          ask: _askCancel,
          act: () => _cancelPayment('Cancel'),
        );
      case PageAct.retryCancel:
        return AskThenActButton(
          label: b.label,
          variant: variant,
          doneLabel: 'Cancel asked',
          ask: () async => true,
          act: () => _cancelPayment('Cancel'),
        );
      case PageAct.takeBack:
        return AskThenActButton(
          label: b.label,
          variant: variant,
          doneLabel: 'Taken back',
          ask: _askTakeBack,
          act: () => _cancelPayment('Take back'),
        );
      case PageAct.proposeAgain:
        return AppButton(
          expand: true,
          variant: variant,
          onPressed: b.enabled ? () => _proposeAgain(p) : null,
          child: Text(b.label),
        );
      case PageAct.tellThem:
        return AppButton(
          expand: true,
          variant: variant,
          leading: const AppIcon(AppIcons.share, size: 20),
          onPressed: () => unawaited(_tellThem(p)),
          child: Text(b.label),
        );
      case PageAct.sendNow:
        return ActionButton(
          label: b.label,
          icon: AppIcons.plane,
          variant: variant,
          resetAfterDone: true,
          afterSeen: true,
          onPressed: _startSend,
        );
    }
  }

  List<Widget> _actions(
    rust.ProposalInfo p,
    PaymentPageModel model, {
    required SendState? send,
  }) {
    final colors = context.colors;
    if (proposalSent(p) || send?.txid != null) {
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
                sending ? 'Keep Zafe open.' : send.error!,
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
          ActionButton(
            label: 'Try again',
            icon: AppIcons.renew,
            resetAfterDone: true,
            onPressed: _startSend,
          ),
          const SizedBox(height: AppSpacing.s),
          _button(p, const PageButton(PageAct.cancel, PageButtonStyle.ghost)),
        ],
      ];
    }
    return [
      if (model.approvalsWorkUntil case final day?) ...[
        PageNote(stillSendsLine(p, day)),
        const SizedBox(height: AppSpacing.xs),
      ],
      if (model.note case final note?) ...[
        PageNote(note),
        const SizedBox(height: AppSpacing.s),
      ],
      for (final (i, b) in model.buttons.indexed) ...[
        if (i > 0) const SizedBox(height: AppSpacing.xs),
        _button(p, b),
      ],
    ];
  }
}

extension on _ProposalScreenState {
  Widget _desk(
    rust.ProposalInfo? p,
    rust.PastPayment? past,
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
    final (note, actions, warn) = past != null
        ? (pastNote(past), const <Widget>[], false)
        : linked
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
                checkLive: !linked && past == null,
                past: past,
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

class _NotHere extends ConsumerWidget {
  const _NotHere();

  @override
  Widget build(BuildContext context, WidgetRef ref) => ZafeScreen(
    title: 'Payment',
    bottom: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppButton(
          expand: true,
          variant: AppButtonVariant.secondary,
          onPressed: () => context.go('/activity'),
          child: const Text('See activity'),
        ),
        const SizedBox(height: AppSpacing.xs),
        ActionButton(
          label: 'Check again',
          busyLabel: 'Checking...',
          variant: AppButtonVariant.ghost,
          resetAfterDone: true,
          onPressed: () => ref.read(proposalsProvider.notifier).refreshFresh(),
        ),
      ],
    ),
    children: const [
      InfoStrip(
        'This payment isn\'t here any more',
        body:
            'It may belong to another vault, or this phone is still catching up.',
      ),
      SizedBox(height: AppSpacing.md),
    ],
  );
}
