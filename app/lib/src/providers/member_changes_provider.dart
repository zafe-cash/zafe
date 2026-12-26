import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors/sync_failure.dart' show isServerBusy, kServerBusyTitle;
import '../core/errors/zafe_error_copy.dart';
import '../core/storage/next_backup.dart';
import '../core/storage/vault_summaries.dart';
import '../core/storage/zafe_secure_store.dart';
import '../core/formatting/chain_day.dart';
import '../notifications/notices.dart' show VaultFacts, waitingForBackup;
import '../notifications/seen.dart';
import '../notifications/vault_watch.dart' show reregisterPush;
import '../rust/api/members.dart' as rust;
import '../rust/api/vault_ops.dart' show ChangeDeclineResult, VaultSource;
import '../services/relaunch_guard.dart';
import 'endpoints_provider.dart';
import 'proposals_provider.dart';
import 'vault_provider.dart';

class MemberChangesState {
  const MemberChangesState({
    this.changes = const [],
    this.late = const [],
    this.loaded = false,
    this.error,
    this.isServerBusy = false,
    this.joinerNames = const {},
  });
  final Map<String, String> joinerNames;
  final List<rust.MemberChangeInfo> changes;
  final List<rust.LateCoinsInfo> late;
  final bool loaded;
  final String? error;
  final bool isServerBusy;

  List<rust.LateCoinsInfo> get lateHere =>
      changes.any((c) => c.stage == rust.MemberChangeStage.done)
      ? const []
      : late;

  rust.MemberChangeInfo? byId(String id) {
    for (final c in changes) {
      if (c.id == id) return c;
    }
    return null;
  }
}

class MemberChangesNotifier extends Notifier<MemberChangesState> {
  bool _running = false;
  bool _again = false;
  Completer<void>? _settled;

  @override
  MemberChangesState build() {
    ref.watch(vaultProvider.select((v) => v.vaultKey));
    return const MemberChangesState();
  }

  Future<void> recordInView() async {
    final vault = ref.read(vaultProvider);
    final id = vault.activeId;
    if (id == null || !state.loaded) return;
    final seen = state;
    final saved = await NextBackup.savedAmong(
      id,
      waitingForBackup(seen.changes),
    );
    if (!ref.mounted) return;
    markSeen(
      ref,
      id,
      VaultFacts(
        changes: seen.changes,
        savedBackups: saved,
        late: seen.late,
        clock: ChainClock.of(vault.balance),
        me: vault.myKeyHex,
        isLinked: vault.isLinked,
      ),
    );
  }

  void refreshSoon() {
    if (_running) {
      _again = true;
      return;
    }
    unawaited(refresh());
  }

  static Future<Map<String, String>> _namesOf(
    List<rust.MemberChangeInfo> changes,
    VaultSource source,
  ) async {
    final named = <String, String>{};
    for (final c in changes) {
      if (c.joiners.every((j) => j.member == null)) continue;
      try {
        final said = await rust.joinerNames(source: source, changeId: c.id);
        for (final n in said) {
          named[n.keyHex] = n.name;
        }
      } catch (e) {
        debugPrint('joiner names failed: ${describeError(e)}');
      }
    }
    return named;
  }

