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
        rust.memoLength(memo: _sentMemo) <= 512 &&
        (ref.read(vaultProvider).canSign || _added.isEmpty);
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
    final memoLen = rust.memoLength(memo: _sentMemo);
    final ready = _deskValid;
    final paid = _deskPaid();
    final typed = _address.text.trim();
    final proposals = ref.watch(proposalsProvider);
    final checksTyped = check?.valid == true && !own;
    final isHiding = ref.watch(hiddenActivityProvider) != null;
    final everyone = [
      for (final x in _added) x.address,
      if (checksTyped) typed,
    ];
    final checks = _checksOf(everyone);
    final lookalikes = _lookalikes(everyone);
    PayeeLines payeesOf(int position) => PayeeLines.to(
      [everyone[position]],
      all: proposals.items,
      earlier: proposals.earlierPayments,
      checks: checks.skip(position).take(1).toList(),
      lookalikes: [
        for (final w in lookalikes)
          if (w.position == position) w,
      ],
    );
    List<LookalikeWarning> looksAt(int position) =>
        payeesOf(position).lookalikes;
    final showGrouped = check?.valid == true && !own && !_addressFocus.hasFocus;
    final payments = _payments;
    final clock = ref.watch(chainClockProvider);
    final policy = ref.watch(policyProvider).value;
    final settled = ready && !linked && _deskSettled == _deskKey;
    if (ready && !linked && !settled && _deskSoon?.isActive != true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _deskSettle();
      });
    }
    String zec(BigInt z) => amountWithTicker(
      ZecAmount.fromZatoshi(z).balance.amountText,
      hide: hide,
    );
    if (!linked && notASignerYet(ref)) {
      return DeskDocumentPage(
        crumb: 'New payment',
        child: DeskNext(kPayAfterChange, icon: DeskIcons.warn, lifted: true),
      );
    }
    return FutureBuilder<rust.PaymentQuote>(
      key: ValueKey(_vaultKey),
      future: settled ? _quoteOf(payments) : null,
      builder: (context, snap) {
        final quote = settled && snap.connectionState == ConnectionState.done
            ? snap.data
            : null;
        final problem = settled && quote == null ? snap.error : null;
        final now = policy?.now;
        final limit = now == null || hide || quote?.sendsAtHeight != null
            ? null
            : limitLeft(now, policy!.countedZat + _addedTotal);
        return DeskDocumentPage(
          crumb: linked ? 'Draft a payment' : 'New payment',
          width: 640,
          onBack: _busy ? () {} : () => context.pop(),
          bar: DeskBarRow(
            note: linked ? 'You propose it on your phone.' : null,
            actions: [
              if (linked)
                DeskButton(
                  label: 'Send to phone',
                  large: true,
                  onPressed: ready ? () => unawaited(_deskSendToPhone()) : null,
                )
              else
                DeskActionButton(
                  label: proposeLabel(
                    isHiding: isHiding,
                    isDoubted: lookalikes.isNotEmpty,
                  ),
                  kind: isHiding || lookalikes.isNotEmpty
                      ? DeskButtonKind.secondary
                      : DeskButtonKind.primary,
                  large: true,
                  busyLabel: _busy ? 'Building transaction...' : null,
                  errorFallback: kNoProposal,
                  enabled: quote != null && quote.cancelFirst == null,
                  afterSeen: true,
                  onPressed: _propose,
                ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const PaymentsResumeLine(),
              if (!linked) const DeskHiddenActivity(),
              const ReadingLine(),
              for (var i = 0; i < _added.length; i++)
                _DeskAddedRow(
                  index: i + 1,
                  payment: _added[i],
                  payees: payeesOf(i),
                  hide: hide,
                  onRemove: _busy ? null : () => _removeRecipient(i),
                ),
              _DeskField(
                label: _added.isEmpty ? 'To' : 'Recipient ${_added.length + 1}',
                mustSee: (_added.length, typed),
                chips: [
                  ('Paste', _paste),
                  ('Scan', _scan),
                  if (paid.isNotEmpty) ('Paid before', () => _pickPaid(paid)),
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
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          DeskPayeeLine(payeesOf(_added.length)),
                          _DeskLine(
                            text: check!.isPublic ? publicLine(1) : 'Shielded',
                            color: check.isPublic ? d.muted : d.okText,
                            icon: check.isPublic
                                ? DeskIcons.eye
                                : DeskIcons.shield,
                          ),
                          DeskLookalikes(looksAt(_added.length)),
                        ],
                      )
                    : null,
              ),
              _DeskField(
                label: 'Amount',
                mustSee: (_added.length, _amount.text),
                chips: [
                  (
                    '${zec(available < BigInt.zero ? BigInt.zero : available)} to spend now',
                    null,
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
                        onChanged: (_) => _deskRefresh(),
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
                below: tooMuch
                    ? _DeskLine(
                        text: 'Not enough $kZcashDefaultCurrencyTicker',
                        color: d.destructiveText,
                        icon: DeskIcons.warn,
                      )
                    : _held > BigInt.zero || limit != null
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_held > BigInt.zero)
                            _DeskLine(
                              text: hide
                                  ? kRestLocked
                                  : _heldLine(clock) ?? kRestLocked,
                              color: d.muted,
                            ),
                          if (limit != null)
                            _DeskLine(text: limit, color: d.muted),
                        ],
                      )
                    : null,
              ),
              if (quote != null)
                ..._deskStrips(quote, payments, clock: clock, policy: policy),
              if (!_paysPublicly)
                _DeskField(
                  label: 'Message',
                  mustSee: (_added.length, _memo),
                  trailing: memoLen > kCountsMessageFrom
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
              if (_added.length < kMaxRecipients - 1 && !linked)
                Align(
                  alignment: Alignment.centerLeft,
                  child: DeskButton(
                    label: 'Add another recipient',
                    kind: DeskButtonKind.ghost,
                    leading: DeskIcons.plus,
                    onPressed: ready && !_busy ? _addRecipient : null,
                  ),
                )
              else if (!linked)
                Text(
                  '$kMaxRecipients recipients at most',
                  style: DesktopType.body.copyWith(color: d.muted),
                ),
              if (problem != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: _DeskLine(
                    text: zafeErrorMessage(
                      problem,
                      fallback: 'Couldn\'t work out the fee.',
                    ),
                    color: d.destructiveText,
                    icon: DeskIcons.warn,
                  ),
                ),
              const DeskRule(top: 8, bottom: 0),
              DeskFact(
                'Approvals',
                '${summary.threshold} of ${summary.members.length} signers',
              ),
              if (quote != null && quote.cancelFirst == null) ...[
                if (quote.changeZat case final change?
                    when change > BigInt.zero)
                  DeskFact(kHeldWithIt, backAfterSent(change, hide: hide)),
                DeskFact(
                  'Network fee',
                  amountWithTicker(
                    ZecAmount.fromZatoshi(quote.feeZat).fee.amountText,
                    hide: false,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  List<Widget> _deskStrips(
    rust.PaymentQuote quote,
    List<rust.PaymentInput> payments, {
    required ChainClock? clock,
    required rust.PolicyInfo? policy,
  }) {
    final total = payments.fold(BigInt.zero, (sum, p) => sum + p.amountZat);
    Widget strip(Widget child) =>
        Padding(padding: const EdgeInsets.only(bottom: 12), child: child);
    if (quote.cancelFirst case final first?) {
      final (title, body) = _cancelFirstWords(first, payments);
      return [
        strip(
          DeskNext(
            title,
            body: body,
            icon: DeskIcons.warn,
            tone: DeskTone.warn,
            onTap: _known(first) == null
                ? null
                : () => unawaited(context.push('/proposal/$first')),
          ),
        ),
      ];
    }
    final at = quote.sendsAtHeight;
    final by = quote.approveByHeight;
    return [
      if (_shownBefore case final before?)
        strip(
          DeskNext(
            kPaymentChanged,
            body: quoteChanges(before, quote, clock).join(' '),
            icon: DeskIcons.warn,
            tone: DeskTone.warn,
          ),
        ),
      if (at != null)
        strip(
          DeskNext(
            _waitsUntil(clock, at),
            body: [
              if (policy?.now case final now?)
                limitReason(
                  total,
                  policy!.countedZat,
                  now,
                  fallback: policyLine(now),
                ),
              '$kAnyCanCancel $kCancelTakes',
              if (by != null && clock != null) 'Approve by ${clock.day(by)}.',
            ].join(' '),
            share: 0,
            lifted: true,
          ),
        ),
      for (final rival in quote.competesWith.take(1))
        strip(
          DeskNext(
            _rivalWords(rival).$1,
            body: _rivalWords(rival).$2,
            icon: DeskIcons.warn,
            tone: DeskTone.warn,
          ),
        ),
    ];
  }

  List<PaidBefore> _deskPaid() {
    final proposals = ref.watch(proposalsProvider);
    return [
      for (final k in paidBefore(proposals.items, proposals.earlierPayments))
        if (!_isOwn(k.address) && !_added.any((a) => a.address == k.address)) k,
    ];
  }

  Future<void> _pickPaid(List<PaidBefore> paid) async {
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
                  for (final k in paid.take(30))
                    DeskHover(
                      semanticsLabel: k.address,
                      onTap: () => Navigator.of(dialog).pop(k.address),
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
                                shortAddress(k.address),
                                style: DesktopType.monoShort.copyWith(
                                  color: d.ink,
                                ),
                              ),
                              Text(
                                [
                                  if (k.memo.isNotEmpty) k.memo,
                                  k.line,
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
}

class _DeskAddedRow extends StatelessWidget {
  const _DeskAddedRow({
    required this.index,
    required this.payment,
    required this.payees,
    required this.hide,
    required this.onRemove,
  });

  final int index;
  final rust.PaymentInput payment;
  final PayeeLines payees;
  final bool hide;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: MustSee(
        what: (index, payment.address, payment.amountZat, payment.memo),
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
                        style: DesktopType.body.copyWith(color: d.muted),
                      ),
                    DeskPayeeLine(payees),
                    DeskLookalikes(payees.lookalikes),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Zec(
                amount: hide
                    ? '•••'
                    : ZecAmount.fromZatoshi(
                        payment.amountZat,
                      ).balance.amountText,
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
    this.mustSee,
  });

  final String label;
  final Widget field;
  final List<(String, VoidCallback?)> chips;
  final String? trailing;
  final Color? trailingColor;
  final Widget? below;
  final Object? mustSee;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final card = DeskCard(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              Text(label, style: DesktopType.body.copyWith(color: d.muted)),
              if (chips.isNotEmpty)
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final (text, tap) in chips)
                      DeskHover(
                        semanticsLabel: text,
                        onTap: tap,
                        builder: (context, hover) => Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: hover && tap != null
                                ? d.line
                                : d.surfaceSunk,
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
                ),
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
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: mustSee == null ? card : MustSee(what: mustSee!, child: card),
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
