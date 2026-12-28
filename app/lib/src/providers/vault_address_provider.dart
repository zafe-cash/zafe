import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api/vault_ops.dart' as rust;
import '../core/storage/vault_summaries.dart';
import 'endpoints_provider.dart';
import 'link_problem_provider.dart';
import 'proposals_provider.dart';
import 'vault_provider.dart';

final savedHereProvider = Provider<Future<bool> Function(String vaultId)>(
  (_) =>
      (id) async => (await VaultSummaries.read(id)).backedUp,
);

class VaultAddressNotifier extends Notifier<AsyncValue<String?>> {
  Uint8List? _shownFor;
  rust.VaultSource? _asking;
  bool _again = false;

  @override
  AsyncValue<String?> build() {
    ref.watch(vaultProvider.select((v) => v.material ?? v.view));
    final me = ref.watch(vaultProvider.select((v) => v.myKeyHex));
    ref.watch(
      proposalsProvider.select(
        (p) => (p.refreshedAt, p.error, p.backedUp.contains(me)),
      ),
    );
    final problem = ref.watch(linkProblemProvider);
    ref.watch(endpointsProvider.select((e) => e.lightwalletdUrl));
    final source = ref.read(vaultProvider).source;
    if (source == null) {
      _shownFor = null;
      _asking = null;
      return const AsyncData(null);
    }
    if (problem != null) {
      _shownFor = null;
      _asking = null;
      return AsyncError(problem, StackTrace.empty);
    }
    final isSame = listEquals(_shownFor, source.bytes);
    _shownFor = source.bytes;
    if (isSame && _asking != null) {
      _again = true;
    } else {
      unawaited(_ask(source));
    }
    return isSame ? stateOrNull ?? const AsyncLoading() : const AsyncLoading();
  }

  void backupSaved() {
    final source = ref.read(vaultProvider).source;
    if (source == null || !state.hasError) return;
    state = const AsyncLoading();
    if (_asking == null) {
      unawaited(_ask(source));
    } else {
      _again = true;
    }
  }

  Future<void> _ask(rust.VaultSource source) async {
    _asking = source;
    await null;
    do {
      _again = false;
      AsyncValue<String?> found;
      try {
        found = AsyncData(
          await rust.vaultAddress(
            source: source,
            savedHere: await _savedHere(),
            lightwalletdUrl: ref.read(endpointsProvider).lightwalletdUrl,
          ),
        );
      } catch (e, st) {
        found = AsyncError(e, st);
      }
      if (!ref.mounted || !identical(_asking, source)) return;
      state = found;
    } while (_again);
    _asking = null;
  }

  Future<bool> _savedHere() async {
    final id = ref.read(vaultProvider).activeId;
    return id != null && await ref.read(savedHereProvider)(id);
  }
}

final vaultAddressProvider =
    NotifierProvider<VaultAddressNotifier, AsyncValue<String?>>(
      VaultAddressNotifier.new,
    );
