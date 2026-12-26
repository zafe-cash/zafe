library;

import '../../rust/api/error.dart';
import '../security/desktop_secrets.dart';
import 'zafe_error_copy.dart' show readUpToBlock;

const kReadingHistory = 'Reading history';
const kServerBusyTitle = 'The server is busy';
const kServerBusyBody =
    'What you see may be a few minutes old. Zafe keeps trying.';

bool isServerBusy(Object? error) =>
    error is ZafeError && error.kind == ZafeErrorKind.serverBusy;

enum SyncFailureKind {
  offline,
  lightwalletdUnreachable,
  relayUnreachable,

  tls,

  timeout,

  serverBehind,

  stillReading,

  badChainData,

  wrongNetwork,

  notAvailableYet,

  updateRequired,

  relayOutdated,

  serverBusy,

  relayRolledBack,

  relayLostVault,

  relayForked,

  logCopyInvalid,

  relayMembership,

  relayOtherAddress,

  torConnecting,

  torFailed,
  other,
}

enum SyncEndpoint { relay, lightwalletd }

class SyncFailure {
  const SyncFailure({
    required this.kind,
    this.endpoint,
    this.detail = '',
    this.reading,
  });

  final SyncFailureKind kind;

  final SyncEndpoint? endpoint;

  final String detail;

  final ReadProgress? reading;

  String get statusLabel => switch (kind) {
    SyncFailureKind.offline => 'Offline',
    SyncFailureKind.lightwalletdUnreachable => 'Can\'t reach Zcash server',
    SyncFailureKind.relayUnreachable => 'Can\'t reach server',
    SyncFailureKind.tls => 'Connection not secure',
    SyncFailureKind.timeout => 'Server not responding',
    SyncFailureKind.serverBehind => 'Server too far behind',
    SyncFailureKind.stillReading => kReadingHistory,
    SyncFailureKind.badChainData => 'Check server',
    SyncFailureKind.wrongNetwork => 'Wrong network',
    SyncFailureKind.notAvailableYet => 'Not available yet',
    SyncFailureKind.updateRequired => 'Update needed',
    SyncFailureKind.relayOutdated => 'Server outdated',
    SyncFailureKind.serverBusy => 'Server busy',
    SyncFailureKind.relayRolledBack => 'Server lost data',
    SyncFailureKind.relayLostVault => 'Server lost the vault',
    SyncFailureKind.relayForked => 'Server not trusted',
    SyncFailureKind.logCopyInvalid => 'History damaged',
    SyncFailureKind.relayMembership => 'Server not trusted',
    SyncFailureKind.relayOtherAddress => 'Wrong server address',
    SyncFailureKind.torConnecting => 'Connecting to Tor...',
    SyncFailureKind.torFailed => 'Tor couldn\'t connect',
    SyncFailureKind.other => 'Sync failed',
  };

  bool get isTransient =>
      kind == SyncFailureKind.torConnecting ||
      kind == SyncFailureKind.serverBusy ||
      kind == SyncFailureKind.stillReading;

  String get title => switch (kind) {
    SyncFailureKind.offline => 'You seem to be offline',
    SyncFailureKind.lightwalletdUnreachable => 'Can\'t reach the Zcash server',
    SyncFailureKind.relayUnreachable => 'Can\'t reach the server',
    SyncFailureKind.tls => 'Secure connection failed',
    SyncFailureKind.timeout =>
      endpoint == SyncEndpoint.lightwalletd
          ? 'The Zcash server isn\'t responding'
          : 'The server isn\'t responding',
    SyncFailureKind.serverBehind => 'The Zcash server is behind',
    SyncFailureKind.stillReading => 'Reading the vault\'s history',
    SyncFailureKind.badChainData => 'The Zcash server may be wrong',
    SyncFailureKind.wrongNetwork => 'The Zcash server is on another network',
    SyncFailureKind.notAvailableYet => 'Not available yet',
    SyncFailureKind.updateRequired => 'Update Zafe',
    SyncFailureKind.relayOutdated => 'The server needs an update',
    SyncFailureKind.serverBusy => kServerBusyTitle,
    SyncFailureKind.relayRolledBack => 'The server lost part of the vault',
    SyncFailureKind.relayLostVault => 'The server lost the vault',
    SyncFailureKind.relayForked => 'The server shows another history',
    SyncFailureKind.logCopyInvalid =>
      '$thisDeviceTitle\'s saved history is damaged',
    SyncFailureKind.relayMembership => 'The server lists other signers',
    SyncFailureKind.relayOtherAddress =>
      'The server doesn\'t answer for this address',
    SyncFailureKind.torConnecting => 'Connecting to Tor',
    SyncFailureKind.torFailed => 'Tor couldn\'t connect',
    SyncFailureKind.other => 'Sync failed',
  };

