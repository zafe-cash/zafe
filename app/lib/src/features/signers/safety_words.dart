import '../../core/security/desktop_secrets.dart' show thisDevice;

const kReadOutAndMatch = 'We read them out. They match.';
const kComparedAndMatch = 'I compared them. They match.';
const kWordsConfirmed = 'You confirmed these words';
String kWordsDiffer(String who) => 'The words with $who didn\'t match';
const kCompareAgain = 'Compare again';
const kDontMatch = 'They don\'t match';
const kNotInThatChat = 'Don\'t send them in the chat the invite came through.';

String everyoneOf(int members) =>
    members == 2 ? 'Both of you' : 'All $members of you';

String kAllReadAndMatch(int members) => members == 2
    ? 'We both read them. They match.'
    : 'All $members of us read them. They match.';

String readTogether(int members) =>
    '${everyoneOf(members)} read them out, on a call or in person. $kSomeoneMissing';

const kWhoseCode = 'Whose code is this?';
const kWhoIsEachCode =
    'Ask each person for the code on their screen. A stranger with the invite would be one of these.';

const kDifferTitle = 'Different words?';
const kDifferSetup =
    'Someone else may be in this setup. Tell the others on a call and start over. Send the next invite another way, not in the same chat. No money is at risk yet.';

const kWhoInvited = 'the person who sent you the invite';
const kReadOnACall = 'Read these out on a call with everyone.';
const kSomeoneMissing = 'Someone missing? Call them first.';
const kDifferJoining =
    'Someone else may be in between. Call $kWhoInvited and ask for a new one sent another way.';

String get kLeavingRemoves => 'This removes the vault from $thisDevice.';
