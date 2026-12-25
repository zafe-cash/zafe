import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/errors/zafe_error_copy.dart';
import '../core/storage/my_name.dart';
import '../core/storage/zafe_paths.dart';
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

const _mostNameBytes = 64;

String nameThatFits(String name) {
  var runes = name.runes.toList();
  while (utf8.encode(String.fromCharCodes(runes)).length > _mostNameBytes) {
    runes = runes.sublist(0, runes.length - 1);
  }
  return String.fromCharCodes(runes).trim();
}

final _nameHeardBy = <String, int>{};

Future<void> sayMyName(
  String vaultId, {
  required Uint8List seeds,
  required String invite,
  required rust.JoinStep step,
}) async {
  final compared = step.peers.where((p) => p.words != null).length;
  final room = '$vaultId/$invite';
  if (compared == 0 || compared <= (_nameHeardBy[room] ?? 0)) return;
  try {
    final name = await MyName.pending(vaultId);
    if (name == null) return;
    _nameHeardBy[room] = await rust.sayMyName(
      seeds: seeds,
      invite: invite,
      stateDir: await (await ZafePaths.get()).stateDir(vaultId),
      name: nameThatFits(name),
    );
  } catch (e) {
    debugPrint('saying my name failed: ${describeError(e)}');
  }
}
