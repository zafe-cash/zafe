import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/widgets/app_confirm.dart';
import '../../providers/vault_provider.dart';
import 'setup_words.dart';

Future<bool> askSetAside(BuildContext context, String name) => showAppConfirm(
  context,
  title: 'Set "$name" aside?',
  body: kSetAsideBody,
  confirmLabel: kSetAside,
  cancelLabel: 'Keep waiting',
  destructive: false,
);

Future<bool> setSetupAside(
  BuildContext context,
  WidgetRef ref, {
  required String vaultId,
  required String name,
}) async {
  if (!await askSetAside(context, name) || !context.mounted) return false;
  final wasOpen = ref.read(vaultProvider).activeId == vaultId;
  final left = await showAppWait(
    context,
    'Checking the vault once more...',
    ref.read(vaultProvider.notifier).setSetupAside(vaultId),
  );
  if (!context.mounted) return true;
  if (left == SetupLeft.finished) {
    await openFinished(context, ref, vaultId);
  } else if (wasOpen) {
    context.go(ref.read(vaultProvider).landing);
  }
  return true;
}

Future<void> openFinished(
  BuildContext context,
  WidgetRef ref,
  String vaultId,
) async {
  await ref.read(vaultProvider.notifier).showVault(vaultId);
  if (context.mounted) context.go('/backup-prompt');
}