  String get explanation => switch (kind) {
    SyncFailureKind.offline =>
      'Neither the Zcash server nor the vault\'s server answers. Check $thisDevice\'s '
          'internet connection. Zafe keeps trying.',
    SyncFailureKind.lightwalletdUnreachable =>
      'Your funds are safe. Paying and approving wait until the Zcash server answers. If it lasts, pick another in Settings.',
    SyncFailureKind.relayUnreachable => _checkConnection,
    SyncFailureKind.tls =>
      isVaultServerAway
          ? 'Check your connection. Zafe won\'t use a server it can\'t verify. Your funds are safe.'
          : 'Your funds are safe. Zafe won\'t use a server it can\'t verify. Check its address in Settings.',
    SyncFailureKind.timeout when isVaultServerAway => _checkConnection,
    SyncFailureKind.timeout =>
      'Your funds are safe. The server is too slow to answer, and Zafe keeps trying.',
    SyncFailureKind.serverBehind =>
      'Your funds are safe. The Zcash server is behind this wallet. Wait, or pick another server in Settings.',
    SyncFailureKind.stillReading => [
      if (reading case final reading?)
        readUpToBlock(reading.readToHeight, reading.serverHeight),
      'Zafe keeps reading. If it lasts, pick another Zcash server.',
    ].join(' '),
    SyncFailureKind.badChainData =>
      'Your funds are safe. The history it shows doesn\'t add up, so Zafe won\'t use it. Pick another Zcash server.',
    SyncFailureKind.wrongNetwork =>
      'The Zcash server serves a different network than this vault. Pick a server '
          'for the right network in Settings.',
    SyncFailureKind.notAvailableYet =>
      'This version of Zafe can\'t show the vault\'s balance and payments yet.',
    SyncFailureKind.updateRequired =>
      'The server or another signer uses a newer version of Zafe. Update the app.',
    SyncFailureKind.relayOutdated =>
      'The server runs an older version of Zafe than this app. Ask whoever runs it '
          'to update it.',
    SyncFailureKind.serverBusy => kServerBusyBody,
    SyncFailureKind.relayRolledBack =>
      'The server lost part of the vault\'s history, so Zafe ignores it. A signer with the full history can restore it.',
    SyncFailureKind.relayLostVault =>
      'The server lost this vault. Your funds are safe: any signer can restore it from their device.',
    SyncFailureKind.relayForked =>
      'The server shows a different history than $thisDevice saw, so Zafe won\'t use it. Check with the other signers. If they agree the server is right, you can follow it.',
    SyncFailureKind.logCopyInvalid =>
      'Your funds are safe. Get the history again from the server: Zafe checks it against what $thisDevice and the other signers last saw.',
    SyncFailureKind.relayMembership =>
      'The server\'s signers or approval rule don\'t match this vault, so Zafe won\'t use it. Your funds are safe. Agree on a new server with the other signers.',
    SyncFailureKind.relayOtherAddress =>
      'Check the vault\'s server address with whoever runs the server. If it has a new one, move the vault there. Your funds are safe.',
    SyncFailureKind.torConnecting =>
      'Connecting to Tor. Nothing is sent until it connects.',
    SyncFailureKind.torFailed =>
      'Tor couldn\'t connect, so nothing is sent. Try again, or turn off Tor in Settings.',
    SyncFailureKind.other =>
      'Something went wrong while updating the vault. Zafe keeps trying.',
  };

  static String get _canStillCancel =>
      isDesktopPlatform ? '' : ' A waiting payment can still be cancelled.';

  static String get _checkConnection =>
      'Check your connection. Payments can\'t be approved until the server '
      'answers.$_canStillCancel Your funds are safe.';

  static String get duringMove =>
      'Payments can\'t be approved until the server is back or the vault moves '
      'to another.$_canStillCancel Your funds are safe.';

