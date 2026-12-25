import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api/error.dart' show ZafeError, ZafeErrorKind;
import 'proposals_provider.dart';
import 'vault_provider.dart';

bool isLinkProblem(Object? e) => switch (e) {
  ZafeError(
    kind: ZafeErrorKind.unlinked ||
        ZafeErrorKind.notLinkedHere ||
        ZafeErrorKind.linkedVaultMoved ||
        ZafeErrorKind.linkedVaultChanged ||
        ZafeErrorKind.linkedVaultPhoneFirst,
  ) =>
    true,
  _ => false,
};

final linkProblemProvider = Provider<Object?>((ref) {
  final asked = ref.watch(proposalsProvider.select((p) => p.error));
  final synced = ref.watch(vaultProvider.select((v) => v.syncError));
  final isLinked = ref.watch(vaultProvider.select((v) => v.isLinked));
  if (!isLinked) return null;
  return [asked, synced].where(isLinkProblem).firstOrNull;
});
