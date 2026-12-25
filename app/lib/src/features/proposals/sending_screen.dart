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
import '../../providers/chain_clock_provider.dart';
import '../payments/payment_acts.dart' show sendAct;
import 'sent_art.dart';
import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../desktop/desk_payment.dart' show kKeepOpen;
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

    final amount =
        p == null || p.payments.isEmpty || ref.watch(privacyModeProvider)
        ? null
        : zecText(p.totalZat);
    final me = ref.watch(vaultProvider).myKeyHex;
    final names = ref.watch(signerNamesProvider);
    final approvers = [
      for (final a in p?.approvals ?? const <String>[])
        if (a != me) memberLabel(a, me: me, names: names),
      if (p?.approvals.contains(me) ?? false) 'you',
    ];
    final (phoneTitle, phoneBody) = switch (phase) {
      MobileTransactionProgressPhase.succeeded => (
        amount == null ? 'On its way' : '$amount\nis on its way',
        approvers.isEmpty ? '' : 'Approved by ${joinAnd(approvers)}.',
      ),
      MobileTransactionProgressPhase.failed => (title, body),
      _ => (amount == null ? 'Sending' : 'Sending\n$amount', kKeepOpen),
    };
    if (isDesktopPlatform) return _desk(phase, phoneTitle, phoneBody);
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
        MobileTransactionProgressPhase.failed => _retry,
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
  Future<void> _retry() async {
    final p = ref.read(proposalsProvider).byId(widget.id);
    if (!await confirmUnlock(
      context,
      ref,
      reason: 'Unlock to send this payment',
      action: isDesktopPlatform ? 'Send now' : 'Unlock',
      act: p == null ? null : sendAct(p, clock: ref.read(chainClockProvider)),
    )) {
      return;
    }
    _announced = null;
    unawaited(ref.read(proposalsProvider.notifier).startSend(widget.id));
  }

  Widget _desk(
    MobileTransactionProgressPhase phase,
    String title,
    String body,
  ) => DeskSendMoment(
    phase: switch (phase) {
      MobileTransactionProgressPhase.succeeded => DeskSendPhase.sent,
      MobileTransactionProgressPhase.failed => DeskSendPhase.failed,
      _ => DeskSendPhase.sending,
    },
    title: title.replaceAll('\n', ' '),
    body: body,
    actions: switch (phase) {
      MobileTransactionProgressPhase.succeeded => [
        DeskButton(
          label: 'Done',
          large: true,
          kind: DeskButtonKind.secondary,
          autofocus: true,
          onPressed: () => context.go('/home'),
        ),
      ],
      MobileTransactionProgressPhase.failed => [
        DeskButton(
          label: 'Return home',
          kind: DeskButtonKind.ghost,
          onPressed: () => context.go('/home'),
        ),
        DeskButton(
          label: 'Try again',
          large: true,
          onPressed: () => unawaited(_retry()),
        ),
      ],
      _ => [
        DeskButton(
          label: 'Back to Home',
          kind: DeskButtonKind.ghost,
          onPressed: () => context.go('/home'),
        ),
      ],
    },
  );
}
