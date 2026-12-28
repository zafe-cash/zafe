import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'objection_words.dart' show kApproveAnyway;
import 'tell_sheet.dart';
import '../relay_move/relay_move_screen.dart' show ServerAwayCard;
import '../../providers/vault_names_provider.dart';
import '../../core/layout/detail_pane.dart';
import '../../core/feedback/payment_feedback.dart';
import '../../rust/api/error.dart';
import '../../core/formatting/chain_day.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/action_button.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_loading_icon.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../providers/member_changes_provider.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/payment_sounds_provider.dart';
import '../../providers/privacy_mode_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/sent_before_provider.dart';
import '../../providers/tx_chain_facts_provider.dart';
import '../receipt/receipt.dart';
import '../../core/security/unlock_gate.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/vault_ops.dart' as rust;
import '../send/send_screen.dart' show SendPrefill;
import '../../core/formatting/member_label.dart';
import '../../providers/chain_clock_provider.dart';
import '../../providers/policy_provider.dart';
import '../home/server_trust.dart' show hiddenActivityProvider;
import '../payments/payment_acts.dart';
import '../payments/payment_input.dart';
import '../payments/payment_page.dart';
import '../payments/cancel_words.dart';
import '../payments/payment_page_model.dart';
import '../payments/payment_widgets.dart';

import 'package:flutter/services.dart';

import '../signers/change_model.dart' show changeHoldsPayments;
import 'past_words.dart';
import 'proposal_status.dart';
import '../../core/security/desktop_secrets.dart';
import '../../desktop/desk_waiting.dart' show linkedAside;
import '../../core/security/unlock_act.dart';
import '../../desktop/desk_document.dart';
import '../../desktop/desk_payment.dart';
import '../../desktop/desktop_frame.dart';
import '../../desktop/desktop_kit.dart';
import '../../desktop/desktop_page.dart';

part '../../desktop/desk_proposal.dart';

const kAlreadyProposed = 'You had already proposed this payment';
const kNotProposedAgain = 'It wasn\'t proposed again.';

class ProposalScreen extends ConsumerStatefulWidget {
  const ProposalScreen({
    super.key,
    required this.id,
    this.asksCancel = false,
    this.reconsiders = false,
    this.wasProposedBefore = false,
  });
  final bool wasProposedBefore;
  final String id;
  final bool reconsiders;
  final bool asksCancel;

  @override
  ConsumerState<ProposalScreen> createState() => _ProposalScreenState();
}

