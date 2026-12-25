import '../../core/formatting/joined.dart';
import '../../core/security/desktop_secrets.dart'
    show thisDevice, thisDeviceTitle;
import '../../core/widgets/app_icon.dart';

const kUnapprovedPage = 'Unapproved payment';
const _kSentWithoutApproval = 'sent without approval in Zafe';
const kUnapprovedLocked = 'A payment was $_kSentWithoutApproval';
const kUnapprovedTitleBelow = 'a payment was $_kSentWithoutApproval';

String unapprovedTitle(String amount) =>
    amount.isEmpty ? kUnapprovedLocked : '$amount was $_kSentWithoutApproval';

const kMoneyLeftPage = 'Money left';
const kMoneyLeft = 'Money left the vault';

String moneyLeftTitle(String amount) =>
    amount.isEmpty ? kMoneyLeft : '$amount left the vault';

String get kMoneyLeftUnjudged =>
    '$thisDeviceTitle can\'t read the vault\'s history right now, so it can\'t tell if this was approved, or if the vault moved to a new address.';
const kMoneyLeftReceiveBody =
    '$kMoneyLeft, and Zafe can\'t tell yet if that was approved.';

UnapprovedStep askWhetherApproved(List<String> others) => (
  icon: AppIcons.users,
  title: callOthers(others),
  body: 'Ask if they approved it, or if the signers changed.',
);

const kUnapprovedReceive = 'Don\'t receive here';
const kSeeWhatToDo = 'See what to do';
const kUnapprovedReceiveBody =
    'Money was $_kSentWithoutApproval. The same keys can move what arrives.';

typedef UnapprovedStep = ({String icon, String title, String body});

String callOthers(List<String> others) => others.isEmpty || others.length > 3
    ? 'Call the other signers'
    : 'Call ${joinAnd(others)}';

String get kUnapprovedOldKeys =>
    'It was sent before $thisDevice switched to the new signers. Keys from before the change can\'t move what is here now.';

UnapprovedStep checkWhenItLeft(List<String> others) => (
  icon: AppIcons.users,
  title: callOthers(others),
  body:
      'Ask when they switched. If it was sent after the vault moved, treat this vault as unsafe.',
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
    body: 'Find out whose device or backup was used. It may be yours.',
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
      'If $threshold of you agree, create a new vault on devices that weren\'t used, and pay the rest to it.',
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

String sentAround(String when) => when.isEmpty
    ? ''
    : when.startsWith('about')
    ? 'A${when.substring(1)}.'
    : 'On $when.';
