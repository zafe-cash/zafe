import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../rust/api/vault.dart' as rust;
import 'proposals_provider.dart';
import 'setup_step.dart';
import 'vault_provider.dart';

const _askAgain = Duration(seconds: 15);

typedef WithoutVault = ({String? vaultId, List<String> signers});

Set<String> _othersIn(VaultState vault) => {
  for (final m in vault.summary?.members ?? const <String>[])
    if (m != vault.myKeyHex) m,
};

Future<Set<String>> _seenIn(String id) async => {
  ...?(await SharedPreferences.getInstance()).getStringList(haveVaultKey(id)),
};

final everyoneSeenProvider = FutureProvider.autoDispose.family<bool, String>((
  ref,
  id,
) async {
  ref.watch(vaultProvider.select((v) => v.vaultKey));
  final others = _othersIn(ref.read(vaultProvider));
  return (await _seenIn(id)).containsAll(others);
});

final signersWithoutVaultProvider = FutureProvider.autoDispose<WithoutVault>((
  ref,
) async {
  ref.watch(vaultProvider.select((v) => v.vaultKey));
  final vault = ref.read(vaultProvider);
  final id = vault.activeId;
  final others = _othersIn(vault);
  if (id == null || others.isEmpty) return (vaultId: id, signers: <String>[]);
  final seen = await _seenIn(id);
  if (seen.containsAll(others)) return (vaultId: id, signers: <String>[]);

  final again = Timer(_askAgain, ref.invalidateSelf);
  ref.onDispose(again.cancel);
  final Set<String> missing;
  final seeds = vault.identity, material = vault.material;
  if (vault.canSign && seeds != null && material != null) {
    missing = {
      ...await rust.signersWithoutVault(seeds: seeds, material: material),
    };
  } else {
    final contact = ref.watch(proposalsProvider.select((p) => p.contact));
    if (contact == null) throw StateError('no notes read yet');
    missing = {
      for (final other in contact.others)
        if (other.lastHeardAt == null) other.signer,
    };
  }
  final here = {...seen, ...others.difference(missing)};
  if (here.length > seen.length) {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(haveVaultKey(id), [...here]);
  }
  return (
    vaultId: id,
    signers: [
      for (final m in others)
        if (!here.contains(m)) m,
    ],
  );
}, retry: (_, _) => null);