  Future<void> refresh() async {
    final vault = ref.read(vaultProvider);
    final source = vault.source;
    if (source == null) return;
    if (_running) {
      _again = true;
      return _settled?.future;
    }
    _running = true;
    final settled = Completer<void>();
    _settled = settled;
    bool isOver() => ref.read(vaultProvider).vaultKey != vault.vaultKey;
    final url = ref.read(endpointsProvider).lightwalletdUrl;
    try {
      final changes = await rust.memberChanges(
        source: source,
        lightwalletdUrl: url,
      );
      var late = state.late;
      try {
        late = await rust.lateCoins(source: source, lightwalletdUrl: url);
      } catch (e) {
        debugPrint('late coins failed: ${describeError(e)}');
      }
      final named = await _namesOf(changes, source);
      if (!isOver()) {
        state = MemberChangesState(
          changes: changes,
          late: late,
          loaded: true,
          joinerNames: named,
        );
        unawaited(recordInView());
      }
    } catch (e) {
      debugPrint('member changes failed: ${describeError(e)}');
      if (isOver()) return;
      state = MemberChangesState(
        changes: state.changes,
        late: state.late,
        loaded: state.loaded,
        joinerNames: state.joinerNames,
        isServerBusy: isServerBusy(e),
        error: isServerBusy(e)
            ? '$kServerBusyTitle. Zafe keeps trying.'
            : zafeErrorMessage(e, fallback: 'Couldn\'t reach the server.'),
      );
    } finally {
      _running = false;
      if (isOver()) _again = true;
      if (_again) {
        _again = false;
        await refresh();
      }
      settled.complete();
    }
  }
}

final memberChangesProvider =
    NotifierProvider<MemberChangesNotifier, MemberChangesState>(
      MemberChangesNotifier.new,
    );

String _pastKey(String vaultId) => 'zafe_vault_${vaultId}_changes';

class PastChange {
  const PastChange({required this.at, required this.text, this.seen = false});
  final DateTime at;
  final String text;
  final bool seen;

  Map<String, Object> toJson() => {
    'at': at.millisecondsSinceEpoch,
    'text': text,
    'seen': seen,
  };

  static PastChange? of(Object? j) => j is Map && j['at'] is int
      ? PastChange(
          at: DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
          text: (j['text'] as String?) ?? '',
          seen: (j['seen'] as bool?) ?? false,
        )
      : null;
}

class PastChangeStore {
  const PastChangeStore();

  Future<List<PastChange>> read(String vaultId) async {
    try {
      final raw = await ZafeSecureStore.instance.readNote(_pastKey(vaultId));
      if (raw == null) return const [];
      return [for (final j in jsonDecode(raw) as List) ?PastChange.of(j)];
    } catch (_) {
      return const [];
    }
  }

  Future<void> write(String vaultId, List<PastChange> changes) =>
      ZafeSecureStore.instance.writeNote(
        _pastKey(vaultId),
        jsonEncode([for (final c in changes) c.toJson()]),
      );
}

final pastChangeStoreProvider = Provider<PastChangeStore>(
  (ref) => const PastChangeStore(),
);

final pastChangesProvider = FutureProvider.autoDispose<List<PastChange>>((
  ref,
) async {
  final id = ref.watch(vaultProvider.select((v) => v.activeId));
  if (id == null) return const [];
  return ref.read(pastChangeStoreProvider).read(id);
});

String _inviteKey(String changeId) => 'zafe_change_${changeId}_invite';

class MemberChangeActions {
  MemberChangeActions(this._ref);
  final Ref _ref;

  VaultSource get _source => _ref.read(vaultProvider).source!;
  String get _url => _ref.read(endpointsProvider).lightwalletdUrl;

  Future<void> _changed() async {
    _ref.read(vaultProvider.notifier).markDirty();
    _ref.read(proposalsProvider.notifier).refreshSoon();
    await _ref.read(memberChangesProvider.notifier).refresh();
  }

  Future<rust.MemberChangeProposed> propose({
    required List<String> leaving,
    required int joining,
    required int threshold,
  }) => _ref.read(relaunchGuardProvider).hold(RelaunchWait.signers, () async {
    final proposed = await rust.proposeMemberChange(
      source: _source,
      lightwalletdUrl: _url,
      leaving: leaving,
      joining: joining,
      threshold: threshold,
    );
    final invite = proposed.invite;
    if (invite == null) {
      await _changed();
    } else {
      await ZafeSecureStore.instance.writeNote(_inviteKey(proposed.id), invite);
      unawaited(_changed());
    }
    return proposed;
  });

