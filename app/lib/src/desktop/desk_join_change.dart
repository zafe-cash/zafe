part of '../features/signers/join_change_screen.dart';

const _kDoor = Alignment(-0.05, 0);

extension _DeskJoin on _JoinChangeState {
  List<Widget> _peers(List<rust.JoinPeer> peers) => [
    for (final (i, p) in peers.indexed)
      DeskWordsWith(
        member: p.member,
        words: p.words ?? kTheirsClosed,
        tag: p.isProposer ? 'Invited you' : null,
        last: i == peers.length - 1,
      ),
  ];

  Widget _desk({
    required rust.JoinInviteInfo info,
    required String? words,
    required List<rust.JoinPeer> others,
    required String activeId,
  }) {
    final d = context.desk;
    final confirmed = _confirmed.isNotEmpty;
    final pair = (kJoinRoom, info.proposer);
    final differs = !confirmed && ref.watch(wordsDifferProvider).contains(pair);
    final asks = words != null && !confirmed && !differs;
    final differ = ref.read(wordsDifferProvider.notifier);
    Future<void> remove() =>
        confirmRemoveVault(context, ref, vaultId: activeId, name: info.name);
    return SeenGate(
      child: DeskSplit(
        art: 'join_doorway',
        artAlignment: _kDoor,
        muted: differs || _over.isNotEmpty,
        showBack: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Joining ${info.name}',
              style: DesktopType.body.copyWith(color: d.muted),
            ),
            const SizedBox(height: 4),
            DeskTitle(
              child: Text(
                differs
                    ? kWordsDiffer(shortKey(info.proposer))
                    : asks
                    ? 'Safety words'
                    : confirmed
                    ? 'Waiting for the vault'
                    : kWaitingForSigners,
                style: DesktopType.wordsTitle.copyWith(color: d.ink),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              differs
                  ? differJoining(shortKey(info.proposer))
                  : asks
                  ? readTheseTo(info.proposer)
                  : confirmed
                  ? inviterConfirms(info.proposer)
                  : wordsShowOnce(info.proposer),
              style: DesktopType.lede.copyWith(color: d.inkSecondary),
            ),
            if (_over.isNotEmpty) ...[
              const SizedBox(height: 18),
              DeskNext(
                saysOver(_over),
                body: kAskFirst,
                icon: DeskIcons.warn,
                tone: DeskTone.warn,
                lifted: true,
              ),
            ],
            if (asks) ...[const SizedBox(height: 22), DeskWords(words)],
            if (_step == null && _error == null) ...[
              const SizedBox(height: 22),
              const Align(alignment: Alignment.centerLeft, child: DeskPulse()),
            ],
            if (_error case final error?) ...[
              const SizedBox(height: 16),
              Text(error, style: DesktopType.body.copyWith(color: d.goldText)),
            ],
            if (asks || differs) ...[
              const SizedBox(height: 24),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  if (asks) ...[
                    DeskButton(
                      label: kDontMatch,
                      kind: DeskButtonKind.secondary,
                      onPressed: () =>
                          unawaited(differ.differ(kJoinRoom, info.proposer)),
                    ),
                    DeskActionButton(
                      label: kReadOutAndMatch,
                      kind: _over.isEmpty
                          ? DeskButtonKind.primary
                          : DeskButtonKind.secondary,
                      leading: DeskIcons.check,
                      doneLabel: 'Confirmed',
                      afterSeen: true,
                      alignStart: true,
                      onPressed: () => _confirm(words),
                    ),
                  ] else ...[
                    DeskButton(
                      label: kCompareAgain,
                      kind: DeskButtonKind.ghost,
                      onPressed: () =>
                          unawaited(differ.again(kJoinRoom, info.proposer)),
                    ),
                    DeskButton(
                      label: 'Leave',
                      kind: DeskButtonKind.secondary,
                      onPressed: () => unawaited(remove()),
                    ),
                  ],
                ],
              ),
            ],
            if (others.isNotEmpty && !differs) ...[
              const SizedBox(height: 28),
              Text(
                kEachAsks,
                style: DesktopType.body.copyWith(color: d.inkSecondary),
              ),
              const SizedBox(height: 6),
              ..._peers(others),
            ],
            if (!asks && !differs) ...[
              const SizedBox(height: 28),
              Align(
                alignment: Alignment.centerLeft,
                child: DeskButton(
                  label: 'Leave this setup',
                  kind: DeskButtonKind.ghost,
                  onPressed: () => unawaited(remove()),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _deskAfter(rust.JoinInviteInfo info, List<rust.JoinPeer> peers) {
    final d = context.desk;
    return DeskDocumentPage(
      crumb: 'Home',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DeskTitle(
            child: Text(
              'Safety words',
              textAlign: TextAlign.center,
              style: DesktopType.pageTitle.copyWith(color: d.ink),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '$kWaitingToApprove. $kStillAsks',
            textAlign: TextAlign.center,
            style: DesktopType.lede.copyWith(color: d.inkSecondary),
          ),
          const SizedBox(height: 22),
          if (_step == null && _error == null) const Center(child: DeskPulse()),
          if (peers.isNotEmpty)
            DeskCard(
              radius: 22,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: Column(children: _peers(peers)),
            ),
          if (_error case final error?) ...[
            const SizedBox(height: 16),
            Text(
              error,
              textAlign: TextAlign.center,
              style: DesktopType.body.copyWith(color: d.goldText),
            ),
          ],
        ],
      ),
    );
  }
}

class _DeskJoined extends StatelessWidget {
  const _DeskJoined({required this.name, required this.summary});

  final String name;
  final VaultSummary? summary;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return DeskSplit(
      art: 'join_doorway',
      artAlignment: _kDoor,
      showBack: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DeskTitle(
            child: Text(
              joinedTitle(name),
              style: DesktopType.wordsTitle.copyWith(color: d.ink),
            ),
          ),
          if (summary case final s?) ...[
            const SizedBox(height: 10),
            Text(
              '${s.threshold} of ${s.members.length} to send. Your backup is saved.',
              style: DesktopType.lede.copyWith(color: d.inkSecondary),
            ),
          ],
          const SizedBox(height: 26),
          DeskButton(
            label: 'Open $name',
            large: true,
            onPressed: () => context.go('/home'),
          ),
        ],
      ),
    );
  }
}

