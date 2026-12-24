import 'dart:typed_data';

import '../rust/api/members.dart' as rust;
import '../rust/api/vault_ops.dart';

typedef SeatNow = ({bool isIn, List<String> over});

Future<SeatNow> readSeat({
  required VaultSource source,
  required Uint8List seeds,
  required String invite,
  required String lightwalletdUrl,
}) async {
  if (await rust.seatInEffect(
    source: source,
    lightwalletdUrl: lightwalletdUrl,
  )) {
    return (isIn: true, over: const <String>[]);
  }
  final says = await rust.joinRoomSays(seeds: seeds, invite: invite.trim());
  return (isIn: says.isDone, over: says.over);
}

Future<Set<String>> readOldAddressPayments(
  VaultSource source,
  String lightwalletdUrl,
  List<ProposalInfo> items,
) async {
  final mayBeOld = items.any(
    (p) => switch (p.stage) {
      ProposalStage.open ||
      ProposalStage.waiting ||
      ProposalStage.approved ||
      ProposalStage.cancelling => true,
      _ => false,
    },
  );
  if (!mayBeOld) return const {};
  final ids = await rust.paymentsAtTheOldAddress(
    source: source,
    lightwalletdUrl: lightwalletdUrl,
  );
  return ids.toSet();
}
