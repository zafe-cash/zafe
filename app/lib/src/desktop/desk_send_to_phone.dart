import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors/zafe_error_copy.dart';
import '../core/formatting/zec_amount.dart';
import '../core/privacy/privacy_mask.dart';
import '../core/theme/app_theme.dart';
import '../providers/privacy_mode_provider.dart';
import '../providers/proposals_provider.dart';
import '../providers/vault_provider.dart';
import '../rust/api/linked.dart' as linked_api;
import '../rust/api/payments.dart' as rust;
import '../rust/api/vault_ops.dart' as rust;
import 'desktop_dialog.dart';
import 'desktop_kit.dart';

const kDraftPickupTime = Duration(minutes: 10);

const _refreshEvery = Duration(seconds: 5);

Future<bool> showDeskSendToPhone(
  BuildContext context,
  rust.PaymentInput payment,
) async =>
    await showDeskDialog<bool>(
      context,
      builder: (_) => DeskSendToPhone(payment: payment),
    ) ??
    false;

enum DeskDraftPhase { sending, waiting, failed, missed, code }

class DeskSendToPhoneView extends StatelessWidget {
  const DeskSendToPhoneView({
    super.key,
    required this.phase,
    required this.amount,
    required this.address,
    required this.uri,
    required this.onShowCode,
    required this.onSendAgain,
    required this.onDone,
    this.error,
  });

  final DeskDraftPhase phase;
  final String amount;
  final String address;
  final String uri;
  final VoidCallback onShowCode;
  final VoidCallback onSendAgain;
  final VoidCallback onDone;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final code = phase == DeskDraftPhase.code;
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
          : 'Read the address there before you propose.',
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
              amount: amount,
              style: DesktopType.askAmount,
              tickerStyle: DesktopType.askTicker,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'to ${shortAddress(address)}',
            textAlign: TextAlign.center,
            style: DesktopType.monoShort.copyWith(color: d.muted),
          ),
          if (status != null) ...[const SizedBox(height: 18), status],
        ],
      ),
      actions: [
        if (!code)
          DeskButton(
            label: 'Show a code instead',
            kind: DeskButtonKind.secondary,
            onPressed: uri.isEmpty ? null : onShowCode,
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
  const DeskSendToPhone({super.key, required this.payment});

  final rust.PaymentInput payment;

  @override
  ConsumerState<DeskSendToPhone> createState() => _DeskSendToPhoneState();
}

class _DeskSendToPhoneState extends ConsumerState<DeskSendToPhone> {
  late final Set<String> _before;
  late final String _uri;
  DeskDraftPhase _phase = DeskDraftPhase.sending;
  bool _showCode = false;
  String? _error;
  Timer? _missed;
  bool _open = true;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    _before = {for (final p in ref.read(proposalsProvider).items) p.id};
    final pay = widget.payment;
    String uri;
    try {
      uri = rust.paymentRequestUri(
        address: pay.address,
        amountZat: pay.amountZat,
        memo: pay.memo,
      );
    } catch (e) {
      uri = '';
      _error = zafeErrorMessage(e);
      _phase = DeskDraftPhase.failed;
    }
    _uri = uri;
    if (uri.isNotEmpty) unawaited(_send());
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
      await linked_api.sendDraft(seeds: seeds, view: view, uri: _uri);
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

  bool _pickedUp(List<rust.ProposalInfo> items) {
    final owner = ref.read(vaultProvider).myKeyHex;
    final pay = widget.payment;
    return items.any(
      (p) =>
          !_before.contains(p.id) &&
          p.author == owner &&
          p.payments.length == 1 &&
          p.payments.first.address == pay.address &&
          p.payments.first.amountZat == pay.amountZat,
    );
  }

  void _close(bool picked) {
    if (_closed) return;
    _closed = true;
    Navigator.of(context).pop(picked);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(proposalsProvider.select((p) => p.items), (_, items) {
      if (_pickedUp(items)) _close(true);
    });
    final hide = ref.watch(privacyModeProvider);
    final pay = widget.payment;
    final amount = hide
        ? fixedPrivacyMask(length: 3)
        : ZecAmount.fromZatoshi(pay.amountZat).balance.amountText;
    return DeskSendToPhoneView(
      phase: _showCode && _uri.isNotEmpty ? DeskDraftPhase.code : _phase,
      amount: amount,
      address: pay.address,
      uri: _uri,
      error: _error,
      onShowCode: () => setState(() => _showCode = true),
      onSendAgain: () => unawaited(_send()),
      onDone: () => _close(false),
    );
  }
}
