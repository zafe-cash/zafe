part of '../features/signers/change_screens.dart';

UnlockAct? _changeAct(
  String title,
  ChangeInput? input, {
  required String? line,
}) => input == null
    ? null
    : UnlockAct(
        title: title,
        facts: [('Change', changeHeadline(input))],
        line: line,
      );

UnlockAct? _approveAct(ChangeInput? input) {
  if (input == null) return null;
  final c = input.change;
  return UnlockAct(
    title: 'Approve this change of signers',
    amount: _amountOf(c.movingZat),
    facts: [
      ('Change', changeHeadline(input)),
      ('To send', _sizeChange(c)),
      if (c.stuckAtOldZat > BigInt.zero)
        ('Gets stuck', zecText(c.stuckAtOldZat)),
    ],
    line:
        '${handover(input, isAsked: true)} ${c.waitSecs > BigInt.zero ? kApprovalStands : kNoUndo}',
  );
}

String _sizeChange(rust.MemberChangeInfo c) {
  final now = '${c.oldThreshold} of ${c.oldMembers}';
  return now == _newSize(c) ? 'Still $now' : '$now → ${_newSize(c)}';
}

({String art, bool muted, Alignment alignment}) _artOf(ChangeInput input) {
  final c = input.change;
  final iLeave = c.leaving.contains(input.me);
  const door = Alignment(0, -0.35);
  return switch (c.stage) {
    rust.MemberChangeStage.done when iLeave => (
      art: 'join_doorway',
      muted: true,
      alignment: door,
    ),
    rust.MemberChangeStage.done => (
      art: 'create_stones',
      muted: false,
      alignment: const Alignment(0, -0.1),
    ),
    rust.MemberChangeStage.approved || rust.MemberChangeStage.waiting => (
      art: 'link_window',
      muted: false,
      alignment: const Alignment(0, -0.2),
    ),
    rust.MemberChangeStage.takenBack ||
    rust.MemberChangeStage.calledOff ||
    rust.MemberChangeStage.lapsed => (
      art: 'empty_ledger',
      muted: false,
      alignment: const Alignment(0, 0.2),
    ),
    _ when c.blockers.isNotEmpty => (
      art: 'link_window',
      muted: true,
      alignment: const Alignment(0, -0.2),
    ),
    _ when c.action == rust.MemberChangeAction.saveAndBackUp => (
      art: 'backup_seal',
      muted: false,
      alignment: const Alignment(0, 0.3),
    ),
    rust.MemberChangeStage.open
        when c.action != rust.MemberChangeAction.compareWords &&
            c.action != rust.MemberChangeAction.waitForJoiners =>
      (art: 'restore_key', muted: false, alignment: const Alignment(0, -0.7)),
    _ => (art: 'join_doorway', muted: false, alignment: door),
  };
}

const kAskedToCancel = 'Asked to cancel this change';

extension _DeskChange on _ChangeScreenState {
  ProposalInfo? _stopping(rust.MemberChangeInfo c) {
    if (c.stage != rust.MemberChangeStage.waiting &&
        c.stage != rust.MemberChangeStage.approved) {
      return null;
    }
    return ref
        .watch(proposalsProvider)
        .items
        .where(
          (p) =>
              p.payments.isEmpty &&
              !p.isAtTheOldAddress &&
              p.stage == ProposalStage.open &&
              p.createdAt >= c.createdAt,
        )
        .firstOrNull;
  }

