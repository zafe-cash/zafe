part of '../features/link/link_screens.dart';

class _DeskLinkIntro extends StatelessWidget {
  const _DeskLinkIntro(this.view);

  final LinkIntroView view;

  @override
  Widget build(BuildContext context) => DeskColumnPage(
    title: 'Link a computer',
    onBack: view.onBack,
    children: [
      if (view.unchecked) ...[
        const DeskNext(
          'Couldn\'t check with the vault\'s server',
          body: 'A computer may already be linked.',
          icon: DeskIcons.warn,
          tone: DeskTone.warn,
        ),
        const SizedBox(height: 14),
      ],
      DeskCard(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          children: [
            const DeskPoint(
              icon: DeskIcons.eye,
              title: 'Sees the vault',
              body: 'The balance, every payment and who signs.',
            ),
            DeskPoint(
              icon: DeskIcons.sent,
              title: 'Drafts payments',
              body: 'You check and propose them on $thisDevice.',
            ),
            DeskPoint(
              icon: DeskIcons.lock,
              title: 'Never signs',
              body: 'Your key stays on $thisDevice.',
            ),
          ],
        ),
      ),
      const SizedBox(height: 22),
      Align(
        alignment: Alignment.centerLeft,
        child: DeskButton(
          label: 'Scan its code',
          leading: DeskIcons.qr,
          large: true,
          onPressed: view.onScan,
        ),
      ),
    ],
  );
}

class _DeskLinkedComputers extends StatelessWidget {
  const _DeskLinkedComputers(this.view);

  final LinkedComputersView view;

  @override
  Widget build(BuildContext context) {
    final rows = view.rows;
    return DeskColumnPage(
      title: rows.length > 1 ? 'Linked computers' : 'Linked computer',
      onBack: view.onBack,
      children: [
        if (view.outOfDate) ...[
          const DeskNext(
            'Couldn\'t check with the vault\'s server',
            body: 'This list may be out of date.',
            icon: DeskIcons.warn,
            tone: DeskTone.warn,
          ),
          const SizedBox(height: 14),
        ],
        for (final row in rows) ...[_computer(row), const SizedBox(height: 12)],
        if (rows.where((r) => !r.revoked).length < 2)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Align(
              alignment: Alignment.centerLeft,
              child: DeskButton(
                label: 'Link another computer',
                kind: DeskButtonKind.secondary,
                leading: DeskIcons.plus,
                onPressed: view.onLinkAnother,
              ),
            ),
          ),
      ],
    );
  }

  Widget _computer(ComputerRow row) {
    final isUnlinking = view.unlinking.contains(row.reader);
    final isUnknown = row.unknown && !row.revoked;
    final error = view.errors[row.reader];
    return DeskNext(
      row.name,
      body: [
        error ?? (isUnlinking ? 'Unlinking...' : row.detail(view.now)),
        if (isUnknown) _kUnknownComputer,
      ].join('\n'),
      icon: isUnknown || error != null ? DeskIcons.warn : DeskIcons.eye,
      tone: isUnknown || error != null ? DeskTone.warn : DeskTone.calm,
      lifted: true,
      trailing: row.revoked || isUnlinking
          ? null
          : DeskButton(
              label: 'Unlink',
              kind: DeskButtonKind.ghost,
              onPressed: () => view.onUnlink(row),
            ),
    );
  }
}

class _DeskLinkCheck extends StatelessWidget {
  const _DeskLinkCheck(this.view);

  final LinkCheckView view;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final words = view.words;
    return DeskDocumentPage(
      crumb: 'Link a computer',
      onBack: view.onBack,
      bar: words == null
          ? null
          : DeskBarRow(
              actions: [
                DeskButton(
                  label: kDontMatch,
                  kind: DeskButtonKind.ghost,
                  onPressed: view.busy ? null : view.onMismatch,
                ),
                DeskActionButton(
                  label: kComparedAndMatch,
                  busyLabel: 'Linking...',
                  leading: DeskIcons.check,
                  large: true,
                  afterSeen: true,
                  onPressed: view.onMatch,
                ),
              ],
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            [view.vaultName, if (view.rule.isNotEmpty) view.rule].join(' · '),
            style: DesktopType.body.copyWith(color: d.muted),
          ),
          const SizedBox(height: 4),
          DeskTitle(
            child: Text(
              words == null
                  ? 'Waiting for the other computer'
                  : 'Same words on the other computer?',
              style: DesktopType.wordsTitle.copyWith(color: d.ink),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Link only a computer in front of you.',
            style: DesktopType.lede.copyWith(color: d.inkSecondary),
          ),
          const SizedBox(height: 22),
          if (words == null)
            const Align(alignment: Alignment.centerLeft, child: DeskPulse())
          else
            DeskWords(words),
          const SizedBox(height: 18),
          MustSee(
            what: view.vaultName,
            child: Text(
              _kWhatItSees,
              style: DesktopType.body.copyWith(color: d.muted),
            ),
          ),
        ],
      ),
    );
  }
}
