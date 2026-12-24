import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors/zafe_error_copy.dart';
import '../core/storage/vault_summaries.dart';
import '../core/storage/zafe_secure_store.dart';
import '../rust/api/members.dart' as rust;
import '../rust/api/vault_ops.dart' show VaultSource;
import 'endpoints_provider.dart';
import 'proposals_provider.dart';
import 'vault_provider.dart';

class MemberChangesState {
  const MemberChangesState({
    this.changes = const [],
    this.late = const [],
    this.loaded = false,
    this.error,
  });
  final List<rust.MemberChangeInfo> changes;
  final List<rust.LateCoinsInfo> late;
  final bool loaded;
  final String? error;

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
    ref.watch(vaultProvider.select((v) => v.activeId));
    ref.listen(proposalsProvider.select((p) => p.refreshedAt), (_, _) {
      refreshSoon();
    });
    return const MemberChangesState();
  }

  void refreshSoon() {
    if (_running) {
      _again = true;
      return;
    }
    unawaited(refresh());
  }

  Future<void> refresh() async {
    final vault = ref.read(vaultProvider);
    final source = vault.source;
    if (source == null || vault.isLinked) return;
    if (_running) {
      _again = true;
      return _settled?.future;
    }
    _running = true;
    final settled = Completer<void>();
    _settled = settled;
    final asked = vault.activeId;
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
      if (ref.read(vaultProvider).activeId == asked) {
        state = MemberChangesState(changes: changes, late: late, loaded: true);
      }
    } catch (e) {
      debugPrint('member changes failed: ${describeError(e)}');
      if (ref.read(vaultProvider).activeId != asked) return;
      state = MemberChangesState(
        changes: state.changes,
        late: state.late,
        loaded: state.loaded,
        error: zafeErrorMessage(e, fallback: 'Couldn\'t reach the server.'),
      );
    } finally {
      _running = false;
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
  }) async {
    final proposed = await rust.proposeMemberChange(
      source: _source,
      lightwalletdUrl: _url,
      leaving: leaving,
      joining: joining,
      threshold: threshold,
    );
    if (proposed.invite case final invite?) {
      await ZafeSecureStore.instance.writeNote(_inviteKey(proposed.id), invite);
    }
    await _changed();
    return proposed;
  }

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
    await rust.confirmJoinerWords(
      source: _source,
      lightwalletdUrl: _url,
      changeId: changeId,
      joiner: joiner,
      words: words,
    );
    await _changed();
  }

  Future<void> dismiss(String changeId, String stranger) async {
    await rust.dismissFromRoom(
      source: _source,
      lightwalletdUrl: _url,
      changeId: changeId,
      stranger: stranger,
    );
    await _changed();
  }

  Future<void> saveNext(String changeId) async {
    final vault = _ref.read(vaultProvider);
    final id = vault.activeId!;
    final material = await rust.nextVaultMaterial(
      source: _source,
      lightwalletdUrl: _url,
      changeId: changeId,
    );
    await _ref.read(vaultProvider.notifier).replaceMaterial(id, material);
    await VaultSummaries.write(id, backedUp: false);
  }

  Future<void> ready(String changeId) async {
    await rust.readyForMemberChange(
      source: _source,
      lightwalletdUrl: _url,
      changeId: changeId,
      backedUpAt: BigInt.from(DateTime.now().millisecondsSinceEpoch ~/ 1000),
    );
    await _changed();
  }

  Future<void> approve(String changeId) async {
    await rust.approveMemberChange(
      source: _source,
      lightwalletdUrl: _url,
      changeId: changeId,
    );
    await _changed();
  }

  Future<void> takeBack(String changeId) async {
    await rust.takeBackMemberChange(
      source: _source,
      lightwalletdUrl: _url,
      changeId: changeId,
    );
    await _changed();
  }

  Future<String> callOff(String changeId) async {
    final payment = await rust.callOffMemberChange(
      source: _source,
      lightwalletdUrl: _url,
      changeId: changeId,
    );
    await _changed();
    return payment;
  }

  Future<bool> follow() async {
    final id = _ref.read(vaultProvider).activeId!;
    final next = await rust.followMemberChange(
      source: _source,
      lightwalletdUrl: _url,
    );
    if (next == null) return false;
    final me = _ref.read(vaultProvider).myKeyHex;
    final saved = _ref
        .read(memberChangesProvider)
        .changes
        .any(
          (c) => c.stage == rust.MemberChangeStage.done && c.ready.contains(me),
        );
    await _ref.read(vaultProvider.notifier).replaceMaterial(id, next);
    if (!saved) await VaultSummaries.write(id, backedUp: false);
    await _changed();
    unawaited(_ref.read(vaultProvider.notifier).sync());
    return true;
  }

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
    await rust.putMemberChangeAway(
      source: _source,
      lightwalletdUrl: _url,
      id: changeId,
    );
    await _changed();
  }

  Future<List<String>> combine() async {
    final payments = await rust.combineCoins(
      source: _source,
      lightwalletdUrl: _url,
    );
    await _changed();
    return payments;
  }

  Future<bool> backedUp() async {
    final id = _ref.read(vaultProvider).activeId;
    return id != null && (await VaultSummaries.read(id)).backedUp;
  }

  Future<List<String>> moveLate() async {
    final payments = await rust.moveLateCoins(
      source: _source,
      lightwalletdUrl: _url,
    );
    await _changed();
    return payments;
  }
}

typedef ChangePlan = ({String leaving, int joining, int threshold});

final changePreviewProvider = FutureProvider.autoDispose
    .family<rust.MemberChangePreview, ChangePlan>(
      (ref, plan) => ref
          .read(memberChangeActionsProvider)
          .preview(
            leaving: plan.leaving.isEmpty ? const [] : plan.leaving.split(','),
            joining: plan.joining,
            threshold: plan.threshold,
          ),
    );

final changeInviteProvider = FutureProvider.autoDispose.family<String?, String>(
  (ref, id) => ref.read(memberChangeActionsProvider).invite(id),
);

final memberChangeActionsProvider = Provider<MemberChangeActions>(
  MemberChangeActions.new,
);
