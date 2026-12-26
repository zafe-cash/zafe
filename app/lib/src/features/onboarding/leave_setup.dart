import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/security/desktop_secrets.dart' show thisDeviceTitle;
import '../../core/widgets/app_confirm.dart';
import '../../providers/vault_provider.dart';

Future<void> openFinished(
  BuildContext context,
  WidgetRef ref,
  String vaultId,
) async {
  await ref.read(vaultProvider.notifier).showVault(vaultId);
  if (!context.mounted) return;
  final vault = ref.read(vaultProvider);
  context.go(vault.isJoiningChange ? vault.landing : '/backup-prompt');
}

VoidCallback? wayOutOfWaiting(BuildContext context, WidgetRef ref) {
  if (ref.watch(vaultProvider.select((v) => v.vaults.length)) < 2) return null;
  return () => unawaited(leaveWaiting(context, ref));
}

Future<void> leaveWaiting(BuildContext context, WidgetRef ref) async {
  final router = GoRouter.of(context);
  final back = ref.read(vaultProvider).wayBack;
  if (back == null) return unawaited(router.push('/vaults'));
  await ref.read(vaultProvider.notifier).switchTo(back.id);
  router.go('/home');
}

Future<void> openVault(
  BuildContext context,
  WidgetRef ref,
  String vaultId,
) async {
  final router = GoRouter.of(context);
  final vaults = ref.read(vaultProvider.notifier);
  await vaults.showVault(vaultId);
  router.go(vaults.landing);
}

Future<void> offerUnfinished(
  BuildContext context,
  WidgetRef ref,
  String vaultId,
) async {
  final opens = await showAppConfirm(
    context,
    title: '$thisDeviceTitle has an unfinished setup of this vault',
    body: 'Finish it, or remove it in Manage vaults first.',
    confirmLabel: 'Open it',
    cancelLabel: 'Not now',
    destructive: false,
  );
  if (opens && context.mounted) await openVault(context, ref, vaultId);
}
