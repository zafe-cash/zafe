part of '../features/send/send_screen.dart';

const kDraftPayment = 'Draft a payment';
const kAlreadyHere = 'Same address and amount as a payment in this list.';

typedef _DeskPay = ({rust.PaymentInput pay, String? problem, bool isOpen});

String _deskCount(int count) => recipientsText(count);

extension _DeskCompose on _SendScreenState {
  String _deskShort(BigInt missing) => missing <= _held
      ? 'Not enough ready to spend'
      : 'Not enough $kZcashDefaultCurrencyTicker';

  bool get _deskIsTyped =>
      [_address.text, _amount.text, _memo].any((t) => t.trim().isNotEmpty);

  int? get _deskEditorAt =>
      _deskFolded ? null : (_deskAt ?? _added.length).clamp(0, _added.length);

  List<rust.PaymentInput> get _deskPayments {
    final at = _deskEditorAt;
    if (at == null || (!_deskIsTyped && _added.isNotEmpty)) {
      return List.of(_added);
    }
    return [..._added.take(at), _current, ..._added.skip(at)];
  }

  PaymentDraft get _deskDraft => PaymentDraft(
    others: List.of(_added),
    address: _address.text,
    amount: _amount.text,
    memo: _memo,
    at: _deskAt,
    isFolded: _deskFolded,
  );

  void _deskKeep() {
    if (_draftOf case final vault?) {
      ref.read(paymentDraftsProvider.notifier).keep(vault, _deskDraft);
    }
  }

  VoidCallback _deskTakeDraft() {
    final vault = _draftOf;
    if (vault == null) return () {};
    final drafts = ref.read(paymentDraftsProvider.notifier);
    final draft = _deskDraft;
    _draftOf = null;
    drafts.drop(vault);
    return () {
      _draftOf = vault;
      drafts.keep(vault, draft);
    };
  }

