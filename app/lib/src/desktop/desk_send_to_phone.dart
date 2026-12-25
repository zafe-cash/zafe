import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors/zafe_error_copy.dart';
import '../core/formatting/zec_amount.dart';
import '../core/privacy/privacy_mask.dart';
import '../core/theme/app_theme.dart';
import '../features/send/payment_drafts.dart';
import '../providers/privacy_mode_provider.dart';
import '../providers/proposals_provider.dart';
import '../providers/vault_provider.dart';
import '../rust/api/linked.dart' as linked_api;
import '../rust/api/vault_ops.dart' as rust;
import 'desktop_dialog.dart';
import 'desktop_kit.dart';

const kDraftPickupTime = Duration(minutes: 10);

const _refreshEvery = Duration(seconds: 5);

const kSameAddress =
    'Your phone must show this same address. If it doesn\'t, don\'t propose it.';
const kSameAddresses =
    'Your phone must show these same addresses. If it doesn\'t, don\'t propose '
    'them.';

Future<bool> showDeskSendToPhone(
  BuildContext context, {
  required List<rust.PaymentInput> payments,
  required String uri,
  required SentToPhone sent,
}) async =>
    await showDeskDialog<bool>(
      context,
      builder: (_) => DeskSendToPhone(payments: payments, uri: uri, sent: sent),
    ) ??
    false;

enum DeskDraftPhase { sending, waiting, failed, missed, code }

class DeskSendToPhoneView extends StatelessWidget {
  const DeskSendToPhoneView({
    super.key,
    required this.phase,
    required this.payments,
    required this.uri,
    required this.onShowCode,
    required this.onSendAgain,
    required this.onDone,
    this.error,
    this.hide = false,
  });

  final bool hide;
  final DeskDraftPhase phase;
  final List<rust.PaymentInput> payments;
  final String uri;
  final VoidCallback onShowCode;
  final VoidCallback onSendAgain;
  final VoidCallback onDone;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final code = phase == DeskDraftPhase.code;
    final one = payments.length == 1;
    final total = payments.fold(BigInt.zero, (sum, p) => sum + p.amountZat);
    String text(BigInt zat) => hide
        ? fixedPrivacyMask(length: 3)
        : ZecAmount.fromZatoshi(zat).balance.amountText;
    final status = switch (phase) {
      DeskDraftPhase.sending || DeskDraftPhase.waiting => Semantics(
        liveRegion: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const DeskPulse(),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'Waiting for your phone',
                style: DesktopType.body.copyWith(color: d.muted),
              ),
            ),
          ],
        ),
      ),
      DeskDraftPhase.failed => Semantics(
        liveRegion: true,
        child: Text(
          error ?? 'Couldn\'t send it. Try again.',
          textAlign: TextAlign.center,
          style: DesktopType.body.copyWith(color: d.destructiveText),
        ),
      ),
      DeskDraftPhase.missed => Semantics(
        liveRegion: true,
        child: Text(
          'Your phone didn\'t pick it up.',
          textAlign: TextAlign.center,
          style: DesktopType.body.copyWith(color: d.ink),
        ),
      ),
      DeskDraftPhase.code => null,
    };
    final again =
        phase == DeskDraftPhase.failed || phase == DeskDraftPhase.missed;
    return DeskDialog(
      width: 520,
      centered: true,
      title: code ? 'Scan with Zafe on your phone' : 'Check it on your phone',
      body: code
          ? 'On your phone: New payment, then scan.'
          : one
          ? kSameAddress
          : kSameAddresses,
      onEscape: onDone,
      content: Column(
        children: [
          if (code) ...[
            const SizedBox(height: 18),
            DeskQrCard(data: uri, semanticsLabel: 'Payment request code'),
          ],
          const SizedBox(height: 14),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Zec(
              amount: text(total),
              style: DesktopType.askAmount,
              tickerStyle: DesktopType.askTicker,
            ),
          ),
          const SizedBox(height: 12),
          DeskSunk(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!one)
                  Text(
                    recipientsText(payments.length),
                    style: DesktopType.body.copyWith(color: d.muted),
                  ),
                for (final (i, pay) in payments.indexed) ...[
                  if (!one) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${i + 1}',
                            style: DesktopType.body.copyWith(color: d.muted),
                          ),
                        ),
                        Zec(
                          amount: text(pay.amountZat),
                          style: DesktopType.rowAmount,
                          tickerStyle: DesktopType.rowTicker,
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                  ],
                  GroupedAddress(address: pay.address),
                ],
              ],
            ),
          ),
          if (status != null) ...[const SizedBox(height: 18), status],
        ],
      ),
      actions: [
        if (!code)
          DeskButton(
            label: 'Show a code instead',
            kind: DeskButtonKind.secondary,
            onPressed: onShowCode,
          ),
        if (again) DeskButton(label: 'Send again', onPressed: onSendAgain),
        DeskButton(
          label: 'Done',
          kind: code ? DeskButtonKind.secondary : DeskButtonKind.ghost,
          keycap: 'Esc',
          onPressed: onDone,
        ),
      ],
    );
  }
}

class DeskSendToPhone extends ConsumerStatefulWidget {
  const DeskSendToPhone({
    super.key,
    required this.payments,
    required this.uri,
    required this.sent,
  });

  final List<rust.PaymentInput> payments;
  final String uri;
  final SentToPhone sent;

  @override
  ConsumerState<DeskSendToPhone> createState() => _DeskSendToPhoneState();
}

class _DeskSendToPhoneState extends ConsumerState<DeskSendToPhone> {
  DeskDraftPhase _phase = DeskDraftPhase.sending;
  bool _showCode = false;
  String? _error;
  Timer? _missed;
  bool _open = true;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_send());
    unawaited(_watch());
  }

  @override
  void dispose() {
    _open = false;
    _missed?.cancel();
    super.dispose();
  }

  Future<void> _send() async {
    _missed?.cancel();
    setState(() {
      _phase = DeskDraftPhase.sending;
      _error = null;
    });
    final vault = ref.read(vaultProvider);
    final seeds = vault.identity;
    final view = vault.view;
    try {
      if (seeds == null || view == null) {
        throw const UserFacingError('This vault isn\'t linked here.');
      }
      await linked_api.sendDraft(seeds: seeds, view: view, uri: widget.uri);
      if (!mounted) return;
      setState(() => _phase = DeskDraftPhase.waiting);
      _missed = Timer(kDraftPickupTime, () {
        if (mounted && _phase == DeskDraftPhase.waiting) {
          setState(() => _phase = DeskDraftPhase.missed);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = DeskDraftPhase.failed;
        _error = zafeErrorMessage(e, fallback: 'Couldn\'t send it. Try again.');
      });
    }
  }

  Future<void> _watch() async {
    while (_open) {
      await Future<void>.delayed(_refreshEvery);
      if (!_open || !mounted) return;
      try {
        await ref.read(proposalsProvider.notifier).refresh();
      } catch (_) {}
    }
  }

  void _close(bool picked) {
    if (_closed) return;
    _closed = true;
    Navigator.of(context).pop(picked);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(proposalsProvider.select((p) => p.items), (_, items) {
      if (widget.sent.isProposedIn(items)) _close(true);
    });
    return DeskSendToPhoneView(
      phase: _showCode ? DeskDraftPhase.code : _phase,
      payments: widget.payments,
      hide: ref.watch(privacyModeProvider),
      uri: widget.uri,
      error: _error,
      onShowCode: () => setState(() => _showCode = true),
      onSendAgain: () => unawaited(_send()),
      onDone: () => _close(false),
    );
  }
}
