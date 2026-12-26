import 'package:zafe/src/providers/relay_move_provider.dart';
import 'package:zafe/src/rust/api/relay_move.dart';

import 'fakes.dart';
import 'payments.dart';

String moveLinkTo(String vault, {String host = 'relay.dao.org'}) =>
    'https://zafe.cash/move-server#$host,$vault';

RelayMoveStatus moveStatus({
  String host = 'relay.dao.org',
  bool mine = true,
  bool isSwitched = false,
  List<String> arrived = const [me],
}) => RelayMoveStatus(
  relayUrl: 'https://$host',
  host: host,
  link: moveLinkTo(vaultId, host: host),
  moverHex: mine ? me : maya,
  mine: mine,
  arrived: arrived,
  needed: 2,
  members: 3,
  thisPhoneArrived: true,
  expired: false,
  cancelled: false,
  switched: isSwitched,
  movedElsewhere: false,
);

class FakeMoves extends RelayMoveNotifier {
  FakeMoves(this.calls, {this.status});
  final List<String> calls;
  final RelayMoveStatus? status;

  @override
  RelayMoveView build() => RelayMoveView(status: status);

  @override
  Future<void> refresh() async {}

  @override
  Future<void> cancel() async {
    calls.add('cancel');
    state = const RelayMoveView();
  }

  @override
  Future<RelayMoveStatus> follow(String link) async {
    calls.add('follow $link');
    throw offlineError;
  }
}
