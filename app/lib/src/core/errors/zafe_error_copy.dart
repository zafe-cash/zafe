import '../../rust/api/error.dart';
import '../security/desktop_secrets.dart';
import '../storage/old_vault.dart';

const kFinishOnPhone = 'Open Zafe on your phone to finish the move.';

const kVaultJustChanged = 'The vault just changed. Try again.';

class UserFacingError implements Exception {
  const UserFacingError(this.message);
  final String message;

  @override
  String toString() => message;
}

bool needsBackup(Object? error) =>
    error is ZafeError && error.kind == ZafeErrorKind.backupFirst;

String get whyBackupFirst =>
    'Without a backup, losing $thisDevice can lose the vault\'s money for '
    'good. The address shows once you save one.';

const kBackUpOnPhone =
    'Save a backup in Zafe on your phone. The vault\'s '
    'address shows after that.';

bool isStillReading(Object? error) =>
    error is ZafeError && error.kind == ZafeErrorKind.stillReading;

const kCantTellYet =
    'Zafe hasn\'t read the newest blocks yet. If it doesn\'t catch up, pick another Zcash server.';

String readUpToBlock(int readTo, int height) =>
    'Read up to block $readTo of $height.';

String _stillReading(ReadProgress? reading) => [
  'Zafe is still reading the vault\'s history.',
  if (reading != null)
    readUpToBlock(reading.readToHeight, reading.serverHeight),
  'Try again in a moment, or pick another Zcash server.',
].join(' ');

