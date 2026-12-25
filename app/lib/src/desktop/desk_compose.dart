part of '../features/send/send_screen.dart';

extension _DeskCompose on _SendScreenState {
  bool get _deskValid {
    final check = _check;
    final amount = _amountZat;
    return check?.valid == true &&
        !_isOwn(_address.text) &&
        amount != null &&
        amount > BigInt.zero &&
        _addedTotal + amount <= _spendable &&
        rust.memoLength(memo: _memo) <= 512 &&
        (ref.read(vaultProvider).canSign || _added.isEmpty);
  }

  Future<void> _deskPropose() async {
    if (!_deskValid) return;
    await _propose();
  }

  Future<void> _deskSendToPhone() async {
    if (!_deskValid || _busy) return;
    final picked = await showDeskSendToPhone(context, _current);
    if (picked && mounted) context.go('/home');
  }

  Widget _desk() {
    final d = context.desk;
    final summary = ref.watch(vaultProvider).summary;
    if (summary == null) return const SizedBox.shrink();
    final linked = !ref.watch(canSignProvider);
    final hide = ref.watch(privacyModeProvider);
    final check = _check;
    final own = check?.valid == true && _isOwn(_address.text);
    final badAddress = own || (check != null && !check.valid);
    final amount = _amountZat;
    final available = _spendable - _addedTotal;
    final tooMuch = amount != null && amount > available;
    final memoLen = rust.memoLength(memo: _memo);
    final ready = _deskValid;
    final paid = _deskPaid();
    final typed = _address.text.trim();
    final known = paid.where((p) => p.$1 == typed).firstOrNull;
    final showGrouped = check?.valid == true && !own && !_addressFocus.hasFocus;
    final fee = ready && !linked ? _feeOf(_payments) : null;
    final others = summary.threshold - 1;
    String zec(BigInt z) => amountWithTicker(
      ZecAmount.fromZatoshi(z).balance.amountText,
      hide: hide,
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () =>
            unawaited(_deskSubmit()),
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): () =>
            unawaited(_deskSubmit()),
      },
      child: DeskPushedPage(
        title: linked ? 'Draft a payment' : 'New payment',
        barWidth: 640,
        onBack: _busy ? () {} : () => context.pop(),
        bar: Row(
          children: [
            Expanded(
              child: Text(
                linked
                    ? 'You propose it on your phone.'
                    : others <= 0
                    ? 'You approve it as you propose it.'
                    : 'You approve it as you propose it. '
                          '${others == 1 ? 'One more signer approves.' : '$others more signers approve.'}',
                style: DesktopType.body.copyWith(color: d.muted),
              ),
            ),
            const SizedBox(width: 12),
            if (linked)
              DeskButton(
                label: 'Send to phone',
                large: true,
                keycap: 'Ctrl Enter',
                onPressed: ready ? () => unawaited(_deskSendToPhone()) : null,
              )
            else
              _DeskProposeButton(
                key: _deskPropose_,
                enabled: ready && !_busy,
                onPressed: _deskPropose,
              ),
          ],
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(40, 70, 40, 40),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const PaymentsResumeLine(),
                  for (var i = 0; i < _added.length; i++)
                    _DeskAddedRow(
                      index: i + 1,
                      payment: _added[i],
                      hide: hide,
                      onRemove: _busy ? null : () => _removeRecipient(i),
                    ),
                  _DeskField(
                    label: _added.isEmpty
                        ? 'To'
                        : 'Recipient ${_added.length + 1}',
                    chips: [
                      ('Paste', _paste),
                      ('Scan', _scan),
                      if (paid.isNotEmpty)
                        ('Paid before', () => _pickPaid(paid)),
                      if (!linked && _added.length < kMaxRecipients - 1)
                        ('Import CSV', _importCsv),
                    ],
                    field: CallbackShortcuts(
                      bindings: {
                        const SingleActivator(LogicalKeyboardKey.enter): () =>
                            _amountFocus.requestFocus(),
                        const SingleActivator(LogicalKeyboardKey.tab): () =>
                            _amountFocus.requestFocus(),
                      },
                      child: showGrouped
                          ? DeskHover(
                              semanticsLabel: 'Edit address',
                              onTap: _addressFocus.requestFocus,
                              builder: (context, hover) => Align(
                                alignment: Alignment.centerLeft,
                                child: GroupedAddress(
                                  address: _address.text.trim(),
                                ),
                              ),
                            )
                          : TextField(
                              inputFormatters: [
                                FilteringTextInputFormatter.deny(RegExp(r'\s')),
                              ],
                              controller: _address,
                              focusNode: _addressFocus,
                              maxLines: null,
                              minLines: 1,
                              onChanged: (_) => _validateAddress(),
                              cursorColor: d.brandText,
                              style: DesktopType.mono.copyWith(
                                color: d.inkSecondary,
                              ),
                              decoration: InputDecoration(
                                isCollapsed: true,
                                border: InputBorder.none,
                                hintText: 'Zcash address',
                                hintStyle: DesktopType.lede.copyWith(
                                  color: d.muted,
                                  wordSpacing: 0,
                                ),
                              ),
                            ),
                    ),
                    below: badAddress
                        ? _DeskLine(
                            text: own
                                ? 'This is the vault\'s own address. Enter a recipient.'
                                : check!.reason,
                            color: d.destructiveText,
                            icon: DeskIcons.warn,
                          )
                        : check?.valid == true
                        ? _DeskLine(
                            text: [
                              'Shielded',
                              if (known case (_, final memo, final day?))
                                [
                                  if (memo.isNotEmpty) memo,
                                  'paid ${_deskDate(day)}',
                                ].join(', '),
                            ].join(' · '),
                            color: d.okText,
                            icon: DeskIcons.shield,
                          )
                        : null,
                  ),
                  _DeskField(
                    label: 'Amount',
                    chips: [
                      (
                        '${zec(available < BigInt.zero ? BigInt.zero : available)} available',
                        null,
                      ),
                      if (_canSendAll)
                        (
                          _filling ? 'Working it out...' : 'Send all',
                          _filling || _busy ? null : _sendAll,
                        ),
                    ],
                    field: Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        IntrinsicWidth(
                          child: TextField(
                            controller: _amount,
                            focusNode: _amountFocus,
                            inputFormatters: [
                              DecimalAmountInputFormatter(
                                maxFractionDigits: 8,
                                maxLength: 17,
                              ),
                            ],
                            onChanged: (_) {
                              _fillProblem = null;
                              _fillPart = false;
                              _deskRefresh();
                            },
                            cursorColor: d.brandText,
                            style: DesktopType.composerAmount.copyWith(
                              color: tooMuch ? d.destructiveText : d.ink,
                            ),
                            decoration: InputDecoration(
                              isCollapsed: true,
                              border: InputBorder.none,
                              hintText: '0',
                              hintStyle: DesktopType.composerAmount.copyWith(
                                color: d.line,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          kZcashDefaultCurrencyTicker,
                          style: DesktopType.composerTicker.copyWith(
                            color: d.goldText,
                          ),
                        ),
                      ],
                    ),
                    below: _fillProblem != null
                        ? _DeskLine(
                            text: _fillProblem!,
                            color: d.destructiveText,
                            icon: DeskIcons.warn,
                          )
                        : _fillPart
                        ? _DeskLine(
                            text: _SendScreenState._fillPartWords,
                            color: d.muted,
                          )
                        : tooMuch
                        ? _DeskLine(
                            text: 'Not enough $kZcashDefaultCurrencyTicker',
                            color: d.destructiveText,
                            icon: DeskIcons.warn,
                          )
                        : _confirming > BigInt.zero
                        ? _DeskLine(
                            text:
                                '${zec(_confirming)} more is still confirming.',
                            color: d.muted,
                          )
                        : null,
                  ),
                  _DeskField(
                    label: 'Message',
                    trailing: memoLen > 0
                        ? '$memoLen/512'
                        : 'co-signers and the payee see it',
                    trailingColor: memoLen > 512 ? d.destructiveText : null,
                    field: _DeskMemo(
                      value: _memo,
                      onChanged: (m) => _deskSetMemo(m),
                    ),
                    below: memoLen > 512
                        ? _DeskLine(
                            text: 'Message is too long',
                            color: d.destructiveText,
                            icon: DeskIcons.warn,
                          )
                        : null,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                    child: Wrap(
                      spacing: 22,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (fee != null)
                          FutureBuilder<BigInt>(
                            future: fee,
                            builder: (context, snap) => _sum(
                              'Network fee',
                              snap.hasData
                                  ? amountWithTicker(
                                      ZecAmount.fromZatoshi(
                                        snap.data!,
                                      ).fee.amountText,
                                      hide: false,
                                    )
                                  : snap.hasError
                                  ? 'Unavailable'
                                  : '…',
                            ),
                          ),
                        _sum(
                          'Needs',
                          '${summary.threshold} of ${summary.members.length}',
                          after: ' approvals',
                        ),
                        if (!linked)
                          if (_added.length < kMaxRecipients - 1)
                            DeskHover(
                              semanticsLabel: 'Add another recipient',
                              onTap: ready ? _addRecipient : null,
                              builder: (context, hover) => Text(
                                '+ Add another recipient',
                                style: DesktopType.bodyMedium.copyWith(
                                  color: ready ? d.brandText : d.muted,
                                  decoration: hover
                                      ? TextDecoration.underline
                                      : null,
                                  decorationColor: d.brandText,
                                ),
                              ),
                            )
                          else
                            Text(
                              '$kMaxRecipients recipients at most',
                              style: DesktopType.body.copyWith(color: d.muted),
                            ),
                      ],
                    ),
                  ),
                  if (fee != null)
                    FutureBuilder<BigInt>(
                      future: fee,
                      builder: (context, snap) => snap.hasError
                          ? Padding(
                              padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
                              child: Text(
                                zafeErrorMessage(
                                  snap.error!,
                                  fallback: 'Couldn\'t work out the fee.',
                                ),
                                style: DesktopType.body.copyWith(
                                  color: d.destructiveText,
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<(String, String, DateTime?)> _deskPaid() {
    final seen = <String>{};
    final out = <(String, String, DateTime?)>[];
    final sent =
        ref
            .watch(proposalsProvider)
            .items
            .where((p) => p.stage == rust.ProposalStage.sent)
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    for (final p in sent) {
      final when = p.createdAt == BigInt.zero
          ? null
          : DateTime.fromMillisecondsSinceEpoch(p.createdAt.toInt() * 1000);
      for (final pay in p.payments) {
        if (seen.add(pay.address)) out.add((pay.address, pay.memo, when));
      }
    }
    return out;
  }

  Future<void> _pickPaid(List<(String, String, DateTime?)> paid) async {
    final picked = await showDeskDialog<String>(
      context,
      builder: (dialog) => DeskDialog(
        title: 'Paid before',
        onEscape: () => Navigator.of(dialog).pop(),
        content: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: SingleChildScrollView(
              child: Column(
                children: [
                  for (final (address, memo, day) in paid.take(30))
                    DeskHover(
                      semanticsLabel: address,
                      onTap: () => Navigator.of(dialog).pop(address),
                      builder: (context, hover) {
                        final d = context.desk;
                        return Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: hover ? d.window : null,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                shortAddress(address),
                                style: DesktopType.monoShort.copyWith(
                                  color: d.ink,
                                ),
                              ),
                              Text(
                                [
                                  if (memo.isNotEmpty) memo,
                                  if (day != null) 'paid ${_deskDate(day)}',
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: DesktopType.body.copyWith(
                                  color: d.muted,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          DeskButton(
            label: 'Cancel',
            kind: DeskButtonKind.secondary,
            keycap: 'Esc',
            onPressed: () => Navigator.of(dialog).pop(),
          ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    _address.text = picked;
    _validateAddress();
    _amountFocus.requestFocus();
  }

  Widget _sum(String label, String value, {String after = ''}) {
    final d = context.desk;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '$label '),
          TextSpan(
            text: value,
            style: DesktopType.bodyMedium.copyWith(color: d.ink),
          ),
          TextSpan(text: after),
        ],
      ),
      style: DesktopType.body.copyWith(color: d.muted),
    );
  }

  Future<void> _deskSubmit() async {
    if (!_deskValid || _busy) return;
    if (!ref.read(canSignProvider)) return _deskSendToPhone();
    await _deskPropose_.currentState?.run();
  }
}

class _DeskAddedRow extends StatelessWidget {
  const _DeskAddedRow({
    required this.index,
    required this.payment,
    required this.hide,
    required this.onRemove,
  });

  final int index;
  final rust.PaymentInput payment;
  final bool hide;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DeskCard(
        radius: 18,
        padding: const EdgeInsets.fromLTRB(18, 14, 12, 14),
        child: Row(
          children: [
            Text(
              '$index',
              style: DesktopType.bodyMedium.copyWith(color: d.muted),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    shortAddress(payment.address),
                    style: DesktopType.monoShort.copyWith(
                      color: d.inkSecondary,
                    ),
                  ),
                  if (payment.memo.isNotEmpty)
                    Text(
                      payment.memo,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DesktopType.body.copyWith(color: d.muted),
                    ),
                ],
              ),
            ),
            Zec(
              amount: hide
                  ? '•••'
                  : ZecAmount.fromZatoshi(payment.amountZat).balance.amountText,
              style: DesktopType.rowAmount,
              tickerStyle: DesktopType.rowTicker,
            ),
            const SizedBox(width: 8),
            DeskHover(
              semanticsLabel: 'Remove recipient $index',
              onTap: onRemove,
              builder: (context, hover) => Padding(
                padding: const EdgeInsets.all(6),
                child: DeskIcon(
                  DeskIcons.cross,
                  size: 16,
                  color: hover ? d.ink : d.muted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DeskField extends StatelessWidget {
  const _DeskField({
    required this.label,
    required this.field,
    this.chips = const [],
    this.trailing,
    this.trailingColor,
    this.below,
  });

  final String label;
  final Widget field;
  final List<(String, VoidCallback?)> chips;
  final String? trailing;
  final Color? trailingColor;
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DeskCard(
        radius: 18,
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(label, style: DesktopType.body.copyWith(color: d.muted)),
                const Spacer(),
                for (final (text, tap) in chips) ...[
                  const SizedBox(width: 6),
                  DeskHover(
                    semanticsLabel: text,
                    onTap: tap,
                    builder: (context, hover) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: hover && tap != null ? d.line : d.surfaceSunk,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        text,
                        style: DesktopType.bodyMedium.copyWith(
                          color: d.inkSecondary,
                        ),
                      ),
                    ),
                  ),
                ],
                if (trailing != null)
                  Text(
                    trailing!,
                    style: DesktopType.body.copyWith(
                      color: trailingColor ?? d.muted,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            field,
            if (below != null) ...[const SizedBox(height: 8), below!],
          ],
        ),
      ),
    );
  }
}

class _DeskLine extends StatelessWidget {
  const _DeskLine({required this.text, required this.color, this.icon});

  final String text;
  final Color color;
  final String? icon;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Row(
      children: [
        if (icon != null) ...[
          DeskIcon(icon!, size: 14, color: color),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(text, style: DesktopType.body.copyWith(color: color)),
        ),
      ],
    ),
  );
}

class _DeskMemo extends StatefulWidget {
  const _DeskMemo({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  State<_DeskMemo> createState() => _DeskMemoState();
}

class _DeskMemoState extends State<_DeskMemo> {
  late final _controller = TextEditingController(text: widget.value);

  @override
  void didUpdateWidget(_DeskMemo old) {
    super.didUpdateWidget(old);
    if (widget.value != _controller.text) _controller.text = widget.value;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return TextField(
      controller: _controller,
      maxLines: null,
      onChanged: widget.onChanged,
      cursorColor: d.brandText,
      style: DesktopType.lede.copyWith(color: d.ink),
      decoration: InputDecoration(
        isCollapsed: true,
        border: InputBorder.none,
        hintText: 'Add short encrypted message',
        hintStyle: DesktopType.lede.copyWith(color: d.muted),
      ),
    );
  }
}

class _DeskProposeButton extends StatefulWidget {
  const _DeskProposeButton({
    super.key,
    required this.enabled,
    required this.onPressed,
  });

  final bool enabled;
  final Future<void> Function() onPressed;

  @override
  State<_DeskProposeButton> createState() => _DeskProposeButtonState();
}

class _DeskProposeButtonState extends State<_DeskProposeButton> {
  bool _busy = false;
  String? _error;

  Future<void> run() async {
    if (_busy || !widget.enabled) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onPressed();
    } on ActionCancelled {
      return;
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = zafeErrorMessage(
            e,
            fallback: 'Couldn\'t create the proposal. Try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        DeskButton(
          label: _busy ? 'Building transaction...' : 'Propose payment',
          large: true,
          busy: _busy,
          keycap: _busy ? null : 'Ctrl Enter',
          onPressed: widget.enabled ? () => unawaited(run()) : null,
        ),
        if (_error != null)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _error!,
                textAlign: TextAlign.end,
                style: DesktopType.body.copyWith(color: d.destructiveText),
              ),
            ),
          ),
      ],
    );
  }
}

const _deskMonths = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _deskDate(DateTime t) {
  final l = t.toLocal();
  return '${l.day} ${_deskMonths[l.month - 1]}';
}
