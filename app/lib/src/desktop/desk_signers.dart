part of '../features/signers/signers_screen.dart';

const kNoSignerBackup = 'No backup';

class _DeskSigners extends ConsumerWidget {
  const _DeskSigners();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final vault = ref.watch(vaultProvider);
    final summary = vault.summary;
    if (summary == null) return const SizedBox.shrink();
    final names = ref.watch(signerNamesProvider);
    final me = vault.myKeyHex;
    final threshold = summary.threshold;
    final members = summary.members;
    final proposals = ref.watch(proposalsProvider);
    final backedUp = proposals.loaded ? proposals.backedUp : null;
    final canSign = vault.canSign;
    final notYet = notASignerYet(ref);
    final changes = ref.watch(memberChangesProvider).changes;
    final held = changes.any(changeHoldsPayments);
    final live = [
      for (final c in changes)
        if (changeLive(c)) c,
    ];
    final canChange = canSign && !held && !notYet;
    final now = ref.watch(nowProvider)();
    final iNeedBackup =
        canSign && ref.watch(backupStatusProvider).value == false;
    final saved = backedUp == null
        ? 0
        : members.where(backedUp.contains).length;
    final crowd = members.length > _DeskSignerGrid.most;
    final gap = deskIsShort(context) ? 14.0 : 22.0;
    final backups = backedUp == null
        ? null
        : DeskNext(
            'Backups: $saved of ${members.length}',
            body: backupHealthText(
              signers: members.length,
              threshold: threshold,
              backedUp: saved,
            ),
            icon: saved < members.length
                ? DeskIcons.warn
                : DeskIcons.shieldCheck,
            tone: saved < members.length ? DeskTone.warn : DeskTone.calm,
            lifted: true,
            trailing: iNeedBackup
                ? DeskButton(
                    label: 'Back up now',
                    onPressed: () => context.push('/export'),
                  )
                : null,
          );
    return ColoredBox(
      color: d.window,
      child: DeskArtScene(
        art: 'create_stones',
        alignment: const Alignment(0, 0.2),
        maxWidth: 880,
        crumb: false,
        bottom: 60,
        corner: const DeskNewPayment(),
        dense: crowd || live.isNotEmpty || iNeedBackup,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DeskTitle(
              child: Text(
                whoCanSend(threshold, members.length),
                textAlign: TextAlign.center,
                style: DesktopType.wordsTitle.copyWith(color: d.ink),
              ),
            ),
            SizedBox(height: gap),
            for (final change in live) ...[
              _DeskLiveChange(change),
              const SizedBox(height: 14),
            ],
            if (backups != null && iNeedBackup) ...[
              backups,
              const SizedBox(height: 14),
            ],
            _DeskSignerGrid(
              cards: [
                for (final m in members)
                  _DeskSigner(
                    keyHex: m,
                    name: m == me ? 'You' : names.nameOf(m),
                    me: m == me,
                    compact: crowd,
                    hasNoBackup:
                        backedUp != null &&
                        members.any(backedUp.contains) &&
                        !backedUp.contains(m),
                    unheardSince: m == me
                        ? null
                        : longUnheard(proposals.contact, m, now),
                    onTap: canSign && notYet
                        ? null
                        : m == me
                        ? (canSign ? () => showMyNameSheet(context, ref) : null)
                        : canSign
                        ? null
                        : () => showRenameSignerSheet(context, ref, m),
                    menu: m == me || !canSign || notYet
                        ? const []
                        : [
                            AppMenuItem(
                              label: 'Rename',
                              icon: AppIcons.edit,
                              onTap: () =>
                                  showRenameSignerSheet(context, ref, m),
                            ),
                            if (canChange) ...[
                              AppMenuItem(
                                label: 'Lost or new device',
                                icon: AppIcons.renew,
                                onTap: () => context.push(
                                  '/signers/change?leave=$m&join=1&phone=1',
                                ),
                              ),
                              AppMenuItem(
                                label: 'Replace',
                                icon: AppIcons.users,
                                onTap: () => context.push(
                                  '/signers/change?leave=$m&join=1',
                                ),
                              ),
                              if (members.length > 2)
                                AppMenuItem(
                                  label: 'Remove',
                                  icon: AppIcons.cross,
                                  destructive: true,
                                  onTap: () =>
                                      context.push('/signers/change?leave=$m'),
                                ),
                            ],
                          ],
                  ),
                if (canChange)
                  _DeskAddSigner(
                    compact: crowd,
                    onTap: () => context.push('/signers/change?join=1'),
                  ),
              ],
              compact: crowd,
            ),
            if (backups != null && !iNeedBackup) ...[
              const SizedBox(height: 14),
              backups,
            ],
            if (canSign && !notYet) ...[
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerLeft,
                child: DeskButton(
                  label: linkComputerLabel(
                    ref.watch(linkedComputersProvider).linkedCount,
                  ),
                  kind: DeskButtonKind.ghost,
                  onPressed: () => context.push('/linked-computers'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DeskLiveChange extends ConsumerWidget {
  const _DeskLiveChange(this.change);

  final MemberChangeInfo change;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final input = changeInputOf(ref, change);
    return DeskNext(
      changeHeadline(input),
      body: changeCard(input)?.title,
      icon: DeskIcons.signers,
      lifted: true,
      onTap: () => context.push('/signers/change/${change.id}'),
    );
  }
}

class _DeskSignerGrid extends StatelessWidget {
  const _DeskSignerGrid({required this.cards, required this.compact});

  static const most = 4;

  final List<Widget> cards;
  final bool compact;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 12.0;
      final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
      final least = (compact ? 250 : 138) * scale;
      final fits = ((box.maxWidth + gap) / (least + gap)).floor();
      final columns = fits
          .clamp(1, compact ? 3 : math.max(3, cards.length))
          .toInt();
      final rows = [
        for (var i = 0; i < cards.length; i += columns)
          cards.sublist(i, math.min(i + columns, cards.length)),
      ];
      return FocusTraversalGroup(
        child: Column(
          children: [
            for (final (i, row) in rows.indexed) ...[
              if (i > 0) const SizedBox(height: gap),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var j = 0; j < columns; j++) ...[
                      if (j > 0) const SizedBox(width: gap),
                      Expanded(
                        child: j < row.length ? row[j] : const SizedBox(),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      );
    },
  );
}

class _DeskSigner extends StatelessWidget {
  const _DeskSigner({
    required this.keyHex,
    required this.name,
    required this.me,
    required this.compact,
    required this.hasNoBackup,
    required this.unheardSince,
    required this.onTap,
    required this.menu,
  });

  final String keyHex;
  final String? name;
  final bool me;
  final bool compact;
  final bool hasNoBackup;
  final DateTime? unheardSince;
  final VoidCallback? onTap;
  final List<AppMenuItem> menu;

  @override
  Widget build(BuildContext context) => menu.isEmpty
      ? _card(context, onTap)
      : AppMenu(items: menu, builder: _card);

  Widget _card(BuildContext context, VoidCallback? open) {
    final d = context.desk;
    final align = compact ? TextAlign.start : TextAlign.center;
    final seen = unheardSince == null
        ? null
        : 'Last seen ${dayOf(unheardSince!)}';
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: compact
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Text(
          name ?? shortKey(keyHex),
          textAlign: align,
          style: DesktopType.bodyStrong.copyWith(color: d.ink),
        ),
        if (name != null)
          Text(
            shortKey(keyHex),
            style: DesktopType.monoShort.copyWith(color: d.muted),
          ),
        if (hasNoBackup)
          Text(
            kNoSignerBackup,
            textAlign: align,
            style: DesktopType.body.copyWith(color: d.goldText),
          ),
        if (seen != null)
          Text(
            seen,
            textAlign: align,
            style: DesktopType.body.copyWith(color: d.muted),
          ),
      ],
    );
    return DeskHover(
      semanticsLabel: [
        ?name,
        shortKey(keyHex),
        if (hasNoBackup) kNoSignerBackup,
        ?seen,
      ].join(', '),
      onTap: open,
      radius: 20,
      builder: (context, hover) => Container(
        decoration: BoxDecoration(
          color: d.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: me ? d.brandText : d.line, width: 1.5),
          boxShadow: hover && open != null
              ? deskRaisedShadow(d)
              : deskCardShadow(d),
        ),
        child: Stack(
          children: [
            Padding(
              padding: compact
                  ? const EdgeInsets.fromLTRB(14, 12, 34, 12)
                  : const EdgeInsets.fromLTRB(12, 22, 12, 18),
              child: compact
                  ? Row(
                      children: [
                        SignerTile(keyHex: keyHex, size: 40),
                        const SizedBox(width: 14),
                        Expanded(child: words),
                      ],
                    )
                  : Align(
                      alignment: Alignment.topCenter,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SignerTile(keyHex: keyHex, size: 64),
                          const SizedBox(height: 12),
                          words,
                        ],
                      ),
                    ),
            ),
            if (open != null)
              Positioned(
                right: 12,
                top: 12,
                child: DeskIcon(
                  menu.isEmpty ? DeskIcons.forward : DeskIcons.down,
                  size: 16,
                  color: hover ? d.ink : d.muted,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DeskAddSigner extends StatelessWidget {
  const _DeskAddSigner({required this.compact, required this.onTap});

  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final size = compact ? 40.0 : 64.0;
    return DeskHover(
      semanticsLabel: 'Add a signer',
      onTap: onTap,
      radius: 20,
      builder: (context, hover) {
        final face = Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(size * 0.28),
            border: Border.all(color: d.brandText, width: 1.5),
          ),
          alignment: Alignment.center,
          child: DeskIcon(DeskIcons.plus, color: d.brandText),
        );
        final label = Text(
          'Add a signer',
          textAlign: compact ? TextAlign.start : TextAlign.center,
          style: DesktopType.bodyStrong.copyWith(color: d.brandText),
        );
        return Container(
          padding: compact
              ? const EdgeInsets.fromLTRB(14, 12, 14, 12)
              : const EdgeInsets.fromLTRB(12, 22, 12, 18),
          decoration: BoxDecoration(
            color: hover ? d.surface : d.surfaceSunk,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: d.line, width: 1.5),
          ),
          child: compact
              ? Row(
                  children: [
                    face,
                    const SizedBox(width: 14),
                    Expanded(child: label),
                  ],
                )
              : Align(
                  alignment: Alignment.topCenter,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [face, const SizedBox(height: 12), label],
                  ),
                ),
        );
      },
    );
  }
}