  String askAnotherSigner({required bool canMove}) => [
    kind == SyncFailureKind.tls
        ? 'The Zcash server answers, but the vault\'s can\'t be verified.'
        : 'The Zcash server answers, but the vault\'s doesn\'t.',
    canMove
        ? 'Ask another signer if theirs works. If not, the vault can move to '
              'another server.'
        : 'Ask a signer if theirs works.',
    if (canMove) _canStillCancel.trim(),
    'Your funds are safe.',
  ].where((line) => line.isNotEmpty).join(' ');

  bool get needsAnotherZcashServer =>
      endpoint == SyncEndpoint.lightwalletd &&
      switch (kind) {
        SyncFailureKind.lightwalletdUnreachable ||
        SyncFailureKind.timeout ||
        SyncFailureKind.tls ||
        SyncFailureKind.serverBehind ||
        SyncFailureKind.badChainData ||
        SyncFailureKind.wrongNetwork => true,
        _ => false,
      };

  bool get canRestoreRelay =>
      kind == SyncFailureKind.relayRolledBack ||
      kind == SyncFailureKind.relayLostVault;

  bool get canReloadHistory => kind == SyncFailureKind.logCopyInvalid;

  bool get canFollowRelay => kind == SyncFailureKind.relayForked;

  bool get isVaultServerAway => switch (kind) {
    SyncFailureKind.relayUnreachable => true,
    SyncFailureKind.timeout ||
    SyncFailureKind.tls => endpoint == SyncEndpoint.relay,
    _ => false,
  };

  bool get isZcashServerAway => switch (kind) {
    SyncFailureKind.lightwalletdUnreachable => true,
    SyncFailureKind.timeout ||
    SyncFailureKind.tls => endpoint == SyncEndpoint.lightwalletd,
    _ => false,
  };

  bool get isNamed => needsAnotherZcashServer || isVaultServerAway;

  bool get canMoveRelay => switch (kind) {
    SyncFailureKind.relayRolledBack ||
    SyncFailureKind.relayLostVault ||
    SyncFailureKind.relayForked ||
    SyncFailureKind.relayMembership ||
    SyncFailureKind.relayOtherAddress ||
    SyncFailureKind.relayOutdated => true,
    _ => false,
  };

  bool get suggestsSettings => switch (kind) {
    SyncFailureKind.lightwalletdUnreachable ||
    SyncFailureKind.relayUnreachable ||
    SyncFailureKind.tls ||
    SyncFailureKind.serverBehind ||
    SyncFailureKind.stillReading ||
    SyncFailureKind.badChainData ||
    SyncFailureKind.wrongNetwork ||
    SyncFailureKind.relayMembership ||
    SyncFailureKind.torFailed => true,
    _ => false,
  };
}

SyncEndpoint? _endpoint(ZafeEndpoint e) => switch (e) {
  ZafeEndpoint.relay => SyncEndpoint.relay,
  ZafeEndpoint.lightwalletd => SyncEndpoint.lightwalletd,
  ZafeEndpoint.none => null,
};

SyncFailure classifySyncFailure(Object error, {SyncEndpoint? fallback}) {
  if (error is! ZafeError) {
    return SyncFailure(
      kind: SyncFailureKind.other,
      endpoint: fallback,
      detail: '$error',
    );
  }
  final endpoint = _endpoint(error.endpoint) ?? fallback;
  final kind = switch (error.kind) {
    ZafeErrorKind.network => switch (endpoint) {
      SyncEndpoint.relay => SyncFailureKind.relayUnreachable,
      SyncEndpoint.lightwalletd => SyncFailureKind.lightwalletdUnreachable,
      null => SyncFailureKind.offline,
    },
    ZafeErrorKind.tls => SyncFailureKind.tls,
    ZafeErrorKind.networkTimeout => SyncFailureKind.timeout,
    ZafeErrorKind.serverBehind => SyncFailureKind.serverBehind,
    ZafeErrorKind.stillReading => SyncFailureKind.stillReading,
    ZafeErrorKind.badChainData => SyncFailureKind.badChainData,
    ZafeErrorKind.wrongNetwork => SyncFailureKind.wrongNetwork,
    ZafeErrorKind.notAvailableYet => SyncFailureKind.notAvailableYet,
    ZafeErrorKind.updateRequired => SyncFailureKind.updateRequired,
    ZafeErrorKind.relayOutdated => SyncFailureKind.relayOutdated,
    ZafeErrorKind.serverBusy => SyncFailureKind.serverBusy,
    ZafeErrorKind.relayRolledBack => SyncFailureKind.relayRolledBack,
    ZafeErrorKind.relayLostVault => SyncFailureKind.relayLostVault,
    ZafeErrorKind.relayForked => SyncFailureKind.relayForked,
    ZafeErrorKind.logCopyInvalid => SyncFailureKind.logCopyInvalid,
    ZafeErrorKind.relayMembership => SyncFailureKind.relayMembership,
    ZafeErrorKind.relayOtherAddress => SyncFailureKind.relayOtherAddress,
    ZafeErrorKind.torConnecting => SyncFailureKind.torConnecting,
    ZafeErrorKind.torFailed => SyncFailureKind.torFailed,
    _ => SyncFailureKind.other,
  };
  final keepsEndpoint = switch (kind) {
    SyncFailureKind.offline ||
    SyncFailureKind.notAvailableYet ||
    SyncFailureKind.updateRequired ||
    SyncFailureKind.torConnecting ||
    SyncFailureKind.torFailed => false,
    _ => true,
  };
  return SyncFailure(
    kind: kind,
    endpoint: keepsEndpoint ? endpoint : null,
    detail: error.message,
    reading: error.reading,
  );
}

