import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/formatting/member_label.dart';
import '../../providers/member_names_provider.dart';
import '../payments/payment_page_model.dart' show joinAnd, zecText;
import 'proposal_status.dart';
import '../../core/feedback/payment_feedback.dart';
import '../../core/security/unlock_gate.dart';
import '../../core/widgets/mobile/mobile_transaction_progress_screen.dart';
import '../../providers/payment_sounds_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../rust/api/vault_ops.dart' as rust;
import 'sent_art.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/privacy/privacy_mask.dart';
import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../desktop/desk_sent.dart';
import '../../desktop/desktop_kit.dart';
import '../../providers/privacy_mode_provider.dart';
import '../../providers/vault_provider.dart';

const kSentHoldTime = Duration(milliseconds: 1600);

class SendingScreen extends ConsumerStatefulWidget {
  const SendingScreen({super.key, required this.id});
  final String id;

  @override
  ConsumerState<SendingScreen> createState() => _SendingScreenState();
}

class _SendingScreenState extends ConsumerState<SendingScreen> {
  MobileTransactionProgressPhase? _announced;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      final state = ref.read(proposalsProvider);
      final send = state.sends[widget.id];
      final p = state.byId(widget.id);
      final alreadySent = proposalSent(p);
      if (!alreadySent && !(send?.running ?? false) && send?.txid == null) {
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
    final sent = proposalSent(p) || send?.txid != null;
    final failed = !sent && send?.error != null;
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
      MobileTransactionProgressPhase.failed => (
        'Send failed',
        '${send!.error!} Nothing was sent; the vault\'s funds haven\'t moved.',
      ),
      _ => ('Sending...', 'Building the transaction and submitting it...'),
    };

    if (isDesktopPlatform) {
      return _desk(p, phase, title, body);
    }
    final amount =
        p == null || p.payments.isEmpty || ref.watch(privacyModeProvider)
        ? null
        : zecText(p.totalZat).replaceAll(' ', '\u00a0');
    final me = ref.watch(vaultProvider).myKeyHex;
    final names = ref.watch(signerNamesProvider);
    final approvers = [
      for (final a in p?.approvals ?? const <String>[])
        if (a != me) memberLabel(a, me: me, names: names),
      if (p?.approvals.contains(me) ?? false) 'you',
    ];
    final (phoneTitle, phoneBody) = switch (phase) {
      MobileTransactionProgressPhase.succeeded => (
        amount == null ? 'On its way' : '$amount is on its way',
        approvers.isEmpty ? '' : 'Approved by ${joinAnd(approvers)}.',
      ),
      MobileTransactionProgressPhase.failed => (title, body),
      _ => (amount == null ? 'Sending' : 'Sending $amount', 'Keep Zafe open.'),
    };
    return MobileTransactionProgressScreen(
      phase: phase,
      title: phoneTitle,
      body: phoneBody,
      canPop: true,
      bodyMaxWidth: 260,
      background: SentArt(
        sent: phase == MobileTransactionProgressPhase.succeeded,
        sending: phase == MobileTransactionProgressPhase.inProgress,
      ),
      successEffect: const CoinFountain(),
      primaryActionLabel: switch (phase) {
        MobileTransactionProgressPhase.failed => 'Try again',
        _ => null,
      },
      onPrimaryAction: switch (phase) {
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
        MobileTransactionProgressPhase.failed => 'Return home',
        MobileTransactionProgressPhase.inProgress => 'Back to Home',
        _ => null,
      },
      onSecondaryAction: switch (phase) {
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
    String body,
  ) {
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
