import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/errors/zafe_error_copy.dart';
import '../../core/feedback/payment_feedback.dart';
import '../../core/formatting/member_label.dart';
import '../../core/storage/member_names.dart';
import '../../core/widgets/app_confirm.dart';
import '../../providers/member_names_provider.dart';
import '../../core/security/unlock_gate.dart';
import '../../core/widgets/mobile/mobile_transaction_progress_screen.dart';
import '../../providers/payment_sounds_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../rust/api/proposals.dart' as rust;
import 'sent_art.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/privacy/privacy_mask.dart';
import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../desktop/desk_sent.dart';
import '../../desktop/desktop_kit.dart';
import '../../providers/privacy_mode_provider.dart';
import '../../providers/vault_provider.dart';

const kSentHoldTime = Duration(milliseconds: 1600);

String moneyUsedAdvice(
  rust.ProposalInfo p, {
  required String? me,
  required SignerNames names,
}) => p.isMine
    ? 'Cancel it, then propose it again in about 15 minutes.'
    : '${memberLabel(p.author, me: me, names: names)} has to cancel it, then propose it again in about 15 minutes.';

Future<bool> confirmCancelPayment(
  BuildContext context,
  rust.ProposalInfo p, {
  required bool moneyUsed,
}) => showAppConfirm(
  context,
  title: 'Cancel this payment?',
  body: moneyUsed
      ? 'Another payment already used its money. This can\'t be undone.'
      : p.maybeSigned
      ? 'It may already be signed, so it can still be sent until it expires. The next payment spends its funds, so only one of them can go out.'
      : 'Signers stop working on it and its funds become available for new '
            'payments. This can\'t be undone.',
  confirmLabel: 'Cancel payment',
  cancelLabel: 'Keep it',
);

class SendingScreen extends ConsumerStatefulWidget {
  const SendingScreen({super.key, required this.id});
  final String id;

  @override
  ConsumerState<SendingScreen> createState() => _SendingScreenState();
}

class _SendingScreenState extends ConsumerState<SendingScreen> {
  MobileTransactionProgressPhase? _announced;
  String? _cancelProblem;

  Future<void> _cancel(rust.ProposalInfo p) async {
    if (!await confirmCancelPayment(context, p, moneyUsed: true)) return;
    try {
      await ref.read(proposalsProvider.notifier).cancel(p.id);
      if (mounted) context.go('/home');
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _cancelProblem = zafeErrorMessage(
          e,
          fallback: 'Couldn\'t cancel it. Try again.',
        ),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      final state = ref.read(proposalsProvider);
      final send = state.sends[widget.id];
      final p = state.byId(widget.id);
      final alreadySent = p?.stage == rust.ProposalStage.sent;
      if (!alreadySent &&
          !(send?.running ?? false) &&
          send?.progress?.stage != rust.SendStage.sent) {
        unawaited(ref.read(proposalsProvider.notifier).startSend(widget.id));
      }
    });
  }

  void _announce(MobileTransactionProgressPhase phase) {
    if (_announced == phase) return;
    _announced = phase;
    final sound = ref.read(paymentSoundsProvider);
    if (phase == MobileTransactionProgressPhase.succeeded) {
      unawaited(PaymentFeedback.play(PaymentMoment.sent, sound: sound));
      Future<void>.delayed(kSentHoldTime, () {
        if (isDesktopPlatform) return;
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          context.go('/home');
        }
      });
    }
    if (phase == MobileTransactionProgressPhase.failed) {
      unawaited(PaymentFeedback.play(PaymentMoment.failed, sound: sound));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(proposalsProvider);
    final send = state.sends[widget.id];
    final p = state.byId(widget.id);
    final progress = send?.progress;
    final sent =
        p?.stage == rust.ProposalStage.sent ||
        progress?.stage == rust.SendStage.sent;
    final failed = !sent && send?.error != null;
    final moneyUsed = failed && p != null && send!.moneyUsed;
    final reapprove =
        failed &&
        !moneyUsed &&
        ((p?.needsReapproval ?? false) || (p?.canApproveAgain ?? false));
    final canStartOver =
        failed &&
        !reapprove &&
        (send?.timedOut ?? false) &&
        !(p?.ready ?? false);

    final phase = sent
        ? MobileTransactionProgressPhase.succeeded
        : failed
        ? MobileTransactionProgressPhase.failed
        : MobileTransactionProgressPhase.inProgress;
    if (phase != MobileTransactionProgressPhase.inProgress) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _announce(phase));
    }

    final (title, body) = switch (phase) {
      MobileTransactionProgressPhase.succeeded => (
        'Sent!',
        'It confirms on-chain shortly.',
      ),
      MobileTransactionProgressPhase.failed when moneyUsed => (
        'Send failed',
        _cancelProblem ??
            '${send.error!} ${moneyUsedAdvice(p, me: ref.watch(vaultProvider).myKeyHex, names: ref.watch(signerNamesProvider))}',
      ),
      MobileTransactionProgressPhase.failed => (
        'Send failed',
        '${send!.error!} Nothing was sent; the vault\'s funds haven\'t moved.',
      ),
      _ => (
        'Sending...',
        (p?.ready ?? false) || progress == null || progress.needed == 0
            ? 'Building the transaction and submitting it...'
            : 'Signatures ${progress.received} of ${progress.needed}.',
      ),
    };

    if (isDesktopPlatform) {
      return _desk(
        p,
        phase,
        title,
        body,
        reapprove: reapprove,
        canStartOver: canStartOver,
        moneyUsed: moneyUsed,
      );
    }
    return MobileTransactionProgressScreen(
      phase: phase,
      title: title,
      body: body,
      canPop: true,
      bodyMaxWidth: 260,
      background: SentArt(
        sent: phase == MobileTransactionProgressPhase.succeeded,
        sending: phase == MobileTransactionProgressPhase.inProgress,
      ),
      successEffect: const CoinFountain(),
      primaryActionLabel: switch (phase) {
        MobileTransactionProgressPhase.failed when moneyUsed =>
          p.isMine ? 'Cancel payment' : null,
        MobileTransactionProgressPhase.failed when reapprove => 'Approve again',
        MobileTransactionProgressPhase.failed => 'Try again',
        _ => null,
      },
      onPrimaryAction: switch (phase) {
        MobileTransactionProgressPhase.failed when moneyUsed =>
          p.isMine ? () => unawaited(_cancel(p)) : null,
        MobileTransactionProgressPhase.failed when reapprove => () {
          context.go('/home');
          context.push('/proposal/${widget.id}');
        },
        MobileTransactionProgressPhase.failed => () async {
          if (!await confirmUnlock(
            context,
            ref,
            reason: 'Unlock to send this payment',
            action: 'Unlock',
          )) {
            return;
          }
          _announced = null;
          unawaited(ref.read(proposalsProvider.notifier).startSend(widget.id));
        },
        _ => null,
      },
      secondaryActionLabel: switch (phase) {
        MobileTransactionProgressPhase.failed when canStartOver =>
          'Start over with other signers',
        MobileTransactionProgressPhase.failed => 'Return home',
        MobileTransactionProgressPhase.inProgress => 'Back to Home',
        _ => null,
      },
      onSecondaryAction: switch (phase) {
        MobileTransactionProgressPhase.failed when canStartOver => () async {
          if (!await confirmUnlock(
            context,
            ref,
            reason: 'Unlock to start a new signing round',
            action: 'Unlock',
          )) {
            return;
          }
          _announced = null;
          await ref.read(proposalsProvider.notifier).startOver(widget.id);
        },
        MobileTransactionProgressPhase.failed ||
        MobileTransactionProgressPhase.inProgress => () => context.go('/home'),
        _ => null,
      },
    );
  }
}

