import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/formatting/chain_day.dart';
import 'vault_provider.dart';

final nowProvider = Provider<DateTime Function()>((ref) => DateTime.now);

final chainClockProvider = Provider<ChainClock?>(
  (ref) => ChainClock.of(
    ref.watch(vaultProvider.select((v) => v.balance)),
    now: ref.watch(nowProvider)(),
  ),
);