SyncFailure? homeSyncFailure({Object? syncError, Object? relayError}) {
  final sync = syncError == null
      ? null
      : classifySyncFailure(syncError, fallback: SyncEndpoint.lightwalletd);
  final relay = relayError == null
      ? null
      : classifySyncFailure(relayError, fallback: SyncEndpoint.relay);
  for (final kind in const [
    SyncFailureKind.torFailed,
    SyncFailureKind.torConnecting,
  ]) {
    if (sync?.kind == kind) return sync;
    if (relay?.kind == kind) return relay;
  }
  if ((sync?.isZcashServerAway ?? false) &&
      (relay?.isVaultServerAway ?? false)) {
    return SyncFailure(
      kind: SyncFailureKind.offline,
      detail: '${sync!.detail}\n${relay!.detail}',
    );
  }
  if (sync?.kind == SyncFailureKind.notAvailableYet) return relay ?? sync;
  return sync ?? relay;
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String formatLastSuccess(DateTime? at, {DateTime? now}) {
  if (at == null) return 'Not yet';
  final ago = (now ?? DateTime.now()).difference(at);
  if (ago.inMinutes < 1) return 'Just now';
  if (ago.inHours < 1) return '${ago.inMinutes} min ago';
  if (ago.inHours < 24) return '${ago.inHours} h ago';
  final hh = at.hour.toString().padLeft(2, '0');
  final mm = at.minute.toString().padLeft(2, '0');
  return '${_months[at.month - 1]} ${at.day}, $hh:$mm';
}

String formatSince(DateTime at, {DateTime? now}) {
  final today = now ?? DateTime.now();
  if (at.year == today.year && at.month == today.month && at.day == today.day) {
    final hh = at.hour.toString().padLeft(2, '0');
    final mm = at.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }
  return '${_months[at.month - 1]} ${at.day}';
}

DateTime? fromUnixSeconds(BigInt? secs) => secs == null
    ? null
    : DateTime.fromMillisecondsSinceEpoch(secs.toInt() * 1000);

const reloadHistoryLabel = 'Get history again';

String get backUpNeedsHistory =>
    '$thisDeviceTitle\'s saved history is damaged. Get it again first.';

bool isHistoryDamaged(Object? error) =>
    error is ZafeError && error.kind == ZafeErrorKind.logCopyInvalid;

String get reloadHistoryDone =>
    '$thisDeviceTitle has the vault\'s history again.';

bool showsOtherHistory(Object error) =>
    error is ZafeError &&
    (error.kind == ZafeErrorKind.relayForked ||
        error.kind == ZafeErrorKind.relayRolledBack);

const relinkForHistory =
    'The server shows a different history than this computer or a signer saw. Unlink this computer, then link it again.';

const followRelayTitle = 'Follow the server\'s history?';

String get followRelayWarning =>
    '$thisDeviceTitle replaces its saved history with the server\'s. Anything only $thisDevice saw is lost. Your keys and funds are not touched. Do it only once the other signers confirm the server is right.';

String followRelayDone(int dropped) => dropped == 0
    ? '$thisDeviceTitle now follows the server.'
    : '$thisDeviceTitle now follows the server. $dropped entries only it had were dropped.';