String zafeErrorMessage(
  Object error, {
  String fallback = 'Something went wrong. Try again.',
}) {
  if (error is UserFacingError) return error.message;
  if (error is! ZafeError) return fallback;
  if (error.blockingPayment != null) {
    return 'An earlier payment to this address may still go out.';
  }
  return switch (error.kind) {
    ZafeErrorKind.network =>
      error.endpoint == ZafeEndpoint.none
          ? 'Network error. Check your connection and try again.'
          : 'Can\'t reach the ${_server(error.endpoint)}. Check your connection '
                'and try again.',
    ZafeErrorKind.notReady ||
    ZafeErrorKind.serverBusy => _sentence(error.message),
    ZafeErrorKind.inviteExpired =>
      'This invite expired. Ask the vault\'s creator to share it again.',
    ZafeErrorKind.timeout =>
      'Other signers haven\'t answered yet. Ask them to open Zafe, then try again.',
    ZafeErrorKind.verification =>
      'This payment failed the check on your device. Don\'t approve it. (${error.message})',
    ZafeErrorKind.invalidInput => _sentence(error.message),
    ZafeErrorKind.updateRequired =>
      'This needs a newer version of Zafe. Update the app, then try again.',
    ZafeErrorKind.relayOutdated =>
      'The server runs an older version of Zafe than this app. '
          'Ask whoever runs it to update it.',
    ZafeErrorKind.createTokenRefused =>
      'This server is private: it needs its create token. Ask whoever runs it.',
    ZafeErrorKind.relayStorageFull =>
      'The server\'s storage for this vault is full. Old messages expire after 30 days; if it keeps happening, ask the server\'s operator for more space.',
    ZafeErrorKind.relayLogFull =>
      'This vault\'s history is full on this server. Move the vault to a server with more room.',
    ZafeErrorKind.relayFull =>
      'This server is full. Ask whoever runs it to free up space.',
    ZafeErrorKind.relayRolledBack =>
      'The server lost part of this vault\'s history, so Zafe ignores it. A signer with the full history can restore it from the sync status on Home.',
    ZafeErrorKind.relayLostVault =>
      'The server no longer has this vault. A signer can restore it from the sync '
          'status on Home.',
    ZafeErrorKind.relayForked =>
      'The server shows a different history than $thisDevice saw, so Zafe ignores it. Check with the other signers first.',
    ZafeErrorKind.logCopyInvalid =>
      '$thisDeviceTitle\'s saved history is damaged. Get it again from the sync status on Home.',
    ZafeErrorKind.relayMembership =>
      'The server\'s signers or approval rule don\'t match this vault, so Zafe ignores it. Your funds are safe. Agree on a new server with the others.',
    ZafeErrorKind.relayOtherAddress =>
      'The server doesn\'t answer for this address. Check the address, or ask whoever runs the server.',
    ZafeErrorKind.tls =>
      'Couldn\'t connect securely to the ${_server(error.endpoint)}. '
          'Check its address in Settings.',
    ZafeErrorKind.networkTimeout =>
      'The ${_server(error.endpoint)} didn\'t answer in time. Try again.',
    ZafeErrorKind.serverBehind =>
      'The Zcash server is behind this wallet. Wait a moment, or pick another '
          'one in Settings.',
    ZafeErrorKind.stillReading => _stillReading(error.reading),
    ZafeErrorKind.wrongNetwork =>
      'The Zcash server is on another network. Pick another one in Settings.',
    ZafeErrorKind.torConnecting =>
      'Zafe is still connecting to Tor. Nothing was sent; try again in a moment.',
    ZafeErrorKind.torFailed =>
      'Tor couldn\'t connect, so nothing was sent. Try again, or turn off Tor in '
          'Settings.',
    ZafeErrorKind.vaultNotOnRelay =>
      'This vault isn\'t on this server. Ask the others which server the vault is on.',
    ZafeErrorKind.vaultMoved =>
      'The vault moved to ${_host(error.message)}. Move to continue.',
    ZafeErrorKind.moveInProgress =>
      'You\'re already moving this vault. Cancel that move first.',
    ZafeErrorKind.moveNotFound =>
      'No signer has moved to that server with this link. Ask for a new one.',
    ZafeErrorKind.moveExpired => 'This move expired. Ask for a new link.',
    ZafeErrorKind.moveStale =>
      'This link is from an earlier move. Ask for a new one.',
    ZafeErrorKind.twoMoves => 'Two moves found: ask your group.',
    ZafeErrorKind.moveCancelled => 'You left this move. Ask for a new link.',
    ZafeErrorKind.moveUnconfirmed =>
      'Can\'t reach ${_host(error.message)} to check the move, so nothing was sent. '
          'Try again, or cancel your move to stay on this server.',
    ZafeErrorKind.moveRecordUnreadable =>
      '$thisDeviceTitle\'s record of the server move is damaged, so nothing was sent. '
          'Restore the vault from its backup to go on.',
    ZafeErrorKind.wrongPassword => 'Wrong password',
    ZafeErrorKind.moveConflict =>
      'The new server\'s history doesn\'t match this one. Cancel the move and start a new one.',
    ZafeErrorKind.linkBadCode =>
      'That isn\'t a link code. Scan the one Zafe shows on your computer.',
    ZafeErrorKind.linkExpired =>
      'That code expired. Scan the new one on your computer.',
    ZafeErrorKind.linkOtherServer =>
      'The vault is on ${error.message}. Set that server on the computer, then scan again.',
    ZafeErrorKind.linkContested =>
      'More than one phone answered this code. Show a new one and scan again.',
    ZafeErrorKind.linkTaken =>
      'Another signer\'s phone already linked this computer. Show a new code.',
    ZafeErrorKind.linkBadMaterial =>
      'The link didn\'t check out, so nothing was saved. Show a new code and scan again.',
    ZafeErrorKind.tooManyReaders =>
      'Two computers are linked. Unlink one first.',
    ZafeErrorKind.unlinked => 'This computer was unlinked.',
    ZafeErrorKind.notLinkedHere =>
      'Not linked on this server. Open Zafe on your phone.',
    ZafeErrorKind.linkedVaultMoved =>
      'This vault moved servers. Open Zafe on your phone.',
    ZafeErrorKind.linkedVaultChanged => 'The vault has a new address.',
    ZafeErrorKind.linkedVaultPhoneFirst =>
      'This vault changed signers. $kFinishOnPhone',
    ZafeErrorKind.onYourPhone => 'Do this in Zafe on your phone.',
    ZafeErrorKind.notAvailableYet => 'This version of Zafe can\'t do this yet.',
    ZafeErrorKind.backupFirst => 'Back up your key first. $whyBackupFirst',
    ZafeErrorKind.offTheClock =>
      'The Zcash server\'s blocks don\'t match the time on $thisDevice. Pick '
          'another server in Settings, or wait a moment.',
    ZafeErrorKind.badChainData =>
      'The Zcash server sent payments that don\'t add up. Pick another one in '
          'Settings.',
    ZafeErrorKind.paymentRefused =>
      'This payment failed the check on $thisDevice. Don\'t approve it. (${error.message})',
    ZafeErrorKind.alreadyApproved => 'You already approved this.',
    ZafeErrorKind.notEnoughFunds =>
      'Not enough available for this payment and its fee.',
    ZafeErrorKind.paymentOver => _sentence(error.message),
    ZafeErrorKind.paymentsInTheWay =>
      'Something is in the way of this change. Clear it first.',
    ZafeErrorKind.tooManyProposals => _sentence(error.message),
    ZafeErrorKind.quoteChanged =>
      'This payment would go out differently than shown. Look again before sending.',
    ZafeErrorKind.serversDisagree =>
      'The two Zcash servers are at different blocks. Try another one.',
    ZafeErrorKind.wordsNotConfirmed =>
      'Compare the safety words with the new signer first.',
    ZafeErrorKind.stuckAmountChanged =>
      'More money is now at an old address than you were shown. Look again before approving.',
    ZafeErrorKind.policyChangePending =>
      'A change of the spending rules is on its way. Try again once it is in force.',
    ZafeErrorKind.proposeChangeAgain =>
      'The vault changed since this was proposed. Propose the change again.',
    ZafeErrorKind.oldBackup => kOldBackupMessage,
    ZafeErrorKind.oldInvite => kOldInviteMessage,
    ZafeErrorKind.coinsMayBeSpent =>
      'The Zcash server says its money may already be spent. The page changes once the network shows it.',
    ZafeErrorKind.sendRefused =>
      'The Zcash server refused it. Zafe keeps trying while the app is open. You can also pick another server in Settings.',
    ZafeErrorKind.diskFull => 'There isn\'t enough disk space on $thisDevice.',
    ZafeErrorKind.membersChanging ||
    ZafeErrorKind.movedToNewMembers ||
    ZafeErrorKind.memberChangeNotReady ||
    ZafeErrorKind.saveNextVaultFirst ||
    ZafeErrorKind.wordsDiffer ||
    ZafeErrorKind.tooFewOldKeys ||
    ZafeErrorKind.askAMemberForVault => _sentence(error.message),
    ZafeErrorKind.other => fallback,
  };
}

String _host(String url) => Uri.tryParse(url)?.authority ?? url;

String _server(ZafeEndpoint endpoint) => switch (endpoint) {
  ZafeEndpoint.relay => 'vault\'s server',
  ZafeEndpoint.lightwalletd => 'Zcash server',
  ZafeEndpoint.none => 'server',
};

String _sentence(String message) {
  final m = message.replaceFirst(RegExp(r'^membership is not ready: '), '');
  if (m.isEmpty) return m;
  final s = m[0].toUpperCase() + m.substring(1);
  return s.endsWith('.') ? s : '$s.';
}

String describeError(Object error) =>
    error is ZafeError ? '${error.kind.name}: ${error.message}' : '$error';
