part of '../features/signers/change_screens.dart';

extension _DeskPlan on _ChangePlanState {
  UnlockAct? _planAct(int threshold) {
    final vault = ref.read(vaultProvider);
    final summary = vault.summary;
    if (summary == null) return null;
    final n = summary.members.length - widget.leaving.length + widget.joining;
    final now = '${summary.threshold} of ${summary.members.length}';
    return UnlockAct(
      title: _title(vault.myKeyHex, ref.read(signerNamesProvider)),
      facts: [
        (
          'To send',
          now == '$threshold of $n' ? 'Still $now' : '$now → $threshold of $n',
        ),
      ],
      line: [
        ?fewerToSend(summary.threshold, threshold),
        'Nothing changes until $now approve.',
      ].join('. '),
    );
  }

  Widget _desk({
    required String title,
    required VaultSummary summary,
    required int k,
    required int n,
    required AsyncValue<rust.MemberChangePreview> found,
    required List<PlanPoint> points,
    required String? leaver,
    required List<StuckLine> stuck,
    required String propose,
    required VoidCallback onDone,
  }) {
    final d = context.desk;
    final preview = found.value;
    final blocked = preview?.blockers.isNotEmpty ?? false;
    final names = ref.watch(signerNamesProvider);
    final me = ref.watch(vaultProvider).myKeyHex;
    final gap = deskIsShort(context) ? 16.0 : 24.0;
    final was = summary.threshold != k || summary.members.length != n;
    DeskSeat seat(String key, String label, {bool leaves = false}) => DeskSeat(
      keyHex: key,
      name: memberLabel(key, me: me, names: names),
      label: label,
      leaves: leaves,
    );
    final staying = [
      for (final key in summary.members)
        if (!widget.leaving.contains(key)) seat(key, 'Stays'),
    ];
    final leaving = [
      for (final key in widget.leaving)
        seat(key, leaver == null ? 'Leaves' : 'Old device', leaves: true),
    ];
    final joining = [
      for (var i = 0; i < widget.joining; i++)
        DeskSeat(
          name: leaver == null ? 'New signer' : 'New device',
          label: 'Joins',
          tone: SeatTone.joins,
        ),
    ];
    final proposing = DeskActionButton(
      label: propose,
      kind: stuck.isEmpty ? DeskButtonKind.primary : DeskButtonKind.secondary,
      doneLabel: 'Proposed',
      enabled: preview != null && !blocked,
      afterSeen: true,
      onPressed: () => _propose(k),
      onDone: onDone,
    );
    return DeskDocumentPage(
      crumb: 'Signers',
      bar: n < 2
          ? null
          : DeskBarRow(
              actions: [
                if (movesNow(stuck))
                  DeskOnceSeen(child: proposing)
                else
                  proposing,
                if (stuck.isNotEmpty) MoveFirstButton(stuck, isMain: true),
              ],
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DeskTitle(
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: DesktopType.pageTitle.copyWith(color: d.ink),
            ),
          ),
          SizedBox(height: gap),
          if (leaver != null) ...[RestoreFirst(leaver), SizedBox(height: gap)],
          DeskSeats(staying: staying, leaving: leaving, joining: joining),
          SizedBox(height: gap),
          MustSee(
            what: (k, n),
            child: DeskStepperRow(
              label: was
                  ? 'To send: ${summary.threshold} of ${summary.members.length} → $k of $n'
                  : '$k of $n to send',
              value: k,
              min: 2,
              max: n,
              onChanged: _pick,
            ),
          ),
          if (preview != null) const ReadingLine(offersServer: true),
          if (fewerToSend(summary.threshold, k) case final fewer?)
            _DeskWarning(fewer),
          if (found.hasError && preview == null) ...[
            const SizedBox(height: 10),
            _DeskWithAction(
              notice: DeskNext(
                zafeErrorMessage(
                  found.error!,
                  fallback: 'Couldn\'t check this change.',
                ),
                icon: DeskIcons.warn,
                tone: DeskTone.warn,
                lifted: true,
              ),
              action: DeskButton(
                label: 'Try again',
                kind: DeskButtonKind.secondary,
                onPressed: () =>
                    ref.invalidate(changePreviewProvider(_plan(k))),
              ),
            ),
            if (isStillReading(found.error)) ...[
              const SizedBox(height: 10),
              const Align(
                alignment: Alignment.centerRight,
                child: PickZcashServer(),
              ),
            ],
          ],
          if (preview != null) ...[
            if (blocked) ...[
              Blockers(
                title: 'Before it can be proposed',
                items: preview.blockers,
                approvals: summary.threshold,
              ),
              if (!preview.lateCoinsCanFollow ||
                  preview.stuckAtOldAddresses.isNotEmpty)
                const _DeskGroup(kKnowFirst),
            ],
            StuckMoney(
              stuck: preview.stuckAtOldAddresses,
              movesBelow: stuck.isNotEmpty,
            ),
            for (final warning in stayWarnings(
              stuckZat: blocked ? BigInt.zero : preview.stuckIfApprovedZat,
              lateCoinsCanFollow: preview.lateCoinsCanFollow,
              everyoneMustApprove: preview.everyoneMustApprove,
              members: n,
            ))
              _DeskWarning(warning),
            if (!preview.lateCoinsCanFollow) const _DeskNote(kStallNote),
          ],
          const SizedBox(height: 8),
          for (final point in points)
            MustSee(
              what: point,
              child: DeskPoint(
                icon: deskIconFor(point.icon),
                title: point.title,
                body: point.body,
              ),
            ),
          if (DeskSeats.isCrowd(
            staying.length + leaving.length + joining.length,
          )) ...[
            const SizedBox(height: 24),
            DeskSeatList(
              title: 'Will control the money',
              seats: [...joining, ...staying],
            ),
          ],
        ],
      ),
    );
  }
}

