import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api/vault_ops.dart' as rust;
import 'proposals_provider.dart';
import 'vault_provider.dart';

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
    final source = ref.read(vaultProvider).source;
    if (source == null) {
      _shownFor = null;
      _asking = null;
      return const AsyncData(null);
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

  Future<void> _ask(rust.VaultSource source) async {
    _asking = source;
    await null;
    do {
      _again = false;
      AsyncValue<String?> found;
      try {
        found = AsyncData(await rust.vaultAddress(source: source));
      } catch (e, st) {
        found = AsyncError(e, st);
      }
      if (!ref.mounted || !identical(_asking, source)) return;
      state = found;
    } while (_again);
    _asking = null;
  }
}

final vaultAddressProvider =
    NotifierProvider<VaultAddressNotifier, AsyncValue<String?>>(
      VaultAddressNotifier.new,
    );
