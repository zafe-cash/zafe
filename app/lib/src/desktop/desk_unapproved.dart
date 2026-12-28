part of '../features/home/unapproved_spend.dart';

typedef DeskSpend = ({
  rust.UnapprovedSpendDetail spend,
  String when,
  String? lost,
});

class DeskUnapproved extends StatelessWidget {
  const DeskUnapproved({
    super.key,
    required this.title,
    required this.meaning,
    required this.steps,
    required this.isJudged,
    required this.spends,
    required this.hide,
  });

  final String title;
  final String? meaning;
  final List<UnapprovedStep> steps;
  final bool isJudged;
  final List<DeskSpend> spends;
  final bool hide;

  @override
  Widget build(BuildContext context) {
    if (spends.isEmpty) {
      return const DeskNothingHere(
        title: 'Nothing to check here',
        body: 'This computer sees no payment sent without approval.',
      );
    }
    return DeskDocumentPage(
      crumb: 'Home',
      child: DeskDocument(
        addresses: [
          for (final s in spends)
            for (final payee in s.spend.payees) ?payee.address,
        ],
        children: [
          DeskBlock(
            child: DeskNext(
              title,
              body: meaning,
              icon: DeskIcons.warn,
              tone: DeskTone.danger,
            ),
          ),
          for (final step in steps)
            DeskBlock(
              child: DeskPoint(
                icon: deskIconFor(step.icon),
                title: step.title,
                body: step.body,
              ),
            ),
          if (!isJudged)
            DeskBlock(
              top: 18,
              child: Align(
                alignment: Alignment.centerLeft,
                child: DeskButton(
                  label: 'Open Status',
                  onPressed: () => context.push('/status'),
                ),
              ),
            ),
          for (final s in spends) ...[
            const DeskBlock(child: DeskRule()),
            ..._facts(context, s),
          ],
        ],
      ),
    );
  }

  Iterable<Widget> _facts(BuildContext context, DeskSpend s) sync* {
    final spend = s.spend;
    if (spend.leftZat > BigInt.zero) {
      yield DeskBlock(
        child: DeskFact(
          'Amount',
          '${_zec(spend.leftZat, hide: hide)}, fee included',
        ),
      );
    }
    for (final payee in spend.payees) {
      yield DeskBlock(
        child: DeskFact(
          'Went to',
          '',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (payee.address case final address?)
                GroupedAddress(address: address, align: TextAlign.end)
              else
                Text(
                  'An address $thisDevice can\'t read',
                  textAlign: TextAlign.end,
                ),
              Text(_zec(payee.amountZat, hide: hide)),
            ],
          ),
        ),
      );
    }
    if (spend.hasHiddenPayees) {
      yield DeskBlock(
        child: DeskFact(
          spend.payees.isEmpty ? 'Went to' : 'Also went to',
          'A private address',
        ),
      );
    }
    if (s.when.isNotEmpty) yield DeskBlock(child: DeskFact('Sent', s.when));
    if (spend.minedHeight > 0) {
      yield DeskBlock(child: DeskFact('Block', '${spend.minedHeight}'));
    }
    yield DeskBlock(
      child: DeskFact('Tx ID', spend.txid, child: DeskTxId(txid: spend.txid)),
    );
    if (s.lost case final lost?) {
      yield DeskBlock(
        top: 12,
        child: Align(
          alignment: Alignment.centerRight,
          child: DeskLink(
            'Open the payment it replaced',
            onTap: () => openProposal(context, lost),
          ),
        ),
      );
    }
  }
}
