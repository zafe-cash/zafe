import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/security/unlock_gate.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_confirm.dart';
import '../../core/widgets/app_menu.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/vault.dart' as rust;
import '../home/rename_sheet.dart';
import '../../core/security/desktop_secrets.dart';
import '../../desktop/desk_received.dart' show showDeskViewingKey;

class VaultActionsMenu extends ConsumerWidget {
  const VaultActionsMenu({super.key, required this.vaultId});
  final String vaultId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final vault = ref
        .watch(vaultProvider)
        .vaults
        .where((v) => v.id == vaultId)
        .firstOrNull;
    if (vault == null) return const SizedBox.shrink();
    final ready = vault.usable;
    final summary = storedSummary(vault);
    final name =
        ref.watch(vaultNamesProvider)[vaultId] ??
        summary?.name ??
        (vault.invite == null
            ? 'Vault'
            : rust.parseInvite(invite: vault.invite!).name);

    Future<void> onVault(Future<void> Function() then) async {
      if (ref.read(vaultProvider).activeId != vaultId) {
        await ref.read(vaultProvider.notifier).switchTo(vaultId);
      }
      if (context.mounted) await then();
    }

    return AppMenu(
      items: [
        if (ready) ...[
          AppMenuItem(
            icon: AppIcons.edit,
            label: 'Rename',
            onTap: () => onVault(() => showRenameVaultSheet(context, ref)),
          ),
          if (!vault.linked) ...[
            AppMenuItem(
              icon: AppIcons.lock,
              label: 'Back up',
              onTap: () => onVault(() async => context.push('/export')),
            ),
            AppMenuItem(
              icon: AppIcons.eye,
              label: 'Viewing key',
              onTap: () => onVault(() => openViewingKey(context, ref)),
            ),
          ],
        ],
        AppMenuItem(
          icon: AppIcons.trash,
          label: 'Remove from $thisDevice',
          destructive: true,
          onTap: () => confirmRemoveVault(
            context,
            ref,
            vaultId: vaultId,
            name: name,
            threshold: summary?.threshold,
            linked: vault.linked,
          ),
        ),
      ],
      builder: (context, open) => AppTappable(
        semanticsLabel: 'More',
        onTap: open,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: AppIcon(AppIcons.more, size: 20, color: colors.icon.muted),
          ),
        ),
      ),
    );
  }
}

Future<void> openViewingKey(BuildContext context, WidgetRef ref) async {
  if (isDesktopPlatform) return showDeskViewingKey(context);
  if (!await confirmUnlock(
    context,
    ref,
    reason: 'Show the viewing key',
    action: 'Show',
  )) {
    return;
  }
  if (context.mounted) unawaited(context.push('/viewing-key'));
}

Future<void> confirmRemoveVault(
  BuildContext context,
  WidgetRef ref, {
  required String vaultId,
  required String name,
  int? threshold,
  bool linked = false,
  bool empty = false,
}) async {
  final remove = await showAppConfirm(
    context,
    title: linked ? 'Remove $name from $thisDevice?' : 'Remove "$name"?',
    body: linked
        ? 'It can be linked again from your phone.'
        : threshold == null
        ? '$thisDeviceTitle leaves the setup.'
        : empty
        ? 'This deletes your key share from $thisDevice. Money sent to the '
              'vault later can\'t be moved if fewer than $threshold members keep '
              'theirs.'
        : 'This deletes your key share from $thisDevice. If fewer than '
              '$threshold members keep theirs, the funds are lost for good.',
    confirmLabel: 'Remove from $thisDevice',
    cancelLabel: 'Keep it',
  );
  if (!remove || !context.mounted) return;
  if (!await confirmUnlock(
    context,
    ref,
    reason: 'Remove this vault',
    action: 'Remove',
  )) {
    return;
  }
  await ref.read(vaultProvider.notifier).removeVault(vaultId);
  if (!context.mounted) return;
  final next = ref.read(vaultProvider);
  context.go(
    next.hasVault
        ? '/home'
        : next.isSettingUp
        ? '/setup'
        : '/welcome',
  );
}