extension on _SendingScreenState {
  Widget _desk(
    rust.ProposalInfo? p,
    MobileTransactionProgressPhase phase,
    String title,
    String body, {
    required bool reapprove,
    required bool canStartOver,
    required bool moneyUsed,
  }) {
    final hide = ref.watch(privacyModeProvider);
    final payment = p == null || p.payments.isEmpty ? null : p.payments.first;
    final to = p == null
        ? ''
        : payment == null
        ? 'back to the vault'
        : p.payments.length > 1
        ? 'to ${p.payments.length} recipients'
        : 'to ${shortAddress(payment.address)}';
    final approved = p == null
        ? ''
        : ' · ${p.approvals.length} of ${ref.watch(vaultProvider).summary?.members.length ?? p.threshold} approved';
    final amount = p == null || payment == null
        ? null
        : hide
        ? fixedPrivacyMask()
        : ZecAmount.fromZatoshi(p.totalZat).receipt.amountText;
    Future<void> retry() async {
      if (!await confirmUnlock(
        context,
        ref,
        reason: 'Unlock to send this payment',
        action: 'Unlock',
      )) {
        return;
      }
      _announced = null;
      unawaited(ref.read(proposalsProvider.notifier).startSend(widget.id));
    }

    Future<void> startOver() async {
      if (!await confirmUnlock(
        context,
        ref,
        reason: 'Unlock to start a new signing round',
        action: 'Unlock',
      )) {
        return;
      }
      _announced = null;
      await ref.read(proposalsProvider.notifier).startOver(widget.id);
    }

    return switch (phase) {
      MobileTransactionProgressPhase.succeeded => DeskSendMoment(
        phase: DeskSendPhase.sent,
        title: 'Sent',
        amount: amount,
        body: '$to$approved'.trim(),
        actions: [
          DeskButton(
            label: 'Done',
            large: true,
            kind: DeskButtonKind.secondary,
            autofocus: true,
            onPressed: () => context.go('/home'),
          ),
        ],
      ),
      MobileTransactionProgressPhase.failed => DeskSendMoment(
        phase: DeskSendPhase.failed,
        title: title,
        amount: amount,
        body: body,
        actions: [
          DeskButton(
            label: 'Return home',
            kind: DeskButtonKind.ghost,
            onPressed: () => context.go('/home'),
          ),
          if (canStartOver)
            DeskButton(
              label: 'Start over with other signers',
              kind: DeskButtonKind.secondary,
              onPressed: () => unawaited(startOver()),
            ),
          if (moneyUsed) ...[
            if (p!.isMine)
              DeskButton(
                label: 'Cancel payment',
                large: true,
                onPressed: () => unawaited(_cancel(p)),
              ),
          ] else if (reapprove)
            DeskButton(
              label: 'Approve again',
              large: true,
              onPressed: () {
                context.go('/home');
                context.push('/proposal/${widget.id}');
              },
            )
          else
            DeskButton(
              label: 'Try again',
              large: true,
              onPressed: () => unawaited(retry()),
            ),
        ],
      ),
      _ => DeskSendMoment(
        phase: DeskSendPhase.sending,
        title: title,
        amount: amount,
        body: '$body Keep Zafe open.',
        actions: [
          DeskButton(
            label: 'Back to Home',
            kind: DeskButtonKind.ghost,
            onPressed: () => context.go('/home'),
          ),
        ],
      ),
    };
  }
}
