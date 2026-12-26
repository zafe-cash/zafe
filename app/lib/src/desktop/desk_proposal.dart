part of '../features/proposals/proposal_screen.dart';

extension _DeskProposal on _ProposalScreenState {
  Widget _desk(
    rust.ProposalInfo? p,
    rust.PastPayment? past,
    ProposalsState proposals,
    VaultState vault, {
    required bool isLoaded,
  }) {
    final crumb = DeskLocation.of(context)?.place?.label ?? 'Home';
    if (p == null) return _DeskMissing(crumb: crumb, isLoaded: isLoaded);
    final send = proposalClosed(p) ? null : proposals.sends[p.id];
    final sending = send?.running ?? false;
    final clock = ref.watch(chainClockProvider);
    final linked = !vault.canSign;
    if (!linked && _isRequest(p, send: send, clock: clock)) {
      final model = _requestModel(p);
      _soundWarning(model);
      _openAskedCancel(model.canCancel);
      return DeskDocumentPage(
        key: ValueKey('request ${p.id}'),
        crumb: crumb,
        bar: switch (_deskRequestActions(p, model)) {
          [] => null,
          final actions => DeskBarRow(
            note: model.kind == RequestKind.dontApprove
                ? declineNote(_input(p))
                : model.note,
            actions: actions,
          ),
        },
        child: _deskProposedBefore(
          DeskPaymentRequest(
            input: _input(p),
            model: model,
            failed: _cancelFailed,
          ),
        ),
      );
    }
    final model = _pageModel(p, past);
    final buttons = linked || past != null && !past.proposal.isMine
        ? const <Widget>[]
        : _deskActions(p, model, send: send);
    _openAskedCancel(
      !linked &&
          send == null &&
          model.buttons.any((b) => b.act == PageAct.cancel && b.enabled),
    );
    final note = linked || send != null ? null : model.note;
    return PopScope(
      canPop: !sending,
      child: DeskDocumentPage(
        key: ValueKey('page ${p.id}'),
        crumb: crumb,
        showBack: !sending,
        bar: note == null && buttons.isEmpty
            ? null
            : DeskBarRow(note: note, actions: buttons),
        child: _deskProposedBefore(
          DeskPaymentPage(
            input: _input(p),
            model: model,
            past: past,
            send: send,
            isWatching: linked,
            aside: linked && p.proposedAgain == null && !pastExpiry(p, clock)
                ? linkedAside(p)
                : null,
            onAlert: _alertOpens(model),
          ),
        ),
      ),
    );
  }

