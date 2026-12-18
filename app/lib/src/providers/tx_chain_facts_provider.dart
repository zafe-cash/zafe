import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/storage/wallet_key.dart';
import '../core/storage/zafe_paths.dart';
import '../rust/api/linked.dart' as linked_api;
import '../rust/api/received.dart' as rust;
import 'vault_provider.dart';

final txChainFactsProvider = FutureProvider.autoDispose
    .family<rust.TxChainFacts?, String>((ref, txid) async {
      ref.watch(vaultProvider.select((v) => (v.activeId, v.balance?.height)));
      final vault = ref.read(vaultProvider);
      final vaultId = vault.activeId;
      final identity = vault.identity;
      if (vaultId == null || identity == null) return null;
      final paths = await ZafePaths.get();
      final dbKey = walletKeyFor(identity, vaultId);
      final view = vault.view;
      if (view != null) {
        return linked_api.linkedTxChainFacts(
          dbDir: paths.dbDir,
          dbKey: dbKey,
          view: view,
          txid: txid,
        );
      }
      final material = vault.material;
      if (material == null) return null;
      return rust.txChainFacts(
        dbDir: paths.dbDir,
        dbKey: dbKey,
        material: material,
        txid: txid,
      );
    });