  Future<String?> invite(String changeId) async {
    final kept = await ZafeSecureStore.instance.readNote(_inviteKey(changeId));
    if (kept != null) return kept;
    return rust.memberChangeInvite(
      source: _source,
      lightwalletdUrl: _url,
      changeId: changeId,
    );
  }

  Future<void> confirmWords(
    String changeId,
    String joiner,
    String words,
  ) async {
    await _ref
        .read(relaunchGuardProvider)
        .hold(
          RelaunchWait.signers,
          () => rust.confirmJoinerWords(
            source: _source,
            lightwalletdUrl: _url,
            changeId: changeId,
            joiner: joiner,
            words: words,
          ),
        );
    await _changed();
  }

  Future<void> dismiss(String changeId, String stranger) async {
    await _ref
        .read(relaunchGuardProvider)
        .hold(
          RelaunchWait.signers,
          () => rust.dismissFromRoom(
            source: _source,
            lightwalletdUrl: _url,
            changeId: changeId,
            stranger: stranger,
          ),
        );
    await _changed();
  }

  Future<bool> _replaceKeys(
    Future<Uint8List?> Function() next, {
    bool keepsBackup = false,
  }) async {
    final id = _ref.read(vaultProvider).activeId!;
    for (var tries = 0; tries < 3; tries++) {
      final before = _ref.read(vaultProvider);
      if (before.activeId != id) break;
      final material = await next();
      if (material == null) return false;
      if (!keepsBackup) await VaultSummaries.write(id, backedUp: false);
      if (await _ref
          .read(vaultProvider.notifier)
          .replaceMaterial(id, material, madeFrom: before.material)) {
        return true;
      }
    }
    throw const UserFacingError(kVaultJustChanged);
  }

  Future<void> saveNext(String changeId) => _ref
      .read(relaunchGuardProvider)
      .hold(
        RelaunchWait.signers,
        () => _replaceKeys(
          () => rust.nextVaultMaterial(
            source: _source,
            lightwalletdUrl: _url,
            changeId: changeId,
          ),
        ),
      );

  Future<void> ready(String changeId) async {
    await _ref
        .read(relaunchGuardProvider)
        .hold(
          RelaunchWait.signers,
          () => rust.readyForMemberChange(
            source: _source,
            lightwalletdUrl: _url,
            changeId: changeId,
            backedUpAt: BigInt.from(
              DateTime.now().millisecondsSinceEpoch ~/ 1000,
            ),
          ),
        );
    await _changed();
  }

  Future<void> approve(String changeId, {required BigInt stuckSeen}) async {
    await _ref
        .read(relaunchGuardProvider)
        .hold(
          RelaunchWait.signers,
          () => rust.approveMemberChangeSeeing(
            source: _source,
            lightwalletdUrl: _url,
            changeId: changeId,
            stuckAtOldZat: stuckSeen,
          ),
        );
    await _changed();
  }

  Future<bool> decline(String changeId) async {
    final answer = await rust.declineMemberChange(
      source: _source,
      lightwalletdUrl: _url,
      changeId: changeId,
    );
    await _changed();
    return answer == ChangeDeclineResult.declined;
  }

  Future<void> takeBack(String changeId) async {
    await _ref
        .read(relaunchGuardProvider)
        .hold(
          RelaunchWait.signers,
          () => rust.takeBackMemberChange(
            source: _source,
            lightwalletdUrl: _url,
            changeId: changeId,
          ),
        );
    await _changed();
  }

  Future<String> callOff(String changeId) async {
    final payment = await _ref
        .read(relaunchGuardProvider)
        .hold(
          RelaunchWait.signers,
          () => rust.callOffMemberChange(
            source: _source,
            lightwalletdUrl: _url,
            changeId: changeId,
          ),
        );
    await _changed();
    return payment;
  }

