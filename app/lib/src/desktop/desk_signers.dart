part of '../features/signers/signers_screen.dart';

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
    final iNeedBackup =
        canSign && ref.watch(backupStatusProvider).value == false;
    String label(String k) => memberLabel(k, me: me, names: names);
    final missing = backedUp == null
        ? 0
        : members.where((m) => !backedUp.contains(m)).length;
    return DeskPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              'Signers',
              style: DesktopType.pageTitle.copyWith(color: d.ink),
            ),
          ),
          const SizedBox(height: 22),
          DeskCard(
            radius: 22,
            padding: const EdgeInsets.fromLTRB(26, 22, 22, 22),
            child: Row(
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  children: [
                    for (var i = 0; i < members.length; i++)
                      Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i < threshold ? d.brandText : null,
                          border: i < threshold
                              ? null
                              : Border.all(color: d.brandText, width: 2),
                        ),
                      ),
                  ],
                ),
                const SizedBox(width: 18),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '$threshold of ${members.length}',
                          style: DesktopType.ruleAmount.copyWith(color: d.ink),
                        ),
                        TextSpan(
                          text: '  approve each payment',
                          style: DesktopType.lede.copyWith(color: d.muted),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, box) {
              final columns = box.maxWidth > 760 ? 3 : 2;
              final width = (box.maxWidth - 14 * (columns - 1)) / columns;
              return Wrap(
                spacing: 14,
                runSpacing: 14,
                children: [
                  for (final m in members)
                    SizedBox(
                      width: width,
                      child: _DeskSigner(
                        keyHex: m,
                        label: label(m),
                        me: m == me,
                        backedUp: backedUp?.contains(m),
                        onTap: m != me
                            ? () => showRenameSignerSheet(context, ref, m)
                            : canSign
                            ? () => showMyNameSheet(context, ref)
                            : null,
                      ),
                    ),
                ],
              );
            },
          ),
          if (backedUp != null && missing > 0) ...[
            const SizedBox(height: 16),
            DeskAsk(
              who: 'Backups: ${members.length - missing} of ${members.length}',
              memo: backupHealthText(
                signers: members.length,
                threshold: threshold,
                backedUp: members.length - missing,
              ),
              action: iNeedBackup ? 'Back up now' : null,
              onAction: () => context.push('/export'),
            ),
          ],
        ],
      ),
    );
  }
}

class _DeskSigner extends StatelessWidget {
  const _DeskSigner({
    required this.keyHex,
    required this.label,
    required this.me,
    required this.backedUp,
    required this.onTap,
  });

  final String keyHex;
  final String label;
  final bool me;
  final bool? backedUp;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return DeskHover(
      semanticsLabel: me ? 'You, $label' : label,
      onTap: onTap,
      builder: (context, hover) => Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: d.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: me ? d.brandText : const Color(0x00000000),
            width: 1.5,
          ),
          boxShadow: hover ? deskRaisedShadow(d) : deskCardShadow(d),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SignerTile(keyHex: keyHex, size: 52),
            const SizedBox(height: 12),
            Text(
              me ? 'You' : label,
              style: DesktopType.section.copyWith(color: d.ink),
            ),
            Text(
              shortKey(keyHex),
              style: DesktopType.monoShort.copyWith(color: d.muted),
            ),
            if (backedUp != null) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  DeskIcon(
                    backedUp! ? DeskIcons.check : DeskIcons.warn,
                    size: 15,
                    color: backedUp! ? d.okText : d.goldText,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    backedUp! ? 'Backed up' : 'No backup',
                    style: DesktopType.body.copyWith(
                      color: backedUp! ? d.muted : d.goldText,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
