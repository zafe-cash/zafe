import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api/vault_ops.dart' as rust;
import 'endpoints_provider.dart';
import 'vault_provider.dart';

final txChainFactsProvider = FutureProvider.autoDispose
    .family<rust.TxChainFacts?, String>((ref, txid) async {
      ref.watch(vaultProvider.select((v) => (v.activeId, v.balance?.height)));
      final source = ref.read(vaultProvider).source;
      if (source == null) return null;
      return rust.txChainFacts(
        source: source,
        lightwalletdUrl: ref.read(endpointsProvider).lightwalletdUrl,
        txid: txid,
      );
    });