  Future<void> seenSwitch() async {
    final id = _ref.read(vaultProvider).activeId;
    if (id == null) return;
    final store = _ref.read(pastChangeStoreProvider);
    await store.write(id, [
      for (final c in await store.read(id))
        PastChange(at: c.at, text: c.text, seen: true),
    ]);
    _ref.invalidate(pastChangesProvider);
  }

  Future<bool> follow({String summary = ''}) =>
      _ref.read(relaunchGuardProvider).hold(RelaunchWait.signers, () async {
        final id = _ref.read(vaultProvider).activeId!;
        final me = _ref.read(vaultProvider).myKeyHex;
        final saved = _ref
            .read(memberChangesProvider)
            .changes
            .any(
              (c) =>
                  c.stage == rust.MemberChangeStage.done &&
                  c.ready.contains(me),
            );
        final isFollowed = await _replaceKeys(
          () => rust.followMemberChange(source: _source, lightwalletdUrl: _url),
          keepsBackup: saved,
        );
        if (!isFollowed) return false;
        unawaited(reregisterPush());
        final store = _ref.read(pastChangeStoreProvider);
        await store.write(id, [
          PastChange(at: DateTime.now(), text: summary),
          ...await store.read(id),
        ]);
        _ref.invalidate(pastChangesProvider);
        await _changed();
        unawaited(_ref.read(vaultProvider.notifier).sync());
        return true;
      });

  Future<rust.MemberChangePreview> preview({
    required List<String> leaving,
    required int joining,
    required int threshold,
  }) => rust.previewMemberChange(
    source: _source,
    lightwalletdUrl: _url,
    leaving: leaving,
    joining: joining,
    threshold: threshold,
  );

  Future<void> putAway(String changeId) async {
    await _ref
        .read(relaunchGuardProvider)
        .hold(
          RelaunchWait.signers,
          () => rust.putMemberChangeAway(
            source: _source,
            lightwalletdUrl: _url,
            id: changeId,
          ),
        );
    await _changed();
  }

  Future<List<String>> combine() async {
    final payments = await _ref
        .read(relaunchGuardProvider)
        .hold(
          RelaunchWait.signers,
          () => rust.combineCoins(source: _source, lightwalletdUrl: _url),
        );
    await _changed();
    return payments;
  }

  Future<bool> backedUp(String changeId) async {
    final id = _ref.read(vaultProvider).activeId;
    if (id == null || !(await VaultSummaries.read(id)).backedUp) return false;
    await NextBackup.markSaved(changeId);
    return true;
  }

  Future<bool> hasNextBackup(String changeId) async {
    final id = _ref.read(vaultProvider).activeId;
    return id != null && await NextBackup.isSaved(id, changeId);
  }

  Future<List<String>> moveLate() async {
    final payments = await _ref
        .read(relaunchGuardProvider)
        .hold(
          RelaunchWait.signers,
          () => rust.moveLateCoins(source: _source, lightwalletdUrl: _url),
        );
    await _changed();
    return payments;
  }
}

typedef ChangePlan = ({String leaving, int joining, int threshold});

final changePreviewProvider = FutureProvider.autoDispose
    .family<rust.MemberChangePreview, ChangePlan>((ref, plan) {
      ref.watch(vaultProvider.select((v) => v.vaultKey));
      return ref
          .read(memberChangeActionsProvider)
          .preview(
            leaving: plan.leaving.isEmpty ? const [] : plan.leaving.split(','),
            joining: plan.joining,
            threshold: plan.threshold,
          );
    });

final changeInviteProvider = FutureProvider.autoDispose.family<String?, String>(
  (ref, id) => ref.read(memberChangeActionsProvider).invite(id),
);

final nextBackupProvider = FutureProvider.autoDispose.family<bool, String>(
  (ref, id) => ref.read(memberChangeActionsProvider).hasNextBackup(id),
);

final memberChangeActionsProvider = Provider<MemberChangeActions>(
  MemberChangeActions.new,
);