  void _deskOpenDraft() {
    final vault = ref.read(vaultProvider).activeId;
    final held = ref.read(paymentDraftsProvider.notifier).held(vault);
    final brought = widget.prefill?.payments ?? const [];
    if (brought.isEmpty) {
      if (held != null) _deskRestore(held);
      _draftOf = vault;
    } else if (widget.prefill?.draft != null) {
      _draftOf = null;
    } else if (held == null) {
      _draftOf = vault;
    } else {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_deskAskAboutDraft(vault!, held)),
      );
    }
  }

  void _deskRestore(PaymentDraft held) {
    _added
      ..clear()
      ..addAll(held.others);
    _address.text = held.address;
    _amount.text = held.amount;
    _memo = held.memo;
    _deskAt = held.at;
    _deskFolded = held.isFolded;
    final typed = held.address.trim();
    _check = typed.isEmpty ? null : _deskCheck(typed);
  }

  rust.AddressCheck _deskCheck(String address) =>
      rust.checkAddress(networkName: kZafeNetwork, address: address);

  Future<void> _deskAskAboutDraft(String vault, PaymentDraft held) async {
    if (!mounted) return;
    final adds = await _deskAsk(
      title: 'Add this to your draft?',
      body: 'Your draft has ${_deskCount(held.recipients)}.',
      no: 'Discard the draft',
      yes: 'Add to it',
      later: 'Not now',
    );
    if (!mounted) return;
    if (adds == null) return context.pop();
    if (adds) {
      final brought = _deskPayments;
      _deskRestore(held);
      _deskCommit();
      final room = kMaxRecipients - _added.length;
      if (brought.length > room) {
        _draftOf = vault;
        _deskRefresh();
        return _deskCsvErrors([tooManyRecipients(brought.length, room)]);
      }
      _added.addAll(brought);
      _deskFolded = true;
    }
    _draftOf = vault;
    _deskRefresh();
  }

  Future<bool?> _deskAsk({
    required String title,
    required String body,
    required String no,
    required String yes,
    String? later,
  }) => showDeskDialog<bool>(
    context,
    builder: (dialog) {
      void answer(bool? it) => Navigator.of(dialog).pop(it);
      return DeskDialog(
        title: title,
        body: body,
        width: 520,
        onEscape: () => answer(null),
        actions: [
          if (later != null)
            DeskButton(
              label: later,
              kind: DeskButtonKind.ghost,
              keycap: 'Esc',
              onPressed: () => answer(null),
            ),
          DeskButton(
            label: no,
            kind: DeskButtonKind.secondary,
            onPressed: () => answer(false),
          ),
          DeskButton(label: yes, onPressed: () => answer(true)),
        ],
      );
    },
  );

  Future<void> _deskCsvErrors(List<String> errors) => showDeskDialog<void>(
    context,
    builder: (dialog) => DeskDialog(
      title: 'Couldn\'t import this file',
      body: 'Nothing was added.',
      onEscape: () => Navigator.of(dialog).pop(),
      content: Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            for (final error in errors)
              Text(
                error,
                style: DesktopType.body.copyWith(color: dialog.desk.ink),
              ),
          ],
        ),
      ),
      actions: [
        DeskButton(
          label: 'Close',
          kind: DeskButtonKind.secondary,
          keycap: 'Esc',
          onPressed: () => Navigator.of(dialog).pop(),
        ),
      ],
    ),
  );

  void _deskClear() {
    _address.clear();
    _amount.clear();
    _memo = '';
    _check = null;
  }

  int? _deskCommit() {
    final at = _deskEditorAt;
    final typed = at != null && _deskIsTyped;
    if (typed) _added.insert(at, _current);
    _deskClear();
    _deskFolded = _added.isNotEmpty;
    _deskAt = null;
    return typed ? at : null;
  }

  void _deskOpen(int position) {
    final blankAt = _deskIsTyped ? null : _deskEditorAt;
    _deskCommit();
    final target = blankAt != null && position > blankAt
        ? position - 1
        : position;
    final opened = _added.removeAt(target);
    _deskAt = target;
    _deskFolded = false;
    _edit(opened);
    _deskRefresh();
  }

  void _deskAdd() {
    _deskCommit();
    _deskFolded = false;
    _deskRefresh();
    _addressFocus.requestFocus();
  }

  void _deskFold() {
    _deskCommit();
    _deskRefresh();
  }

  void _deskRemoveOpen() {
    _deskClear();
    _deskFolded = _added.isNotEmpty;
    _deskAt = null;
    _deskRefresh();
  }

  void _deskRemove(int i) {
    final at = _deskAt;
    _added.removeAt(i);
    if (at != null && i < at) _deskAt = at - 1;
    if (_added.isEmpty) {
      _deskFolded = false;
      _deskAt = null;
    }
    _deskRefresh();
  }

  Future<void> _deskDiscard() async {
    final count = _deskDraft.recipients;
    if (count > 1 &&
        !await showDeskConfirm(
          context,
          title: 'Discard this draft?',
          body: 'It has ${_deskCount(count)}.',
          confirmLabel: 'Discard',
          cancelLabel: 'Keep it',
        )) {
      return;
    }
    if (!mounted) return;
    _deskTakeDraft();
    _added.clear();
    _deskClear();
    context.pop();
  }

  Future<void> _deskImport() async {
    final picked = await _pickCsv(_deskCsvErrors);
    if (picked == null || !mounted) return;
    final (name, text) = picked;
    final read = _readCsv(text, room: 1 << 20);
    if (!read.ok) return _deskCsvErrors(read.errors);
    await _deskTake(read.payments, from: name.isEmpty ? 'the file' : name);
  }

  Future<void> _deskApply(List<rust.ScannedPayment> scanned) async {
    if (_address.text.trim().toLowerCase().startsWith('zcash:')) {
      _address.clear();
    }
    if (scanned.length == 1) {
      final one = scanned.single;
      _address.text = one.address;
      if (one.amountZat > BigInt.zero) _amount.text = zecDecimal(one.amountZat);
      if (one.memo.isNotEmpty) _memo = one.memo;
      _deskFolded = false;
      _validateAddress();
      return _deskRefresh();
    }
    await _deskTake([
      for (final p in scanned)
        rust.PaymentInput(
          address: p.address,
          amountZat: p.amountZat,
          memo: p.memo,
        ),
    ], from: 'the payment request');
  }

  Future<void> _deskTake(
    List<rust.PaymentInput> payments, {
    required String from,
  }) async {
    final keepsTyped =
        !_deskIsTyped ||
        _deskProblem(_current) == null ||
        await _deskAsk(
              title: 'Keep what you typed?',
              body: 'It isn\'t finished yet.',
              no: 'Discard it',
              yes: 'Keep it',
            ) !=
            false;
    if (!mounted) return;
    final here = [..._added, if (keepsTyped && _deskIsTyped) _current];
    bool isHere(rust.PaymentInput p) => here.any(
      (x) => isSamePayee(x.address, p.address) && x.amountZat == p.amountZat,
    );
    final again = payments.where(isHere).length;
    var take = payments;
    if (again > 0) {
      final skips = await _deskAsk(
        title: again == payments.length
            ? again == 1
                  ? 'This one is already here'
                  : 'All $again are already here'
            : '$again of these ${again == 1 ? 'is' : 'are'} already here',
        body: kAlreadyHere,
        no: again == 1 ? 'Add it again' : 'Add them again',
        yes: again == 1 ? 'Skip it' : 'Skip them',
        later: 'Cancel',
      );
      if (skips == null || !mounted) return;
      if (skips) {
        take = [
          for (final p in payments)
            if (!isHere(p)) p,
        ];
      }
    }
    final room = kMaxRecipients - here.length;
    if (take.length > room) {
      return _deskCsvErrors([tooManyRecipients(take.length, room)]);
    }
    if (!keepsTyped) _deskClear();
    if (_deskIsTyped && _deskProblem(_current) != null) {
      _deskAt = _deskEditorAt;
    } else {
      _deskCommit();
    }
    _added.addAll(take);
    if (!_deskIsTyped) _deskFolded = _added.isNotEmpty;
    final skipped = payments.length - take.length;
    _deskCameIn = [
      take.isEmpty
          ? 'Nothing new in $from.'
          : 'Added ${take.length} from $from.',
      if (skipped > 0 && take.isNotEmpty)
        '$skipped ${skipped == 1 ? 'was' : 'were'} already here.',
    ].join(' ');
    _deskRefresh();
  }

  String? _deskProblem(rust.PaymentInput p) {
    if (p.address.isEmpty) return 'No address yet';
    final check = _deskCheck(p.address);
    if (!check.valid) return check.reason;
    if (_isOwn(p.address)) {
      return 'This is the vault\'s own address. Enter a recipient.';
    }
    if (p.amountZat <= BigInt.zero) return 'No amount yet';
    if (check.isPublic && p.memo.isNotEmpty) {
      return 'A public address can\'t take a message';
    }
    return rust.memoLength(memo: p.memo) > kMaxMemoBytes
        ? 'Message is too long'
        : null;
  }

  Future<void> _deskSendToPhone(String uri) async {
    if (_busy) return;
    final payments = _deskPayments;
    final before = ref.read(proposalsProvider).items;
    final sent = SentToPhone(
      owner: ref.read(vaultProvider).myKeyHex,
      before: before,
      payments: payments,
    );
    if (_draftOf case final vault?) {
      _deskKeep();
      ref.read(paymentDraftsProvider.notifier).noteSentToPhone(vault, sent);
    }
    final picked = await showDeskSendToPhone(
      context,
      payments: payments,
      uri: uri,
      sent: sent,
    );
    if (!picked || !mounted) return;
    _deskTakeDraft();
    context.go('/home');
  }

  (String?, String?) _deskRequest(List<rust.PaymentInput> payments) {
    try {
      final request = rust.draftRequest(payments: payments);
      final fit = request.firstThatFit;
      return request.uri == null
          ? (
              null,
              'Too much for one request. Your phone can take the first $fit. '
                  'Remove the rest and send them after.',
            )
          : (request.uri, null);
    } catch (e) {
      return (null, zafeErrorMessage(e));
    }
  }

  void _deskLeaveOnceProposed(
    Map<String, PaymentDraft>? was,
    Map<String, PaymentDraft> now,
  ) {
    final vault = _draftOf;
    final isGone =
        (was?.containsKey(vault) ?? false) && !now.containsKey(vault);
    if (!isGone || _deskDraft.isEmpty) return;
    _draftOf = null;
    if (ModalRoute.of(context)?.isCurrent ?? false) context.go('/home');
  }

  Widget _desk() {
    ref.listen(paymentDraftsProvider, _deskLeaveOnceProposed);
    final d = context.desk;
    final summary = ref.watch(vaultProvider).summary;
    if (summary == null) return const SizedBox.shrink();
    final linked = !ref.watch(canSignProvider);
    final hide = ref.watch(privacyModeProvider);
    final payments = _deskPayments;
    final editorAt = _deskEditorAt;
    final rows = <_DeskPay>[
      for (var i = 0; i <= _added.length; i++) ...[
        if (i == editorAt)
          (pay: _current, problem: _deskProblem(_current), isOpen: true),
        if (i < _added.length)
          (pay: _added[i], problem: _deskProblem(_added[i]), isOpen: false),
      ],
    ];
    final paying = [
      for (final row in rows)
        if (!row.isOpen || _deskIsTyped || _added.isEmpty) row,
    ];
    final total = payments.fold(BigInt.zero, (sum, p) => sum + p.amountZat);
    final available = _spendable - _addedTotal;
    final overspends = total > _spendable;
    final whole = paying.every((row) => row.problem == null) && !overspends;
    final (uri, tooLarge) = linked && whole
        ? _deskRequest(payments)
        : (null, null);
    final ready = whole && (!linked || uri != null);
    final paid = _deskPaid();
    final proposals = ref.watch(proposalsProvider);
    final checked = [
      for (final (i, row) in rows.indexed)
        if (row.pay.address.isNotEmpty &&
            _deskCheck(row.pay.address).valid &&
            !_isOwn(row.pay.address))
          (i, row.pay.address),
    ];
    final everyone = [for (final (_, address) in checked) address];
    final checks = _checksOf(everyone);
    final lookalikes = _lookalikes(everyone);
    final isHiding = ref.watch(hiddenActivityProvider) != null;
    PayeeLines? payeesOf(int row) {
      final position = checked.indexWhere((c) => c.$1 == row);
      return position < 0
          ? null
          : PayeeLines.to(
              [everyone[position]],
              all: proposals.items,
              earlier: proposals.earlierPayments,
              checks: checks.skip(position).take(1).toList(),
              lookalikes: [
                for (final w in lookalikes)
                  if (w.position == position) w,
              ],
            );
    }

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
    final waitsFor = switch (policy?.now) {
      final now?
          when linked &&
              total > BigInt.zero &&
              policy!.countedZat + total >= now.limitZat =>
        now,
      _ => null,
    };
    return FutureBuilder<rust.PaymentQuote>(
      key: ValueKey(_vaultKey),
      future: settled ? _quoteOf(payments) : null,
      builder: (context, snap) {
        final quote = settled && snap.connectionState == ConnectionState.done
            ? snap.data
            : null;
        final problem = settled && quote == null ? snap.error : null;
        final mayPayTwice = quote?.mayPayTwice != null;
        final now = policy?.now;
        final limit =
            now == null ||
                hide ||
                quote?.sendsAtHeight != null ||
                waitsFor != null
            ? null
            : limitLeft(now, policy!.countedZat + _addedTotal);
        final send = linked && ready && !_busy
            ? () => unawaited(_deskSendToPhone(uri!))
            : null;
        return CallbackShortcuts(
          bindings: {
            for (final (enter, mac) in const [
              (LogicalKeyboardKey.enter, false),
              (LogicalKeyboardKey.enter, true),
              (LogicalKeyboardKey.numpadEnter, false),
              (LogicalKeyboardKey.numpadEnter, true),
            ])
              if (mac == (defaultTargetPlatform == TargetPlatform.macOS))
                SingleActivator(enter, control: !mac, meta: mac): () =>
                    linked ? send?.call() : _deskPressPropose(quote),
          },
          child: DeskDocumentPage(
            crumb: linked ? kDraftPayment : 'New payment',
            width: 640,
            onBack: _busy ? () {} : () => context.pop(),
            bar: DeskBarRow(
              total: total == BigInt.zero
                  ? null
                  : [
                      if (paying.length > 1) _deskCount(paying.length),
                      zec(total),
                    ].join(' · '),
              note: linked ? 'You propose it on your phone.' : null,
              actions: [
                if (!_deskDraft.isEmpty)
                  DeskButton(
                    label: 'Discard',
                    kind: DeskButtonKind.ghost,
                    large: true,
                    onPressed: _busy ? null : () => unawaited(_deskDiscard()),
                  ),
                if (linked)
                  DeskButton(
                    label: 'Send to phone',
                    large: true,
                    onPressed: send,
                  )
                else
                  DeskActionButton(
                    key: _deskPropose,
                    label: proposeLabel(
                      isHiding: isHiding,
                      isDoubted: lookalikes.isNotEmpty,
                      mayPayTwice: mayPayTwice,
                    ),
                    kind: isHiding || mayPayTwice || lookalikes.isNotEmpty
                        ? DeskButtonKind.secondary
                        : DeskButtonKind.primary,
                    large: true,
                    busyLabel: _busy ? 'Building transaction...' : null,
                    errorFallback: kNoProposal,
                    enabled: quote != null,
                    afterSeen: true,
                    onPressed: _propose,
                  ),
                if (mayPayTwice)
                  DeskButton(
                    label: kWait,
                    large: true,
                    onPressed: _busy ? null : () => context.pop(),
                  ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const PaymentsResumeLine(),
                if (!linked) const DeskHiddenActivity(),
                const ReadingLine(),
                if (_deskCameIn case final line?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _DeskLine(
                      text: line,
                      color: d.inkSecondary,
                      icon: DeskIcons.check,
                    ),
                  ),
                for (final (i, row) in rows.indexed)
                  if (row.isOpen)
                    ..._deskEditor(
                      index: i,
                      isOneOfMany: _added.isNotEmpty,
                      payees: payeesOf(i),
                      paid: paid,
                      available: available,
                      limit: limit,
                      clock: clock,
                      zec: zec,
                      hide: hide,
                    )
                  else
                    _DeskAddedRow(
                      index: i + 1,
                      payment: row.pay,
                      problem: row.problem,
                      payees: payeesOf(i),
                      onOpen: _busy ? null : () => _deskOpen(i),
                      onRemove: _busy
                          ? null
                          : () => _deskRemove(
                              editorAt != null && i > editorAt ? i - 1 : i,
                            ),
                    ),
                if (editorAt == null) ...[
                  if (overspends)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _DeskLine(
                        text: _deskShort(total - _spendable),
                        color: d.destructiveText,
                        icon: DeskIcons.warn,
                      ),
                    )
                  else if (limit != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _DeskLine(text: limit, color: d.muted),
                    ),
                ],
                if (tooLarge != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: DeskNext(
                      tooLarge,
                      icon: DeskIcons.warn,
                      tone: DeskTone.warn,
                    ),
                  ),
                if (waitsFor != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: DeskNext(
                      'Waits ${daysText(waitsFor.delayDays)} before it goes out',
                      body: [
                        if (hide)
                          policyLine(waitsFor)
                        else
                          limitReason(
                            total,
                            policy!.countedZat,
                            waitsFor,
                            fallback: policyLine(waitsFor),
                          ),
                        '$kAnyCanCancel $kCancelTakes',
                      ].join(' '),
                      share: 0,
                      lifted: true,
                    ),
                  ),
                if (quote != null)
                  ..._deskStrips(quote, payments, clock: clock, policy: policy),
                if (rows.length >= kMaxRecipients)
                  Text(
                    '$kMaxRecipients recipients at most',
                    style: DesktopType.body.copyWith(color: d.muted),
                  )
                else if (editorAt == null || _deskIsTyped)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: DeskButton(
                      label: 'Add another recipient',
                      kind: DeskButtonKind.ghost,
                      leading: DeskIcons.plus,
                      onPressed:
                          !_busy &&
                              (editorAt == null ||
                                  _deskProblem(_current) == null)
                          ? _deskAdd
                          : null,
                    ),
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
                if (quote != null) ...[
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
          ),
        );
      },
    );
  }

  void _deskPressPropose(rust.PaymentQuote? quote) {
    if (quote != null) {
      unawaited(_deskPropose.currentState?.run());
    }
  }

  List<Widget> _deskEditor({
    required int index,
    required bool isOneOfMany,
    required PayeeLines? payees,
    required List<PaidBefore> paid,
    required BigInt available,
    required String? limit,
    required ChainClock? clock,
    required String Function(BigInt) zec,
    required bool hide,
  }) {
    final d = context.desk;
    final check = _check;
    final typed = _address.text.trim();
    final own = check?.valid == true && _isOwn(typed);
    final badAddress = own || (check != null && !check.valid);
    final amount = _amountZat;
    final tooMuch = amount != null && amount > available;
    final memoLen = rust.memoLength(memo: _sentMemo);
    final showGrouped = check?.valid == true && !own && !_addressFocus.hasFocus;
    return [
      _DeskField(
        label: isOneOfMany ? 'Recipient ${index + 1}' : 'To',
        mustSee: (index, typed, payees?.firstLine),
        chips: [
          ('Paste', _paste),
          ('Scan', _scan),
          if (paid.isNotEmpty) ('Paid before', () => _pickPaid(paid)),
          if (_added.length < kMaxRecipients - 1)
            ('Import CSV', () => unawaited(_deskImport())),
          if (isOneOfMany) ...[
            if (_deskIsTyped) ('Close', _busy ? null : _deskFold),
            ('Remove', _busy ? null : _deskRemoveOpen),
          ],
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
                    child: GroupedAddress(address: typed),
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
                  style: DesktopType.mono.copyWith(color: d.inkSecondary),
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
            : payees != null
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DeskPayeeLine(payees),
                  _DeskLine(
                    text: check!.isPublic ? publicLine(1) : 'Shielded',
                    color: check.isPublic ? d.muted : d.okText,
                    icon: check.isPublic ? DeskIcons.eye : DeskIcons.shield,
                  ),
                  DeskLookalikes(payees.lookalikes),
                ],
              )
            : null,
      ),
      _DeskField(
        label: 'Amount',
        mustSee: (index, _amount.text),
        onTap: _amountFocus.requestFocus,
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
                  hintStyle: DesktopType.composerAmount.copyWith(color: d.line),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              kZcashDefaultCurrencyTicker,
              style: DesktopType.composerTicker.copyWith(color: d.goldText),
            ),
          ],
        ),
        below: tooMuch || _held > BigInt.zero || limit != null
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (tooMuch)
                    _DeskLine(
                      text: _deskShort(amount - available),
                      color: d.destructiveText,
                      icon: DeskIcons.warn,
                    ),
                  if (_held > BigInt.zero)
                    _DeskLine(
                      text: hide
                          ? kRestLocked
                          : _heldLine(clock) ?? kRestLocked,
                      color: d.muted,
                    ),
                  if (limit != null && !tooMuch)
                    _DeskLine(text: limit, color: d.muted),
                ],
              )
            : null,
      ),
      if (!_paysPublicly)
        _DeskField(
          label: 'Message',
          mustSee: (index, _memo),
          trailing: memoLen > kCountsMessageFrom
              ? '$memoLen/512'
              : 'co-signers and the payee see it',
          trailingColor: memoLen > 512 ? d.destructiveText : null,
          field: _DeskMemo(value: _memo, onChanged: (m) => _deskSetMemo(m)),
          below: memoLen > 512
              ? _DeskLine(
                  text: 'Message is too long',
                  color: d.destructiveText,
                  icon: DeskIcons.warn,
                )
              : null,
        ),
    ];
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
    final at = quote.sendsAtHeight;
    final by = quote.approveByHeight;
    return [
      if (_mayPayTwice(quote) case final line?)
        strip(
          DeskNext(
            line,
            icon: DeskIcons.warn,
            tone: DeskTone.warn,
            onTap: _opens(quote.mayPayTwice!.payment),
          ),
        ),
      if (_twinOf(payments) case final twin?)
        strip(
          DeskNext(
            _twinLine(twin),
            icon: DeskIcons.warn,
            tone: DeskTone.warn,
            onTap: () => unawaited(context.push('/proposal/${twin.id}')),
          ),
        ),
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
        if (!_isOwn(k.address) &&
            !_added.any((a) => isSamePayee(a.address, k.address)))
          k,
    ];
  }

  Future<void> _pickPaid(List<PaidBefore> paid) async {
    final picked = await showDeskDialog<String>(
      context,
      builder: (_) => _DeskPaidBefore(paid),
    );
    if (picked == null || !mounted) return;
    _address.text = picked;
    _validateAddress();
    _amountFocus.requestFocus();
  }
}

