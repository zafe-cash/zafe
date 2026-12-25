import '../../core/formatting/joined.dart';
import '../../core/security/desktop_secrets.dart' show aDevice, thisDevice;
import '../../core/widgets/app_icon.dart';

const kUnapprovedTitle = 'Money left without approval in Zafe';
const kUnapprovedReceive = 'Don\'t receive here';
const kUnapprovedReceiveBody =
    '$kUnapprovedTitle. The same keys can move what arrives.';

typedef UnapprovedStep = ({String icon, String title, String body});

String callOthers(List<String> others) => others.isEmpty || others.length > 3
    ? 'Call the other signers'
    : 'Call ${joinAnd(others)}';

String get kUnapprovedOldKeys =>
    'It left before $thisDevice switched to the new signers. Keys from before the change can\'t move what is here now.';

UnapprovedStep checkWhenItLeft(List<String> others) => (
  icon: AppIcons.users,
  title: callOthers(others),
  body:
      'Ask when they switched. If it left after the vault moved, treat this vault as unsafe.',
);

String unapprovedMeaning({required int threshold, required int members}) =>
    threshold >= members
    ? 'It took every signer\'s key, yours too. The same keys can move the rest.'
    : 'It took $threshold of the $members signers\' keys. The same keys can move the rest.';

List<UnapprovedStep> unapprovedSteps({
  required List<String> others,
  required int threshold,
  required int members,
  required String? limitWait,
}) => [
  (
    icon: AppIcons.users,
    title: callOthers(others),
    body: 'Find out whose $aDevice or backup was used. It may be yours.',
  ),
  (
    icon: AppIcons.arrowDownCircle,
    title: kUnapprovedReceive,
    body: 'Tell whoever pays you to wait for a new address.',
  ),
  (
    icon: AppIcons.wallet,
    title: 'Move the rest',
    body: [
      'If $threshold of you agree, create a new vault on ${aDevice}s that weren\'t used, and pay the rest to it.',
      if (limitWait != null) 'Over the spending limit it waits $limitWait.',
    ].join(' '),
  ),
  if (threshold > 1)
    (
      icon: AppIcons.lock,
      title: 'Alone you can\'t move or lock it',
      body: 'Moving the rest takes $threshold of $members.',
    ),
];

String askOthersNow(List<String> others) => others.isEmpty
    ? 'No signer approved this in Zafe.'
    : others.length > 3
    ? 'Call the other signers now.'
    : 'Call ${joinAnd(others)} now.';

String unapprovedSummary({required String amount, required String when}) =>
    amount.isEmpty
    ? when.isEmpty
          ? ''
          : 'It left $when.'
    : when.isEmpty
    ? '$amount left.'
    : '$amount left $when.';
