const kWhatZafeIs = 'A multisig for Zcash.';
const kSharedControl = 'Payments go out only when enough signers approve.';
const kNoSingleKey = 'Each signer holds their own key.';
const kOthersSeeIt = 'Shown to the other signers';
const kFromALink =
    'Opened from a link. Join only if you expected this invite. You\'ll compare safety words with every signer first.';

const kGetBackIn = 'Get back into a vault';

String loseOneLoseAll(int signers) =>
    'If ${signers == 2 ? 'either' : 'anyone'} loses their device and backup, the money is lost for good.';

String waitingForSigners(int count) =>
    count == 1 ? 'Waiting for 1 signer.' : 'Waiting for $count signers.';

String whatLosingKeysMeans({required int threshold, required int signers}) {
  final spare = signers - threshold;
  return spare == 0
      ? 'Payments need every signer.'
      : 'Payments need $threshold of $signers signers. If more than $spare ${spare == 1 ? 'signer loses their key' : 'signers lose their keys'}, the funds can\'t be recovered.';
}