class _DeskChangeInvite extends ConsumerWidget {
  const _DeskChangeInvite({
    required this.id,
    required this.fresh,
    required this.name,
    required this.leaver,
  });

  final String id;
  final bool fresh;
  final String name;
  final String? leaver;

  static bool? _isExpecting(rust.MemberChangeInfo? change) =>
      change?.joiners.any((j) => j.state == rust.JoinerState.invited);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final snap = ref.watch(changeInviteProvider(id));
    final invite = snap.value;
    void done() => !fresh && context.canPop()
        ? context.pop()
        : context.pushReplacement('/signers/change/$id');
    ref.listen(memberChangesProvider.select((s) => _isExpecting(s.byId(id))), (
      was,
      expects,
    ) {
      if (was == true && expects == false) done();
    });
    return DeskDocumentPage(
      crumb: 'Signers',
      onBack: done,
      bar: DeskBarRow(
        actions: [
          DeskButton(
            label: 'Done',
            kind: DeskButtonKind.secondary,
            onPressed: done,
          ),
          if (invite != null)
            DeskActionButton(
              label: 'Copy invite',
              leading: DeskIcons.copy,
              doneLabel: 'Copied',
              resetAfterDone: true,
              onPressed: () => Clipboard.setData(
                ClipboardData(text: 'Join "$name" on Zafe: $invite'),
              ),
            ),
        ],
      ),
      child: Column(
        children: [
          DeskTitle(
            child: Text(
              leaver == null ? 'Invite the new signer' : 'Invite $leaver',
              textAlign: TextAlign.center,
              style: DesktopType.pageTitle.copyWith(color: d.ink),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            inviteOnlyTo(leaver),
            textAlign: TextAlign.center,
            style: DesktopType.lede.copyWith(color: d.inkSecondary),
          ),
          SizedBox(height: deskIsShort(context) ? 18 : 28),
          if (snap.isLoading)
            const Padding(padding: EdgeInsets.all(100), child: DeskPulse())
          else if (invite == null)
            _DeskWithAction(
              notice: DeskNext(
                snap.hasError
                    ? zafeErrorMessage(
                        snap.error!,
                        fallback: 'Couldn\'t reach the server.',
                      )
                    : kNoInvite,
                icon: DeskIcons.warn,
                lifted: true,
              ),
              action: snap.hasError
                  ? DeskButton(
                      label: 'Try again',
                      kind: DeskButtonKind.secondary,
                      onPressed: () => ref.invalidate(changeInviteProvider(id)),
                    )
                  : null,
            )
          else
            DeskQrCard(data: invite, semanticsLabel: 'QR code of the invite'),
          const SizedBox(height: 18),
          Text(
            kWordsFollow,
            textAlign: TextAlign.center,
            style: DesktopType.body.copyWith(color: d.muted),
          ),
        ],
      ),
    );
  }
}
