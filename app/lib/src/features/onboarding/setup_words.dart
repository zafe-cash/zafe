const kWhatZafeIs = 'A multisig for Zcash.';
const kSharedControl = 'Payments go out only when enough signers approve.';
const kNoSingleKey = 'Each signer holds their own key.';
const kOthersSeeIt = 'Shown to the other signers';
const kFromALink =
    'Opened from a link. Join only if you expected this invite. You\'ll compare safety words with every signer first.';
const kOneDeviceLocks = 'One device lost without a backup locks the vault.';

String waitingForSigners(int count) =>
    count == 1 ? 'Waiting for 1 signer.' : 'Waiting for $count signers.';

String whatLosingKeysMeans({required int threshold, required int signers}) {
  final spare = signers - threshold;
  return spare == 0
      ? 'Payments need every signer. If any signer loses their key, the funds can\'t be recovered.'
      : 'Payments need $threshold of $signers signers. If more than $spare ${spare == 1 ? 'signer loses their key' : 'signers lose their keys'}, the funds can\'t be recovered.';
}