class _ProposalScreenState extends ConsumerState<ProposalScreen> {
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    Future.microtask(_readFresh);
    _poll = Timer.periodic(const Duration(seconds: 5), (_) {
      final send = ref.read(proposalsProvider).sends[widget.id];
      if (!(send?.running ?? false)) {
        ref.read(proposalsProvider.notifier).refresh();
      }
    });
  }

  bool _hasRead = false;

  Future<void> _readFresh() async {
    await ref.read(proposalsProvider.notifier).refreshFresh();
    if (mounted) setState(() => _hasRead = true);
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  bool _holdRequest = false;

  UnlockAct? _actOf(
    UnlockAct Function(rust.ProposalInfo p, {required ChainClock? clock}) act,
  ) {
    final p = ref.read(proposalsProvider).byId(widget.id);
    return p == null ? null : act(p, clock: ref.read(chainClockProvider));
  }

  rust.ApproveResult? _approved;

  bool _isWarned = false;

  Future<void> _approveRequest({
    bool hold = true,
    bool payAnyway = false,
  }) async {
    if (_voting) throw const ActionCancelled();
    _voting = true;
    if (hold) setState(() => _holdRequest = true);
    try {
      if (!await confirmUnlock(
        context,
        ref,
        reason: _approveReason(),
        action: 'Approve',
        act: _actOf(approveAct),
      )) {
        throw const ActionCancelled();
      }
      final r = await ref
          .read(proposalsProvider.notifier)
          .approve(widget.id, payAnyway: payAnyway);
      _approved = r;
      unawaited(
        PaymentFeedback.play(
          approvalMoment(completed: r.completed),
          sound: ref.read(paymentSoundsProvider),
        ),
      );
    } catch (e) {
      final isWarning = e is ZafeError && e.blockingPayment != null;
      if (mounted) {
        setState(() {
          _holdRequest = false;
          _isWarned = _isWarned || isWarning;
        });
        if (isWarning) ref.invalidate(proposalReviewProvider(widget.id));
      }
      if (isWarning) throw const ActionCancelled();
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
    } else if (!isDesktopPlatform) {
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
        about: namedPayment(p),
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
      action: isDesktopPlatform ? 'Send now' : 'Unlock',
      act: _actOf(sendAct),
    )) {
      return;
    }
    if (mounted) context.push('/proposal/${widget.id}/send');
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
    if (isDesktopPlatform) {
      return _desk(
        p,
        past,
        proposals,
        vault,
        isLoaded: _hasRead && proposals.loaded && before.loaded,
      );
    }

    if (p == null) {
      if (_hasRead && proposals.loaded && before.loaded) {
        return const _NotHere();
      }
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
    if (_isRequest(p, send: send, clock: clock)) {
      final model = _requestModel(p);
      _soundWarning(model);
      final input = _input(p);
      final large = ZafeScreen.largeText(context);
      final asks = model.asksToApprove || _holdRequest;
      final isHiding = ref.watch(hiddenActivityProvider) != null;
      final isCareful = isHiding || model.isCareful;
      final decline = _reconsiders(p) || !_canDecline(model)
          ? null
          : ActionButton(
              label: 'Decline',
              variant: asks
                  ? AppButtonVariant.secondary
                  : AppButtonVariant.ghost,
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
      final note = model.note == null || decline == null
          ? null
          : PageNote(model.note!);
      final isBeside = !large && asks && cancel != null && decline != null;
      final below = [
        if (decline != null && !isBeside) decline,
        if (note != null) ...[const SizedBox(height: AppSpacing.xs), note],
      ];
      final pinned = [
        if (model.mayPayTwice != null)
          AppButton(expand: true, onPressed: _leave, child: const Text(kWait)),
        if (asks)
          ActionButton(
            label: isHiding && model.mayPayTwice == null
                ? kApproveAnyway
                : model.approveLabel,
            variant: isCareful
                ? AppButtonVariant.secondary
                : AppButtonVariant.primary,
            icon: AppIcons.check,
            doneLabel: 'Approved',
            enabled: model.canApprove || _holdRequest,
            afterSeen: true,
            onPressed: () =>
                _approveRequest(payAnyway: model.mayPayTwice != null),
            onDone: _afterApprove,
          ),
        if (isBeside)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 2, child: decline),
              const SizedBox(width: AppSpacing.xs),
              Expanded(flex: 3, child: cancel),
            ],
          )
        else
          ?cancel,
      ];
      final scrolls = large && pinned.isNotEmpty;
      final bottom = [
        for (final (i, button) in pinned.indexed) ...[
          if (i > 0) const SizedBox(height: AppSpacing.xs),
          button,
        ],
        if (!scrolls && below.isNotEmpty) ...[
          if (pinned.isNotEmpty) const SizedBox(height: AppSpacing.xs),
          ...below,
        ],
      ];
      return ZafeScreen(
        title: large ? '' : 'Payment request',
        pinAtLargeText: true,
        commits: true,
        tail: [
          if (scrolls && below.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            ...below,
          ],
        ],
        bottom: bottom.isEmpty
            ? null
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: bottom,
              ),
        children: [
          if (_cancelFailed case final failed?) ...[
            _failedCard(input, failed),
            const SizedBox(height: AppSpacing.s),
          ],
          ..._proposedBefore(),
          const ServerAwayCard(),
          PaymentRequestBody(input: input, model: model),
        ],
      );
    }

    final model = _pageModel(p, past);
    final actions = _actions(p, model, send: send);
    final asks = model.buttons.any((b) => _commits.contains(b.act));
    return PopScope(
      canPop: !sending,
      child: ZafeScreen(
        title: sending ? kSendingNow : model.title,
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
          ..._proposedBefore(),
          PaymentPageBody(
            input: _input(p),
            model: model,
            past: past,
            send: send,
            asks: asks,
            onAlert: _alertOpens(model),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
      ),
    );
  }

  PaymentPageInput _input(rust.ProposalInfo p, {rust.PaymentQuote? quote}) =>
      paymentInputOf(
        ref,
        p,
        quote: quote,
        cancelFailed: _cancelFailed,
        checksPayees: true,
      );

  List<Widget> _proposedBefore() => [
    if (widget.wasProposedBefore) ...[
      const InfoStrip(kAlreadyProposed, body: kNotProposedAgain),
      const SizedBox(height: AppSpacing.s),
    ],
  ];

  bool _reconsiders(rust.ProposalInfo p) =>
      widget.reconsiders && p.myVote == rust.MyVote.rejected;

  void _reconsider() =>
      unawaited(context.push<void>('/proposal/${widget.id}?approve=1'));

  bool _isRequest(
    rust.ProposalInfo p, {
    required SendState? send,
    required ChainClock? clock,
  }) =>
      _holdRequest ||
      send == null &&
          p.stage == rust.ProposalStage.open &&
          (p.myVote == rust.MyVote.none || _reconsiders(p)) &&
          (!p.isMine || _isWarned || _reconsiders(p)) &&
          !p.isAtTheOldAddress &&
          !pastExpiry(p, clock);

  bool _canDecline(RequestModel model) =>
      model.asksToApprove || _holdRequest || model.kind != RequestKind.over;

  RequestModel _requestModel(rust.ProposalInfo p) =>
      _requestModelOf(p, ref.watch(proposalReviewProvider(p.id)).value);

  RequestModel _requestModelOf(rust.ProposalInfo p, rust.ReviewInfo? review) =>
      requestModel(
        _input(p),
        review: review,
        policy: ref.watch(policyProvider).value?.now,
        counted: ref.watch(policyProvider).value?.countedZat,
        isMoving:
            !_holdRequest &&
            ref.watch(
              memberChangesProvider.select(
                (c) => c.changes.any(changeHoldsPayments),
              ),
            ),
        isAuthorLeaving: ref.watch(
          memberChangesProvider.select(
            (c) => c.changes.any(
              (x) => changeHoldsPayments(x) && x.leaving.contains(p.author),
            ),
          ),
        ),
      );

  PaymentPageModel _pageModel(rust.ProposalInfo p, rust.PastPayment? past) {
    final first = pastPage(paymentPage(_input(p)), past?.kind);
    final again = first.buttons.any((b) => b.act == PageAct.proposeAgain);
    return again && past == null && p.stage != rust.ProposalStage.cancelling
        ? paymentPage(
            _input(p, quote: ref.watch(proposeAgainProvider(p.id)).value),
          )
        : first;
  }

  VoidCallback? _alertOpens(PaymentPageModel model) {
    final alert = model.alert;
    final opens = alert?.opens;
    if (opens == null) return null;
    return alert!.isUrgent
        ? () => context.push('/unapproved')
        : () => openProposal(context, opens);
  }

  void _endHold() {
    if (mounted) setState(() => _holdRequest = false);
  }

  bool _askedCancel = false;
  CancelFailure? _cancelFailed;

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
      about: p == null ? null : namedPayment(p, hide: _hidesAmount(p)),
      body: [
        if (rest.isNotEmpty)
          '${joinAnd(rest)} ${rest.length == 1 ? 'sees' : 'see'} that you asked.',
        if (p != null) cancelWarning(p, vault.myKeyHex),
      ].join(' '),
    );
  }

  bool _hidesAmount(rust.ProposalInfo p) =>
      ref.read(privacyModeProvider) && paymentReviewed(p);

  UnlockAct? get _named {
    final p = ref.read(proposalsProvider).byId(widget.id);
    return p == null ? null : namedPayment(p, hide: _hidesAmount(p));
  }

  Future<bool> _askTakeBack() => showCancelConfirm(
    context,
    about: _named,
    title: 'Take back this payment?',
    body: 'Other software could still send it until it expires.',
    confirmLabel: 'Take back',
  );

  static const _commits = {PageAct.approve, PageAct.sendNow};

  bool _cancelling = false;

  bool _warned = false;

  void _soundWarning(RequestModel model) {
    if (_warned ||
        (model.kind != RequestKind.dontApprove && model.lookalikes.isEmpty)) {
      return;
    }
    _warned = true;
    unawaited(
      PaymentFeedback.play(
        PaymentMoment.warning,
        sound: ref.read(paymentSoundsProvider),
      ),
    );
  }

  void _showCancelFailed(CancelFailure? why) {
    setState(() => _cancelFailed = why);
    if (why == null) return;
    unawaited(
      PaymentFeedback.play(
        PaymentMoment.failed,
        sound: ref.read(paymentSoundsProvider),
      ),
    );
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
            act: _actOf(
              (p, {required clock}) =>
                  cancelAct(p, action: action, hide: _hidesAmount(p)),
            ),
          )) {
        return false;
      }
      final result = await ref
          .read(proposalsProvider.notifier)
          .cancelPayment(widget.id);
      if (!mounted) return false;
      final problem = CancelFailure.of(result);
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
        _showCancelFailed(CancelFailure.from(e));
      }
      return false;
    } finally {
      _cancelling = false;
    }
  }

  Widget _failedCard(PaymentPageInput input, CancelFailure failed) {
    final alert = cancelAlert(input, failed);
    return AlertCard(alert.title, body: alert.body);
  }

  Future<void> _checkNow() =>
      ref.read(proposalsProvider.notifier).refreshFresh();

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

  bool _isDoubted(PageButton b) =>
      b.approves && ref.watch(hiddenActivityProvider) != null;

  String _labelOf(PageButton b) => _isDoubted(b) ? kApproveAnyway : b.label;

  Widget _button(rust.ProposalInfo p, PageButton b) {
    final variant = switch (b.style) {
      _ when _isDoubted(b) => AppButtonVariant.secondary,
      PageButtonStyle.filled => AppButtonVariant.primary,
      PageButtonStyle.quiet => AppButtonVariant.secondary,
      PageButtonStyle.ghost => AppButtonVariant.ghost,
    };
    switch (b.act) {
      case PageAct.approve:
        return ActionButton(
          label: _labelOf(b),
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
      case PageAct.approveInstead:
        return AppButton(
          expand: true,
          variant: variant,
          onPressed: _reconsider,
          child: Text(b.label),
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
      case PageAct.checkNow:
        return ActionButton(
          label: b.label,
          busyLabel: 'Checking...',
          variant: variant,
          resetAfterDone: true,
          onPressed: _checkNow,
        );
      case PageAct.pickServer:
        return AppButton(
          expand: true,
          variant: variant,
          onPressed: () => context.push('/zcash-server'),
          child: Text(b.label),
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

  Receipt _receipt(rust.ProposalInfo p, String txid) {
    final facts = ref.read(txChainFactsProvider(txid)).value;
    final mined = facts != null && facts.minedHeight > 0;
    return Receipt(
      sent: true,
      amountZat: p.totalZat,
      txid: txid,
      to: p.payments.first.address,
      recipients: p.payments.length,
      at: mined && facts.blockTimeSecs > 0
          ? DateTime.fromMillisecondsSinceEpoch(facts.blockTimeSecs * 1000)
          : null,
      block: mined ? facts.minedHeight : null,
    );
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
      return [ShareReceiptButton(receipt: () => _receipt(p, txid))];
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
                      sending ? kSendingNow : send.problem,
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
                sending ? kKeepOpen : send.error!,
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

const kNotHereTitle = 'This payment isn\'t here any more';
String get notHereBody =>
    'It may belong to another vault, or $thisDevice is still catching up.';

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
    children: [
      InfoStrip(kNotHereTitle, body: notHereBody),
      const SizedBox(height: AppSpacing.md),
    ],
  );
}
