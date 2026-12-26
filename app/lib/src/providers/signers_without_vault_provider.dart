import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../rust/api/vault.dart' as rust;
import 'proposals_provider.dart';
import 'setup_step.dart';
import 'vault_provider.dart';

const _askAgain = Duration(seconds: 15);

final signersWithoutVaultProvider = FutureProvider.autoDispose<List<String>>((
  ref,
) async {
  ref.watch(vaultProvider.select((v) => v.vaultKey));
  final vault = ref.read(vaultProvider);
  final id = vault.activeId;
  final members = vault.summary?.members;
  if (id == null || members == null) return const [];
  final others = {
    for (final m in members)
      if (m != vault.myKeyHex) m,
  };
  final prefs = await SharedPreferences.getInstance();
  final seen = {...?prefs.getStringList(haveVaultKey(id))};
  if (seen.containsAll(others)) return const [];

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
    await prefs.setStringList(haveVaultKey(id), [...here]);
  }
  return [
    for (final m in others)
      if (!here.contains(m)) m,
  ];
}, retry: (_, _) => null);
