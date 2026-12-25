part of '../features/signers/change_screens.dart';

extension _DeskChangeWords on _ChangeWordsScreenState {
  Widget _desk({
    required rust.MemberChangeInfo? change,
    required String? words,
    required bool confirmed,
    required bool canDismiss,
    required VoidCallback leave,
  }) {
    final d = context.desk;
    final differs =
        !confirmed && ref.watch(wordsDifferProvider).contains((id, joiner));
    final me = ref.watch(vaultProvider).myKeyHex ?? '';
    final short = deskIsShort(context);
    return DeskDocumentPage(
      crumb: 'Signers',
      width: 760,
      isCentered: true,
      onBack: leave,
      bar: words == null
          ? null
          : DeskBarRow(
              actions: confirmed
                  ? [DeskButton(label: 'Done', onPressed: leave)]
                  : differs
                  ? [
                      DeskButton(
                        label: kCompareAgain,
                        kind: DeskButtonKind.ghost,
                        onPressed: () => ref
                            .read(wordsDifferProvider.notifier)
                            .again(id, joiner),
                      ),
                      DeskButton(label: 'See the change', onPressed: leave),
                    ]
                  : [
                      DeskActionButton(
                        label: kDontMatch,
                        kind: DeskButtonKind.secondary,
                        onPressed: () => _differ(canDismiss, change, leave),
                      ),
                      DeskActionButton(
                        label: kReadOutAndMatch,
                        leading: DeskIcons.check,
                        doneLabel: 'Confirmed',
                        afterSeen: true,
                        onPressed: () => _confirm(words),
                        onDone: () => unawaited(_afterMatch(leave)),
                      ),
                    ],
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ChangeWatch(),
          Center(
            child: SignerTile(keyHex: joiner, size: short ? 44 : 56),
          ),
          const SizedBox(height: 10),
          Text(
            'With ${shortKey(joiner)}',
            textAlign: TextAlign.center,
            style: DesktopType.monoShort.copyWith(color: d.inkSecondary),
          ),
          const SizedBox(height: 6),
          DeskTitle(
            child: Text(
              'Safety words',
              textAlign: TextAlign.center,
              style: DesktopType.wordsTitle.copyWith(color: d.ink),
            ),
          ),
          SizedBox(height: short ? 14 : 28),
          if (words == null)
            DeskNext(
              confirmed ? kWordsConfirmed : kWaitingForTheirs,
              icon: confirmed ? DeskIcons.check : DeskIcons.clock,
              lifted: true,
            )
          else if (differs && change != null)
            DeskNext(
              kWordsDiffer(shortKey(joiner)),
              body: mismatchBody(changeInputOf(ref, change), canDismiss: false),
              icon: DeskIcons.warn,
              tone: DeskTone.danger,
              lifted: true,
            )
          else ...[
            if (confirmed) ...[
              const DeskNext(
                kWordsConfirmed,
                icon: DeskIcons.check,
                lifted: true,
              ),
              SizedBox(height: short ? 12 : 18),
            ],
            DeskWords(words, isLarge: true),
            if (!confirmed) ...[
              SizedBox(height: short ? 16 : 28),
              Text(
                askForWords(me),
                textAlign: TextAlign.center,
                style: DesktopType.lede.copyWith(color: d.inkSecondary),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Future<void> _differ(
    bool canDismiss,
    rust.MemberChangeInfo? change,
    VoidCallback leave,
  ) async {
    final differ = ref.read(wordsDifferProvider.notifier);
    if (!canDismiss || change == null) return differ.differ(id, joiner);
    final sure = await showCancelConfirm(
      context,
      title: 'The words don\'t match?',
      body: mismatchBody(
        changeInputOf(ref, change, read: true),
        canDismiss: true,
      ),
      confirmLabel: kDontMatch,
    );
    if (!sure) throw const ActionCancelled();
    await differ.differ(id, joiner);
    await ref.read(memberChangeActionsProvider).dismiss(id, joiner);
    if (mounted) leave();
  }

  Future<void> _afterMatch(VoidCallback leave) async {
    if (ref.read(signerNamesProvider).nameOf(joiner) == null) {
      await showRenameSignerSheet(context, ref, joiner, title: 'Who was that?');
    }
    if (mounted) leave();
  }
}