  Widget _desk(MemberChangesState changes, rust.MemberChangeInfo? c) {
    final d = context.desk;
    if (c == null) {
      return DeskDocumentPage(
        crumb: 'Signers',
        child: Padding(
          padding: const EdgeInsets.only(top: 120),
          child: Center(
            child: changes.loaded || changes.error != null
                ? DeskTitle(
                    child: Text(
                      changes.loaded ? kChangeOver : changes.error!,
                      textAlign: TextAlign.center,
                      style: DesktopType.dialogTitle.copyWith(color: d.ink),
                    ),
                  )
                : const DeskPulse(),
          ),
        ),
      );
    }
    final input = changeInputOf(ref, c);
    final model = changePage(input, backedUp: _backedUp);
    final canSign = ref.watch(vaultProvider).canSign;
    final blocked = c.blockers.isNotEmpty && changeOpen(c);
    final stopping = _stopping(c);
    final quiet = ref.watch(quietChangesProvider).contains(quietMoment(input));
    final buttons = [
      if (canSign)
        for (final b in model.buttons)
          if (!(quiet && b.act == ChangeAct.notNow) &&
              !(stopping?.myVote == MyVote.approved &&
                  b.act == ChangeAct.callOff))
            b,
    ];
    final differ = canSign && changeOpen(c)
        ? [
            for (final j in joinersToCompare(c))
              if (ref.watch(wordsDifferProvider).contains((c.id, j.member!)))
                j.member!,
          ]
        : const <String>[];
    final art = _artOf(input);
    final risky = model.warnings.isNotEmpty || c.stuckAtOldAddresses.isNotEmpty;
    final seats = _seatsOf(input);
    final crowd = DeskSeats.isCrowd(
      seats.staying.length + seats.leaving.length + seats.joining.length,
    );
    final gap = deskIsShort(context) ? 12.0 : 20.0;
    return SeenGate(
      child: DeskPushedPage(
        title: 'Signers',
        titleFocus: true,
        bar: _bar(input, model, buttons, differ),
        child: DeskArtScene(
          art: art.art,
          muted: art.muted,
          alignment: art.alignment,
          dense:
              risky ||
              blocked ||
              crowd ||
              stopping != null ||
              differ.isNotEmpty,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ChangeWatch(),
              DeskSeats(
                staying: seats.staying,
                leaving: seats.leaving,
                joining: seats.joining,
                swaps: !changeEnded(c),
              ),
              SizedBox(height: gap),
              if (c.action != rust.MemberChangeAction.left)
                Text(
                  askedLine(input),
                  textAlign: TextAlign.center,
                  style: DesktopType.body.copyWith(color: d.inkSecondary),
                ),
              const SizedBox(height: 4),
              MustSee(
                what: model.headline,
                child: DeskTitle(
                  child: Text(
                    model.headline,
                    textAlign: TextAlign.center,
                    style: DesktopType.pageTitle.copyWith(color: d.ink),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                model.sub,
                textAlign: TextAlign.center,
                style: DesktopType.lede.copyWith(color: d.inkSecondary),
              ),
              SizedBox(height: gap),
              if (changes.isServerBusy) ...[
                DeskNext(
                  kServerBusyTitle,
                  body: kServerBusyBody,
                  icon: deskIconFor(AppIcons.renew),
                  lifted: true,
                ),
                const SizedBox(height: 10),
              ],
              for (final joiner in differ) ...[
                _DeskWithAction(
                  notice: DeskNext(
                    kWordsDiffer(shortKey(joiner)),
                    body: mismatchBody(input, canDismiss: false),
                    icon: DeskIcons.warn,
                    tone: DeskTone.danger,
                    lifted: true,
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (blocked) ...[
                Blockers(
                  title: 'Before it can be approved',
                  items: c.blockers,
                  approvals: c.oldThreshold,
                ),
                if (model.warnings.isNotEmpty ||
                    c.stuckAtOldAddresses.isNotEmpty)
                  const _DeskGroup(kKnowFirst),
              ],
              StuckMoney(stuck: c.stuckAtOldAddresses),
              for (final warning in model.warnings) _DeskWarning(warning),
              if (stopping != null) ...[
                DeskNext(
                  kAskedToCancel,
                  body:
                      '${stopping.approvals.length} of ${stopping.threshold} approved. $kStillMoves',
                  icon: DeskIcons.cross,
                  tone: DeskTone.warn,
                  lifted: true,
                  onTap: () => openProposal(context, stopping.id),
                ),
                const SizedBox(height: 10),
              ],
              if (model.showsStrip && !blocked && differ.isEmpty) ...[
                if (risky) const SizedBox(height: 10),
                _strip(input, model),
              ],
              if (model.note case final note?) _DeskNote(note),
              if (model.steps.isNotEmpty) ...[
                SizedBox(height: gap),
                _steps(
                  model.steps,
                  waits:
                      c.action == rust.MemberChangeAction.waitForJoiners ||
                      (input.isWatching &&
                          c.stage == rust.MemberChangeStage.waitingForJoiners),
                ),
              ],
              if (crowd) ...[
                const SizedBox(height: 24),
                DeskSeatList(
                  title: 'Will control the money',
                  seats: [...seats.joining, ...seats.staying],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _strip(ChangeInput input, ChangePageModel model) {
    final c = input.change;
    final at = c.movesAtHeight;
    final clock = input.clock;
    final moving =
        c.stage == rust.MemberChangeStage.waiting ||
        c.stage == rust.MemberChangeStage.approved;
    final share = moving && at != null && clock != null
        ? clock.share(at - c.waitSecs.toInt() ~/ kBlockSeconds, at)
        : null;
    return DeskNext(
      model.stripTitle,
      body: model.stripBody,
      icon: deskIconFor(model.stripIcon),
      share: share,
      lifted: true,
    );
  }

  Widget _steps(List<ChangeStep> steps, {required bool waits}) {
    final d = context.desk;
    final next = steps.indexWhere((s) => !s.done);
    final detail = steps.last.detail;
    return Column(
      children: [
        DeskSteps(
          steps: [for (final s in steps) s.title],
          current: next < 0
              ? steps.length
              : waits && next == 0
              ? -1
              : next,
        ),
        if (detail != null) ...[
          const SizedBox(height: 8),
          Text(
            detail,
            textAlign: TextAlign.center,
            style: DesktopType.body.copyWith(color: d.muted),
          ),
        ],
      ],
    );
  }

  Widget? _bar(
    ChangeInput input,
    ChangePageModel model,
    List<ChangeButton> buttons,
    List<String> differ,
  ) {
    final c = input.change;
    final canSign = !input.isWatching;
    final approves = c.approvals.contains(input.me);
    final note =
        _note ??
        (canSign ? model.askAgainNote : null) ??
        changedMind(input) ??
        (canSign &&
                changeOpen(c) &&
                !changeEnded(c) &&
                c.proposer != input.me &&
                !approves &&
                c.action != rust.MemberChangeAction.nothing
            ? howToSayNo(input)
            : null) ??
        (canSign ? null : _onThePhone(input));
    final asks =
        canSign &&
        c.action == rust.MemberChangeAction.waitForOthers &&
        !changeEnded(c);
    final unsaved =
        c.action == rust.MemberChangeAction.left &&
        canSign &&
        ref.watch(backupStatusProvider).value == false;
    final actions = [
      for (final b in _inOrder(buttons)) _deskButton(input, b, differ),
      if (asks)
        DeskButton(
          label: kTellThem,
          kind: DeskButtonKind.secondary,
          onPressed: () =>
              unawaited(showTellSheet(context, tellAboutChange(input))),
        ),
      if (unsaved)
        DeskButton(
          label: 'Back up now',
          kind: DeskButtonKind.secondary,
          leading: DeskIcons.lock,
          onPressed: () => context.push('/export'),
        ),
    ];
    if (note == null && actions.isEmpty) return null;
    return FocusTraversalGroup(
      child: DeskBarRow(note: note, actions: actions),
    );
  }

  List<ChangeButton> _inOrder(List<ChangeButton> buttons) {
    final ordered = buttons.reversed.toList();
    final approve = ordered.indexWhere((b) => b.act == ChangeAct.approve);
    if (approve < 0) return ordered;
    return [...ordered..removeAt(approve), ...buttons.where(_approves)];
  }

  bool _approves(ChangeButton b) => b.act == ChangeAct.approve;

  Widget _deskButton(ChangeInput input, ChangeButton b, List<String> differ) {
    final c = input.change;
    final first = changePage(input).primary?.act == b.act;
    final kind = b.quiet || (b.act == ChangeAct.approve && !first)
        ? DeskButtonKind.secondary
        : first
        ? DeskButtonKind.primary
        : DeskButtonKind.ghost;
    final key = ValueKey((b.act, c.stage));
    switch (b.act) {
      case ChangeAct.showInvite:
        return DeskButton(
          key: key,
          label: b.label,
          kind: kind,
          onPressed: () => context.push('/signers/change/${c.id}/invite'),
        );
      case ChangeAct.compareWords:
        final next =
            joinersToCompare(
              c,
            ).where((j) => !differ.contains(j.member)).firstOrNull ??
            joinersToCompare(c).firstOrNull;
        return DeskButton(
          key: key,
          label: b.label,
          kind: differ.contains(next?.member) ? DeskButtonKind.secondary : kind,
          onPressed: next == null
              ? null
              : () => context.push(
                  '/signers/change/${c.id}/words/${next.member}',
                ),
        );
      case ChangeAct.backUp:
        return DeskActionButton(
          key: key,
          label: b.label,
          kind: kind,
          leading: DeskIcons.lock,
          doneLabel: 'Saved',
          onPressed: _backUp,
        );
      case ChangeAct.approve:
        return DeskActionButton(
          key: key,
          label: b.label,
          kind: kind,
          leading: DeskIcons.check,
          doneLabel: 'Approved',
          afterSeen: true,
          onPressed: () => _approve(c.stuckAtOldZat),
        );
      case ChangeAct.follow:
        return DeskActionButton(
          key: key,
          label: b.label,
          kind: kind,
          doneLabel: 'Switched',
          onPressed: () => _follow(c),
        );
      case ChangeAct.takeBack:
        return DeskActionButton(
          key: key,
          label: b.label,
          kind: kind,
          doneLabel: 'Taken back',
          ask: _askTakeBack,
          onPressed: () async {
            if (!await _takeBack(c)) throw const ActionCancelled();
          },
        );
      case ChangeAct.callOff:
        return DeskActionButton(
          key: key,
          label: b.label,
          kind: kind,
          ask: () => _askCallOff(c),
          onPressed: () => _callOff(c),
        );
      case ChangeAct.putAway:
        return DeskActionButton(
          key: key,
          label: b.label,
          kind: kind,
          onPressed: () => _actions.putAway(c.id),
          onDone: _leavePage,
        );
      case ChangeAct.notNow:
        return DeskButton(
          key: key,
          label: b.label,
          kind: kind,
          onPressed: () => _notNow(c),
        );
      case ChangeAct.removeVault:
        return DeskButton(
          key: key,
          label: b.label,
          kind: DeskButtonKind.ghost,
          onPressed: () => removeLeftVault(context, ref),
        );
    }
  }
}

const kChangeOver = 'This change is over';

String? _onThePhone(ChangeInput input) {
  final c = input.change;
  final stays = c.staying.contains(input.me);
  if (c.stage == rust.MemberChangeStage.done) {
    return stays ? 'Switch on your phone' : null;
  }
  if (changeHoldsPayments(c)) return 'Cancel on your phone';
  if (changeEnded(c) || c.approvals.contains(input.me)) return null;
  if (c.stage == rust.MemberChangeStage.waitingForJoiners) {
    return c.proposer == input.me
        ? 'Invite and compare words on your phone'
        : 'Compare words on your phone';
  }
  if (c.blockers.isNotEmpty) return null;
  return stays && !c.ready.contains(input.me)
      ? 'Back up on your phone'
      : 'Approve on your phone';
}

({List<DeskSeat> staying, List<DeskSeat> leaving, List<DeskSeat> joining})
_seatsOf(ChangeInput input) {
  final c = input.change;
  final seats = changeSeats(c, isWatching: input.isWatching);
  final open = changeOpen(c) && !changeEnded(c);
  final joiners = {for (final j in c.joiners) ?j.member};
  String? note(String key) => changeEnded(c)
      ? null
      : c.approvals.contains(key)
      ? 'Approved'
      : !open
      ? null
      : c.approvals.isNotEmpty
      ? 'Not yet'
      : c.ready.contains(key)
      ? 'Backup saved'
      : null;
  DeskSeat seat(ChangeSeat s, {bool leaves = false}) => DeskSeat(
    keyHex: s.keyHex,
    name: s.keyHex == input.me
        ? 'You'
        : input.names.nameOf(s.keyHex) == null && s.unnamed != null
        ? '${s.unnamed} ${shortKey(s.keyHex)}'
        : input.who(s.keyHex),
    label: s.label,
    tone: s.tone,
    leaves: leaves,
    note: joiners.contains(s.keyHex) ? null : note(s.keyHex),
    waits: open && c.approvals.isNotEmpty && !c.approvals.contains(s.keyHex),
  );
  final staying = [
    for (final s in seats.after)
      if (!joiners.contains(s.keyHex)) seat(s),
  ];
  return (
    staying: [
      ...staying,
      if (staying.isEmpty)
        for (final key in c.staying)
          DeskSeat(
            keyHex: key,
            name: input.who(key),
            label: changeEnded(c) ? 'Still a signer' : 'Stays',
          ),
    ],
    leaving: [for (final s in seats.leaving) seat(s, leaves: !changeEnded(c))],
    joining: [
      for (final s in seats.after)
        if (joiners.contains(s.keyHex)) seat(s),
      if (!changeEnded(c))
        for (var i = joiners.length; i < c.joining; i++)
          const DeskSeat(
            name: 'New signer',
            label: 'Invited',
            tone: SeatTone.joins,
          ),
    ],
  );
}

class _DeskGroup extends StatelessWidget {
  const _DeskGroup(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: DesktopType.section.copyWith(color: context.desk.ink),
      ),
    ),
  );
}

class _DeskNote extends StatelessWidget {
  const _DeskNote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Text(
      text,
      style: DesktopType.body.copyWith(color: context.desk.inkSecondary),
    ),
  );
}

class _DeskWarning extends StatelessWidget {
  const _DeskWarning(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: DeskNext(
      text,
      icon: DeskIcons.warn,
      tone: DeskTone.warn,
      lifted: true,
    ),
  );
}

class _DeskWithAction extends StatelessWidget {
  const _DeskWithAction({required this.notice, this.action});

  final DeskNext notice;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final act = action;
    if (act == null) return notice;
    final beside = MediaQuery.textScalerOf(context).scale(10) <= 13;
    if (!beside) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          notice,
          const SizedBox(height: 8),
          Align(alignment: Alignment.centerRight, child: act),
        ],
      );
    }
    return DeskNext(
      notice.title,
      body: notice.body,
      icon: notice.icon,
      tone: notice.tone,
      onTap: notice.onTap,
      lifted: notice.lifted,
      trailing: act,
    );
  }
}

class _DeskBlockers extends StatelessWidget {
  const _DeskBlockers({
    required this.title,
    required this.lines,
    required this.onCombine,
  });

  final String title;
  final List<(BlockerLine, String?)> lines;
  final Future<void> Function() onCombine;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _DeskGroup(title),
      for (final (line, payment) in lines) ...[
        const SizedBox(height: 10),
        _DeskWithAction(
          notice: DeskNext(
            line.title,
            body: line.body,
            icon: line.waits ? DeskIcons.clock : DeskIcons.warn,
            tone: line.waits ? DeskTone.calm : DeskTone.warn,
            lifted: true,
          ),
          action: line.act == BlockerAct.combine
              ? DeskActionButton(
                  label: 'Join the pieces',
                  kind: DeskButtonKind.secondary,
                  onPressed: onCombine,
                )
              : line.act == BlockerAct.openPayment && payment != null
              ? DeskButton(
                  label: 'Open payment',
                  kind: DeskButtonKind.secondary,
                  onPressed: () => openProposal(context, payment),
                )
              : null,
        ),
      ],
    ],
  );
}

class _DeskStuck extends StatelessWidget {
  const _DeskStuck({required this.lines, required this.onMove});

  final List<StuckLine> lines;
  final Future<void> Function() onMove;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final line in lines) ...[
        const SizedBox(height: 10),
        _DeskWithAction(
          notice: DeskNext(
            line.title,
            body: '${line.body}\n${compactAddress(line.address)}',
            icon: DeskIcons.warn,
            tone: DeskTone.warn,
            lifted: true,
          ),
          action: switch (line.offer) {
            StuckOffer.openMove => DeskButton(
              label: 'Open its move',
              kind: DeskButtonKind.secondary,
              onPressed: () => openProposal(context, line.movePayment!),
            ),
            StuckOffer.move => DeskActionButton(
              label: 'Move it first',
              kind: DeskButtonKind.secondary,
              errorFallback: 'Couldn\'t move it.',
              onPressed: onMove,
            ),
            StuckOffer.none => null,
          },
        ),
      ],
    ],
  );
}