class _DeskPaidBefore extends StatefulWidget {
  const _DeskPaidBefore(this.paid);

  final List<PaidBefore> paid;

  @override
  State<_DeskPaidBefore> createState() => _DeskPaidBeforeState();
}

class _DeskPaidBeforeState extends State<_DeskPaidBefore> {
  final _search = DeskSearch();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final found = [
      for (final k in widget.paid)
        if (_search.finds([k.address, k.memo, k.line])) k,
    ];
    return DeskDialog(
      title: 'Paid before',
      onEscape: () => Navigator.of(context).pop(),
      grabFocus: false,
      content: Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DeskSearchField(
              search: _search,
              hint: 'Search message or address',
              autofocus: true,
              onChanged: () => setState(() {}),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 300,
              child: found.isEmpty
                  ? Text(
                      kNothingFound,
                      style: DesktopType.body.copyWith(color: d.muted),
                    )
                  : ListView.builder(
                      itemCount: found.length,
                      itemBuilder: (context, i) => _row(context, found[i]),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        DeskButton(
          label: 'Cancel',
          kind: DeskButtonKind.secondary,
          keycap: 'Esc',
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, PaidBefore k) => DeskHover(
    semanticsLabel: k.address,
    onTap: () => Navigator.of(context).pop(k.address),
    builder: (context, hover) {
      final d = context.desk;
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: hover ? d.window : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'To ${shortAddress(k.address)}',
              style: DesktopType.monoShort.copyWith(color: d.ink),
            ),
            Text(
              [?quotedMessage(k.memo), k.line].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DesktopType.body.copyWith(color: d.muted),
            ),
          ],
        ),
      );
    },
  );
}

