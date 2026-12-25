import '../../core/config/network_config.dart';
import '../../core/formatting/chain_day.dart';
import '../../rust/api/payees.dart' as rust;

List<rust.PayeeCheck> payeeChecks(
  rust.PayeeBook? book,
  List<String> addresses,
) => book == null || addresses.isEmpty
    ? const []
    : rust.checkPayees(
        networkName: kZafeNetwork,
        book: book,
        addresses: addresses,
      );

String paidLine(int times, BigInt? lastSecs) {
  final day = lastSecs == null
      ? ''
      : dayOf(DateTime.fromMillisecondsSinceEpoch(lastSecs.toInt() * 1000));
  if (times == 1) return day.isEmpty ? 'Paid once' : 'Paid once, $day';
  return day.isEmpty ? 'Paid $times times' : 'Paid $times times, last $day';
}

const kLooksLikeAnother = 'Looks like another address';

String _capital(String text) =>
    text.isEmpty ? text : '${text[0].toUpperCase()}${text.substring(1)}';

class LookalikeWarning {
  const LookalikeWarning({
    required this.position,
    required this.title,
    required this.body,
    required this.knownLabel,
    required this.info,
    this.thisLabel = 'This payment',
  });

  final int position;
  final String title;
  final String body;
  final String knownLabel;
  final String thisLabel;
  final rust.LookalikeInfo info;
}

const kSuchAddresses = 'Thieves make such addresses.';

String askBeforeProposing() =>
    '$kSuchAddresses Call the payee and compare the underlined part.';

String askBeforeApproving(String? proposer) => proposer == null
    ? askBeforeProposing()
    : '$kSuchAddresses Don\'t approve until $proposer has checked it with the payee on a call.';

String askWhileItWaits({required bool canCancel}) => [
  kSuchAddresses,
  canCancel
      ? 'Check it with the payee on a call, and cancel if it\'s wrong.'
      : 'Check it with the payee on a call.',
].join(' ');

List<LookalikeWarning> lookalikeWarnings(
  List<rust.PayeeCheck> checks, {
  required String body,
  required String Function(String id) describe,
}) => [
  for (final (i, check) in checks.indexed)
    if (check.lookalike case final info?)
      _warning(
        i,
        info,
        body: body,
        describe: describe,
        isBatch: checks.length > 1,
      ),
];

LookalikeWarning _warning(
  int position,
  rust.LookalikeInfo info, {
  required String body,
  required String Function(String id) describe,
  required bool isBatch,
}) {
  final known = info.known;
  final beside = info.recipient;
  final (like, label) = switch (known?.standing) {
    rust.PayeeStanding.paid => (
      'an address paid before',
      paidLine(known!.times, known.lastPaidSecs),
    ),
    rust.PayeeStanding.ours => ('this vault\'s address', 'This vault'),
    rust.PayeeStanding.askedFor => (
      'an address in another payment',
      _capital(describe(known!.payment ?? '')),
    ),
    null => ('recipient ${beside! + 1}', 'Recipient ${beside + 1}'),
  };
  final who = isBatch ? 'Recipient ${position + 1} looks' : 'Looks';
  return LookalikeWarning(
    position: position,
    title: '$who like $like, but it\'s a different one',
    body: body,
    knownLabel: label,
    thisLabel: isBatch ? 'Recipient ${position + 1}' : 'This payment',
    info: info,
  );
}
