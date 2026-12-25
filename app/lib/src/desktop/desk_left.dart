part of '../features/proposals/left_screen.dart';

class _DeskLeft extends ConsumerWidget {
  const _DeskLeft({required this.txid});

  final String txid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final before = ref.watch(sentBeforeProvider);
    final spend = before.byTxid(txid);
    if (spend == null) {
      return DeskDocumentPage(
        crumb: 'Activity',
        child: Padding(
          padding: const EdgeInsets.only(top: 120),
          child: Center(
            child: before.loaded
                ? DeskTitle(
                    child: Text(
                      'Payment not found',
                      style: DesktopType.dialogTitle.copyWith(color: d.ink),
                    ),
                  )
                : const DeskPulse(),
          ),
        ),
      );
    }
    final hide = ref.watch(privacyModeProvider);
    return DeskDocumentPage(
      crumb: 'Activity',
      child: DeskDocument(
        children: [
          DeskBlock(
            child: DeskTitle(
              child: Text(
                kLeftLabel,
                style: DesktopType.bodyStrong.copyWith(color: d.inkSecondary),
              ),
            ),
          ),
          DeskBlock(
            top: 8,
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Zec(
                  amount: hide
                      ? fixedPrivacyMask()
                      : ZecAmount.fromZatoshi(spend.leftZat).receipt.amountText,
                  style: DesktopType.reviewAmount,
                  tickerStyle: DesktopType.reviewTicker,
                ),
              ),
            ),
          ),
          DeskBlock(
            top: 16,
            child: DeskNext(
              kBeforeSignerChange,
              body: unloggedNote,
              icon: DeskIcons.signers,
            ),
          ),
          const DeskBlock(child: DeskRule()),
          for (final (label, value) in leftFacts(
            spend,
            ref.watch(chainClockProvider),
          ))
            DeskBlock(child: DeskFact(label, value)),
          DeskBlock(
            child: DeskFact(
              'Tx ID',
              spend.txid,
              child: DeskTxId(txid: spend.txid),
            ),
          ),
        ],
      ),
    );
  }
}