  Widget _deskProposedBefore(Widget page) => !widget.wasProposedBefore
      ? page
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const DeskNext(kAlreadyProposed, body: kNotProposedAgain),
            const SizedBox(height: 16),
            page,
          ],
        );

  void _openAskedCancel(bool canCancel) {
    if (!widget.asksCancel || _askedCancel || !canCancel) return;
    _askedCancel = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (mounted && await _askCancel()) await _cancelPayment('Cancel');
    });
  }

  Future<void> _cancelOnce(String action) async {
    if (!await _cancelPayment(action)) throw const ActionCancelled();
  }

  Widget _deskCancel(rust.ProposalInfo p, DeskButtonKind kind) =>
      DeskActionButton(
        key: ValueKey('cancel ${p.stage}'),
        label: cancelLabel(p),
        kind: kind,
        ask: _askCancel,
        onPressed: () => _cancelOnce('Cancel'),
      );

  List<Widget> _deskRequestActions(rust.ProposalInfo p, RequestModel model) {
    final asks = model.asksToApprove || _holdRequest;
    if (!_canDecline(model)) return const [];
    final isHiding = ref.watch(hiddenActivityProvider) != null;
    final decline = _reconsiders(p)
        ? null
        : DeskActionButton(
            key: const ValueKey('decline'),
            label: 'Decline',
            kind: asks ? DeskButtonKind.secondary : DeskButtonKind.ghost,
            doneLabel: 'Declined',
            onPressed: _declineRequest,
            onDone: _endHold,
          );
    if (!asks) {
      return [
        ?decline,
        if (model.canCancel) _deskCancel(p, DeskButtonKind.secondary),
      ];
    }
    return [
      if (model.canCancel) _deskCancel(p, DeskButtonKind.ghost),
      ?decline,
      DeskActionButton(
        key: const ValueKey('approve'),
        label: isHiding && model.mayPayTwice == null
            ? kApproveAnyway
            : model.approveLabel,
        large: true,
        kind: isHiding || model.isCareful
            ? DeskButtonKind.secondary
            : DeskButtonKind.primary,
        doneLabel: 'Approved',
        enabled: model.canApprove || _holdRequest,
        afterSeen: true,
        onPressed: () => _approveRequest(payAnyway: model.mayPayTwice != null),
        onDone: _afterApprove,
      ),
      if (model.mayPayTwice != null)
        DeskButton(
          key: const ValueKey('wait'),
          label: kWait,
          large: true,
          onPressed: _leave,
        ),
    ];
  }

  List<Widget> _deskActions(
    rust.ProposalInfo p,
    PaymentPageModel model, {
    required SendState? send,
  }) {
    final txid = p.txid ?? send?.txid;
    if (proposalSent(p) || send?.txid != null) {
      return [
        if (txid != null && p.payments.isNotEmpty)
          DeskCopyButton(
            label: 'Copy receipt',
            text: () => receiptText(_receipt(p, txid)),
          ),
      ];
    }
    if (send != null) {
      return [
        if (!send.running) ...[
          _deskCancel(p, DeskButtonKind.ghost),
          DeskActionButton(
            key: const ValueKey('retry'),
            label: 'Try again',
            large: true,
            onPressed: _startSend,
          ),
        ],
      ];
    }
    return [for (final b in model.buttons.reversed) _deskButton(p, b)];
  }

  Widget _deskButton(rust.ProposalInfo p, PageButton b) {
    final kind = switch (b.style) {
      _ when _isDoubted(b) => DeskButtonKind.secondary,
      PageButtonStyle.filled => DeskButtonKind.primary,
      PageButtonStyle.quiet => DeskButtonKind.secondary,
      PageButtonStyle.ghost => DeskButtonKind.ghost,
    };
    final key = ValueKey('${b.act} ${p.stage}');
    final large = b.style == PageButtonStyle.filled;
    return switch (b.act) {
      PageAct.approveInstead => DeskButton(
        key: key,
        label: b.label,
        kind: kind,
        onPressed: _reconsider,
      ),
      PageAct.approve => DeskActionButton(
        key: key,
        label: _labelOf(b),
        kind: kind,
        large: large,
        doneLabel: 'Approved',
        afterSeen: true,
        onPressed: () => _approveRequest(hold: false),
        onDone: _afterApprove,
      ),
      PageAct.cancel => _deskCancel(p, kind),
      PageAct.retryCancel => DeskActionButton(
        key: key,
        label: b.label,
        kind: kind,
        onPressed: () => _cancelOnce('Cancel'),
      ),
      PageAct.checkNow => DeskActionButton(
        key: key,
        label: b.label,
        busyLabel: 'Checking...',
        kind: kind,
        onPressed: _checkNow,
      ),
      PageAct.pickServer => DeskButton(
        key: key,
        label: b.label,
        kind: kind,
        onPressed: () => unawaited(context.push('/zcash-server')),
      ),
      PageAct.takeBack => DeskActionButton(
        key: key,
        label: b.label,
        kind: kind,
        ask: _askTakeBack,
        onPressed: () => _cancelOnce('Take back'),
      ),
      PageAct.proposeAgain => DeskButton(
        key: key,
        label: b.label,
        kind: kind,
        large: large,
        onPressed: b.enabled ? () => _proposeAgain(p) : null,
      ),
      PageAct.tellThem => DeskButton(
        key: key,
        label: b.label,
        kind: kind,
        onPressed: () => unawaited(_tellThem(p)),
      ),
      PageAct.sendNow => DeskActionButton(
        key: key,
        label: b.label,
        kind: kind,
        large: large,
        afterSeen: true,
        onPressed: _startSend,
      ),
    };
  }
}

class _DeskMissing extends ConsumerWidget {
  const _DeskMissing({required this.crumb, required this.isLoaded});

  final String crumb;
  final bool isLoaded;

  @override
  Widget build(BuildContext context, WidgetRef ref) => isLoaded
      ? DeskDocumentPage(
          crumb: crumb,
          bar: DeskBarRow(
            actions: [
              DeskActionButton(
                label: 'Check again',
                busyLabel: 'Checking...',
                kind: DeskButtonKind.ghost,
                onPressed: () =>
                    ref.read(proposalsProvider.notifier).refreshFresh(),
              ),
              DeskButton(
                label: 'See activity',
                kind: DeskButtonKind.secondary,
                onPressed: () => context.go('/activity'),
              ),
            ],
          ),
          child: DeskNext(
            kNotHereTitle,
            body: notHereBody,
            icon: DeskIcons.warn,
            lifted: true,
          ),
        )
      : DeskPushedPage(
          title: crumb,
          child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
        );
}
