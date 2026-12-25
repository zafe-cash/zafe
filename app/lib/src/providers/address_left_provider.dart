import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api/address.dart' as rust;
import 'endpoints_provider.dart';
import 'vault_provider.dart';

final addressLeftProvider = FutureProvider.autoDispose<String?>((ref) async {
  ref.watch(vaultProvider.select((v) => (v.vaultKey, v.balance)));
  final vault = ref.read(vaultProvider);
  final source = vault.canSign ? vault.source : null;
  if (source == null) return null;
  return rust.addressLeftIn(
    source: source,
    lightwalletdUrl: ref.read(endpointsProvider).lightwalletdUrl,
  );
}, retry: (_, _) => null);
