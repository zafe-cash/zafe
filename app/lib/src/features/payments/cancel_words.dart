import '../../core/errors/zafe_error_copy.dart';
import '../../rust/api/error.dart' show ZafeEndpoint, ZafeError;
import '../../rust/api/vault_ops.dart' show CancelProblem, CancelResult;

const kCancelNotThrough = 'The cancel hasn\'t gone through';
const kSendNotThrough = 'The payment hasn\'t gone through';
const kMayBeOut = 'Checking whether it already went out';
const kMayBeOutWhy =
    'The payment or another cancel may have gone through first.';
const kCheckNow = 'Check now';
const kPickAnotherServer = 'Pick another server';
const kServerSaid = 'Server said';
const _kTriesAgain = 'Zafe keeps trying while the app is open.';
const _kMostOfWhatItSaid = 80;

class CancelFailure {
  const CancelFailure({
    this.mayBeOut = false,
    this.isAboutServer = true,
    this.why,
    this.serverSaid,
  });

  static CancelFailure? of(CancelResult result) => switch (result.problem) {
    null => null,
    CancelProblem.coinsMayBeSpent => CancelFailure(
      mayBeOut: true,
      serverSaid: _plain(result.networkSaid),
    ),
    CancelProblem.refused => CancelFailure(
      why: 'The Zcash server refused it. $_kTriesAgain',
      serverSaid: _plain(result.networkSaid),
    ),
    CancelProblem.noAnswer => const CancelFailure(
      why: 'No Zcash server has taken it yet. $_kTriesAgain',
    ),
  };

  factory CancelFailure.from(Object error) => CancelFailure(
    why: zafeErrorMessage(error, fallback: 'Couldn\'t reach the server.'),
    isAboutServer:
        error is ZafeError && error.endpoint == ZafeEndpoint.lightwalletd,
  );

  final bool mayBeOut;
  final bool isAboutServer;
  final String? why;
  final String? serverSaid;

  String get title => mayBeOut ? kMayBeOut : kCancelNotThrough;

  String body({
    required String day,
    required String others,
    required bool othersSeeIt,
  }) => mayBeOut
      ? kMayBeOutWhy
      : [
          ?why,
          if (day.isNotEmpty) 'The payment still goes out $day.',
          _wayOut(others, othersSeeIt: othersSeeIt),
        ].where((part) => part.isNotEmpty).join(' ');

  String _wayOut(String others, {required bool othersSeeIt}) {
    final ask = others.isEmpty
        ? ''
        : othersSeeIt
        ? 'ask $others to open Zafe: it sends the cancel too'
        : 'ask $others to cancel it';
    return switch ((isAboutServer, ask.isEmpty)) {
      (true, true) => 'Try another Zcash server.',
      (true, false) => 'Try another Zcash server, or $ask.',
      (false, true) => '',
      (false, false) => 'Try again, or $ask.',
    };
  }
}

String? _plain(String? said) {
  final text = (said ?? '')
      .replaceAll(RegExp(r'[^A-Za-z0-9_.:()-]+'), ' ')
      .trim();
  if (text.isEmpty) return null;
  return text.length > _kMostOfWhatItSaid
      ? text.substring(0, _kMostOfWhatItSaid)
      : text;
}