class _DeskAddedRow extends StatelessWidget {
  const _DeskAddedRow({
    required this.index,
    required this.payment,
    required this.problem,
    required this.payees,
    required this.onOpen,
    required this.onRemove,
  });

  final int index;
  final rust.PaymentInput payment;
  final String? problem;
  final PayeeLines? payees;
  final VoidCallback? onOpen;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: MustSee(
        what: (
          index,
          payment.address,
          payment.amountZat,
          payment.memo,
          payees?.firstLine,
        ),
        child: DeskHover(
          semanticsLabel: 'Open recipient $index',
          onTap: onOpen,
          radius: 18,
          builder: (context, hover) => DeskCard(
            radius: 18,
            padding: const EdgeInsets.fromLTRB(18, 14, 12, 14),
            child: Row(
              children: [
                SizedBox(
                  width: MediaQuery.textScalerOf(context).scale(18),
                  child: Text(
                    '$index',
                    style: DesktopType.bodyMedium.copyWith(color: d.muted),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        payment.address.isEmpty
                            ? '…'
                            : shortAddress(payment.address),
                        style: DesktopType.monoShort.copyWith(
                          color: d.inkSecondary,
                        ),
                      ),
                      if (quotedMessage(payment.memo) case final said?)
                        Text(
                          said,
                          style: DesktopType.body.copyWith(color: d.muted),
                        ),
                      if (problem case final problem?)
                        _DeskLine(
                          text: problem,
                          color: d.destructiveText,
                          icon: DeskIcons.warn,
                        ),
                      if (payees case final payees?) ...[
                        DeskPayeeLine(payees),
                        DeskLookalikes(payees.lookalikes),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Zec(
                  amount: ZecAmount.fromZatoshi(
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
    this.onTap,
  });

  final String label;
  final Widget field;
  final VoidCallback? onTap;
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
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true,
        onTap: onTap,
        child: mustSee == null ? card : MustSee(what: mustSee!, child: card),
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
