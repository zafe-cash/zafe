import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/security/unlock_gate.dart';
import '../../core/storage/old_vault.dart';
import '../../core/storage/vault_summaries.dart';
import '../../core/storage/zafe_secure_store.dart';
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
    final old = vault.old;
    final ready = vault.usable;
    final summary = storedSummary(vault);
    final name =
        ref.watch(vaultNamesProvider)[vaultId] ??
        summary?.name ??
        old?.name ??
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
          ],
        ],
        if (old != null && old.canBackUp)
          AppMenuItem(
            icon: AppIcons.lock,
            label: 'Back up',
            onTap: () => onVault(() async => context.push('/export')),
          ),
        AppMenuItem(
          icon: AppIcons.trash,
          label: 'Remove from $thisDevice',
          destructive: true,
          onTap: () => old != null
              ? confirmRemoveOldVault(context, ref, vault, name)
              : confirmRemoveVault(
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

Future<void> confirmRemoveVault(
  BuildContext context,
  WidgetRef ref, {
  required String vaultId,
  required String name,
  int? threshold,
  bool linked = false,
  bool old = false,
  String? body,
}) async {
  final remove = await showAppConfirm(
    context,
    title: linked ? 'Remove $name from $thisDevice?' : 'Remove "$name"?',
    body:
        body ??
        (linked
            ? 'It can be linked again from your phone.'
            : threshold == null
            ? '$thisDeviceTitle leaves the setup.'
            : 'This deletes your key from $thisDevice. If fewer than '
                  '$threshold signers keep theirs, the funds are lost for good.'),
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
  final vaults = ref.read(vaultProvider.notifier);
  old
      ? await vaults.removeOldVault(vaultId)
      : await vaults.removeVault(vaultId);
  if (!context.mounted) return;
  context.go(ref.read(vaultProvider).landing);
}

Future<void> confirmRemoveOldVault(
  BuildContext context,
  WidgetRef ref,
  StoredVault vault,
  String name,
) async {
  final old = vault.old!;
  final backedUp = (await VaultSummaries.read(vault.id)).backedUp;
  if (!context.mounted) return;
  await confirmRemoveVault(
    context,
    ref,
    vaultId: vault.id,
    name: name,
    old: true,
    body: oldVaultRemovalBody(old, backedUp: backedUp),
  );
}

String oldVaultRemovalBody(
  OldVault old, {
  required bool backedUp,
}) => switch (old.kind) {
  OldVaultKind.vault when backedUp =>
    'This deletes your key from this phone. Only your backup can bring it '
        'back, in Zafe $kLastOldVersion.',
  OldVaultKind.vault =>
    'No backup was made on this phone. This deletes your key for good. If '
        'fewer than '
        '${old.facts?.threshold ?? 'enough'} signers keep theirs, the money '
        'is lost.',
  OldVaultKind.setup =>
    'If the other signers finished this vault, this deletes your part of '
        'its key.',
  OldVaultKind.recovery =>
    'If the other signers already let this phone in, this deletes its key '
        'to the vault.',
};
