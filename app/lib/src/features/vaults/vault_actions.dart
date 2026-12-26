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
import '../link/link_records.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../../providers/linked_computers_provider.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import 'vault_switcher_sheet.dart';
import '../home/rename_sheet.dart';
import '../onboarding/leave_setup.dart';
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
    final summary = readableSummary(vault);
    final name = vaultDisplayName(
      vault,
      ref.watch(vaultNamesProvider)[vaultId],
    );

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
  final signs = !linked && !old && threshold != null;
  final computers = signs
      ? {
          for (final r in await LinkRecords.read(vaultId))
            if (r.linked) r.reader,
          if (ref.read(vaultProvider).activeId == vaultId)
            for (final r in ref.read(linkedComputersProvider).unknown) r.reader,
        }.length
      : 0;
  if (!context.mounted) return;
  if (await ref.read(vaultProvider.notifier).isSetupThatMayExist(vaultId)) {
    if (!context.mounted) return;
    return deleteSignedSetup(context, ref, vaultId: vaultId, name: name);
  }
  if (!context.mounted) return;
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
                  '$threshold signers keep theirs, the funds are lost for good.'
                  '${switch (computers) {
                    0 => '',
                    1 => ' It also unlinks the linked computer.',
                    _ => ' It also unlinks the $computers linked computers.',
                  }}'),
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
  if (signs) {
    if (!context.mounted) return;
    final unlinked = await showAppWait(context, switch (computers) {
      0 => 'Checking for linked computers...',
      1 => 'Unlinking the computer...',
      _ => 'Unlinking the computers...',
    }, vaults.unlinkEveryComputer(vaultId));
    if (!context.mounted) return;
    if (stillLinkedText(unlinked) case (final title, final body)?) {
      final anyway = await showAppConfirm(
        context,
        title: title,
        body: body,
        confirmLabel: 'Remove anyway',
        cancelLabel: 'Keep it',
      );
      if (!anyway) return;
    }
  }
  if (vaults.isSetup(vaultId)) {
    final left = await vaults.abandonSetup(vaultId);
    if (!context.mounted) return;
    if (left == SetupLeft.finished) return openFinished(context, ref, vaultId);
    if (left == SetupLeft.mayExist) {
      return deleteSignedSetup(context, ref, vaultId: vaultId, name: name);
    }
    context.go(ref.read(vaultProvider).landing);
    return;
  }
  old
      ? await vaults.removeOldVault(vaultId)
      : await vaults.removeVault(vaultId, leaveComputers: signs);
  if (!context.mounted) return;
  context.go(ref.read(vaultProvider).landing);
}

String deletingCosts({required int threshold, required int signers}) {
  final others = signers - 1;
  final rest = threshold > others
      ? 'Without your key no payment can go out, and money paid in is lost for good.'
      : threshold == others
      ? 'Without your key, payments need every one of the others.'
      : 'Without your key, payments need $threshold of the other $others signers.';
  return 'The others may already have this vault, with you as a signer. $rest\n\n'
      'Ask them first. Nothing brings this key back.';
}

Future<void> deleteSignedSetup(
  BuildContext context,
  WidgetRef ref, {
  required String vaultId,
  required String name,
}) async {
  final vaults = ref.read(vaultProvider.notifier);
  final terms = vaults.setupTerms(vaultId);
  final deletes = await showAppConfirm(
    context,
    title: 'Delete your key to "$name"?',
    body: terms == null
        ? 'The others may already have this vault, with you as a signer. '
              'Ask them first. Nothing brings this key back.'
        : deletingCosts(threshold: terms.threshold, signers: terms.members),
    confirmLabel: 'Delete my key',
    cancelLabel: 'Keep it',
  );
  if (!deletes || !context.mounted) return;
  if (!await confirmUnlock(
        context,
        ref,
        reason: 'Delete your key to this vault',
        action: 'Delete',
      ) ||
      !context.mounted) {
    return;
  }
  final left = await showAppWait(
    context,
    'Checking the vault once more...',
    vaults.deleteSetup(vaultId),
  );
  if (!context.mounted) return;
  if (left == SetupLeft.finished) return openFinished(context, ref, vaultId);
  context.go(ref.read(vaultProvider).landing);
}

(String, String)? stillLinkedText(UnlinkedAll unlinked) =>
    switch (unlinked.left) {
      0 when unlinked.isListed => null,
      0 => (
        'Couldn\'t check for linked computers',
        'The vault\'s server didn\'t answer. If you remove the vault now, a '
            'linked computer keeps seeing it. Or keep the vault and try again '
            'later.',
      ),
      1 => (
        'A computer is still linked',
        'Zafe couldn\'t unlink it. If you remove the vault now, it keeps '
            'seeing it until the vault is removed there too. Or keep the '
            'vault and try again later.',
      ),
      final n => (
        '$n computers are still linked',
        'Zafe couldn\'t unlink them. If you remove the vault now, they keep '
            'seeing it until the vault is removed there too. Or keep the '
            'vault and try again later.',
      ),
    };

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
