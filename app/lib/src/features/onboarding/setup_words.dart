import 'package:flutter/widgets.dart';

import '../../core/security/desktop_secrets.dart' show thisDevice;

double artBehindWords(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(10) > 13 ? 0.12 : 1;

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

const kSetAside = 'Set aside';
const kKeepsTrying = 'It finishes by itself, even if you close Zafe.';

String get kSetAsideBody =>
    'Your key stays on $thisDevice. If the vault turns up, it shows here by '
    'itself.\n\nTell the others first: they may already have this vault, and '
    'payments may need you.';

typedef KeysWords = ({String title, String body});

KeysWords keysWaitWords({
  required List<String> missing,
  required List<String> wrong,
  required bool mayExist,
  required bool isGone,
  required bool isOffline,
}) {
  if (isGone) {
    return (
      title: 'This setup is no longer on the server',
      body: mayExist
          ? 'Call the others. If they have this vault, nobody should pay in: '
                'it hasn\'t reached $thisDevice. If they don\'t, start a new one '
                'together.'
          : 'Nobody has this vault. Start a new one together.',
    );
  }
  if (wrong.isNotEmpty) {
    final who = namesList(wrong);
    return (
      title: 'Wrong vault from $who',
      body: mayExist
          ? 'Call the others: nobody should pay in until every signer has the '
                'same vault. Zafe keeps trying.'
          : 'Nobody has this vault yet. Ask them to update Zafe, or start over '
                'without them.',
    );
  }
  if (isOffline) {
    return (
      title: 'Can\'t reach the server',
      body: mayExist
          ? 'The others may already have this vault. Zafe keeps trying.'
          : 'Zafe keeps trying.',
    );
  }
  return (
    title: 'Waiting for ${missing.isEmpty ? 'the others' : namesList(missing)}',
    body: mayExist
        ? 'Ask them to open Zafe. The others may already have this vault. '
              '$kKeepsTrying'
        : 'Ask them to open Zafe.',
  );
}

String namesList(List<String> names) => switch (names) {
  [final one] => one,
  [...final first, final last] => '${first.join(', ')} and $last',
  _ => '',
};
