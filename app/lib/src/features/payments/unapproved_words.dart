import '../../core/formatting/joined.dart';

const kUnapprovedTitle = 'Money left without approval in Zafe';

String askOthersNow(List<String> others) => others.isEmpty
    ? 'No signer approved this in Zafe.'
    : others.length > 3
    ? 'Ask the other signers now.'
    : 'Ask ${joinAnd(others)} now.';

String unapprovedSummary({required String amount, required String when}) =>
    amount.isEmpty
    ? when.isEmpty
          ? ''
          : 'It left $when.'
    : when.isEmpty
    ? '$amount left.'
    : '$amount left $when.';