class _DeskNotYet extends ConsumerWidget {
  const _DeskNotYet({
    required this.title,
    required this.body,
    required this.step,
    required this.over,
  });

  final String title;
  final String body;
  final SeatStep step;
  final List<String> over;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final unknown = step == SeatStep.unknown;
    final left = !unknown && over.isNotEmpty;
    return DeskPushedPage(
      title: title,
      titleFocus: true,
      child: Center(
        child: step == SeatStep.checking
            ? const DeskPulse()
            : SingleChildScrollView(
                padding: const EdgeInsets.all(40),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DeskIconSeat(
                        unknown || left ? DeskIcons.warn : DeskIcons.clock,
                        tone: unknown || left ? DeskTone.warn : DeskTone.calm,
                      ),
                      const SizedBox(height: 18),
                      DeskTitle(
                        child: Text(
                          unknown
                              ? kSeatUnknown
                              : left
                              ? kNotASigner
                              : kNotASignerYet,
                          textAlign: TextAlign.center,
                          style: DesktopType.dialogTitle.copyWith(color: d.ink),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        left
                            ? '${saysOver(over)} Check with the person who invited you.'
                            : body,
                        textAlign: TextAlign.center,
                        style: DesktopType.lede.copyWith(color: d.inkSecondary),
                      ),
                      if (unknown) ...[
                        const SizedBox(height: 20),
                        DeskButton(
                          label: 'Try again',
                          kind: DeskButtonKind.secondary,
                          onPressed: () => ref.invalidate(seatProvider),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
