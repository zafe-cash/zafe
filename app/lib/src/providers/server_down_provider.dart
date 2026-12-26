import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/errors/sync_failure.dart';
import '../core/errors/zafe_error_copy.dart' show describeError;
import '../rust/api/vault.dart' as rust;
import 'endpoints_provider.dart';

const kServerDownFor = Duration(minutes: 30);

DateTime? fromMillis(String text) => switch (int.tryParse(text)) {
  final millis? => DateTime.fromMillisecondsSinceEpoch(millis),
  null => null,
};

String serverDownKey(String vaultId) => 'zafe_server_down_$vaultId';

DateTime? relayLastReached(String? vaultId) {
  if (vaultId == null) return null;
  try {
    return fromUnixSeconds(rust.vaultRelayStatus(vaultId: vaultId).lastReached);
  } catch (_) {
    return null;
  }
}

DateTime? relayUnreachableSince(String? vaultId) {
  if (vaultId == null) return null;
  try {
    return fromUnixSeconds(
      rust.vaultRelayStatus(vaultId: vaultId).unreachableSince,
    );
  } catch (_) {
    return null;
  }
}

Future<void> forgetServerDown(Iterable<String> vaultIds) async {
  final prefs = await SharedPreferences.getInstance();
  for (final id in vaultIds) {
    await prefs.remove(serverDownKey(id));
  }
}

@immutable
class ServerDown {
  const ServerDown({
    required this.since,
    required this.firstAnswer,
    required this.lastAnswer,
  });

  final DateTime since;
  final DateTime firstAnswer;
  final DateTime lastAnswer;

  bool get isTheServer => lastAnswer.difference(firstAnswer) >= kServerDownFor;
}

class ServerDownNotifier extends Notifier<Map<String, ServerDown>> {
  @override
  Map<String, ServerDown> build() => const {};

  Future<void> compareWithZcash(String vaultId, {DateTime? at}) async {
    if (relayUnreachableSince(vaultId) == null) return;
    try {
      await rust.chainTip(
        lightwalletdUrl: ref.read(endpointsProvider).lightwalletdUrl,
      );
    } catch (e) {
      debugPrint('the Zcash server fails too: ${describeError(e)}');
      return;
    }
    final since = relayUnreachableSince(vaultId);
    if (since == null) return;
    final now = at ?? DateTime.now();
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(serverDownKey(vaultId));
    final first = switch (saved) {
      [final from, final first]
          when from == '${since.millisecondsSinceEpoch}' =>
        fromMillis(first),
      _ => null,
    };
    final isKept =
        first != null && !first.isBefore(since) && !first.isAfter(now);
    if (!isKept) {
      await prefs.setStringList(serverDownKey(vaultId), [
        '${since.millisecondsSinceEpoch}',
        '${now.millisecondsSinceEpoch}',
      ]);
    }
    if (!ref.mounted) return;
    state = {
      ...state,
      vaultId: ServerDown(
        since: since,
        firstAnswer: isKept ? first : now,
        lastAnswer: now,
      ),
    };
  }
}

final serverDownProvider =
    NotifierProvider<ServerDownNotifier, Map<String, ServerDown>>(
      ServerDownNotifier.new,
    );

bool isTheServerDown(WidgetRef ref, SyncFailure? failure, String? vaultId) {
  final seen = ref.watch(serverDownProvider)[vaultId];
  return (failure?.isVaultServerAway ?? false) &&
      seen != null &&
      seen.isTheServer &&
      seen.since == relayUnreachableSince(vaultId);
}
