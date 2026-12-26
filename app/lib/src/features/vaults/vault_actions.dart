import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/security/unlock_gate.dart';
import '../../core/theme/app_theme.dart';
import '../../core/errors/zafe_error_copy.dart' show describeError;
import '../../core/storage/vault_summaries.dart';
import '../../core/storage/zafe_secure_store.dart';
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

Future<void> confirmRemoveVault(
  BuildContext context,
  WidgetRef ref, {
  required String vaultId,
  required String name,
  int? threshold,
  bool linked = false,
  String? body,
}) async {
  final vaults = ref.read(vaultProvider.notifier);
  final stored = ref
      .read(vaultProvider)
      .vaults
      .where((v) => v.id == vaultId)
      .firstOrNull;
  final hasKey = stored?.ready ?? false;
  final signs = !linked && (threshold != null || (hasKey && body == null));
  final computers = signs
      ? {
          for (final r in await LinkRecords.read(vaultId))
            if (r.linked) r.reader,
          if (ref.read(vaultProvider).activeId == vaultId)
            for (final r in ref.read(linkedComputersProvider).unknown) r.reader,
        }.length
      : 0;
  if (!context.mounted) return;
  if (!hasKey && !linked) {
    final now = await vaults.keyStage(vaultId);
    if (!context.mounted) return;
    if (now == KeyStage.mayExist) {
      return deleteSignedSetup(context, ref, vaultId: vaultId, name: name);
    }
    if (now == KeyStage.finished || now == KeyStage.unsaved) {
      return afterRemoving(
        context,
        ref,
        now == KeyStage.finished ? SetupLeft.finished : SetupLeft.unsaved,
        vaultId: vaultId,
        name: name,
      );
    }
  }
  final isBackedUp =
      !hasKey || body != null || (await VaultSummaries.read(vaultId)).backedUp;
  if (!context.mounted) return;
  final remove = await showAppConfirm(
    context,
    title: linked ? 'Remove $name from $thisDevice?' : 'Remove "$name"?',
    body:
        body ??
        (linked
            ? 'It can be linked again from your phone.'
            : !signs
            ? vaults.createdSetup(vaultId)
                  ? 'The invite stops working and those who joined see that you cancelled.'
                  : '$thisDeviceTitle leaves the setup.'
            : 'This deletes your key from $thisDevice. If '
                  '${threshold == null ? 'too few' : 'fewer than $threshold'} '
                  'signers keep theirs, the funds are lost for good.'
                  '${switch (computers) {
                    0 => '',
                    1 => ' It also unlinks the linked computer.',
                    _ => ' It also unlinks the $computers linked computers.',
                  }}'
                  '${isBackedUp ? '' : '\n\nNo backup was made on $thisDevice.'}'),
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
  if (!context.mounted) return;
  await removeAsTold(
    context,
    ref,
    vaultId: vaultId,
    name: name,
    remove: () => !linked && !hasKey && vaults.isSetup(vaultId)
        ? vaults.abandonSetup(vaultId)
        : vaults.removeVault(
            vaultId,
            told: ToldOfKey(
              linked
                  ? KeyStage.linked
                  : hasKey
                  ? KeyStage.finished
                  : KeyStage.unfinished,
              identity: stored?.identity,
            ),
            leaveComputers: signs,
          ),
  );
}

Future<void> removeAsTold(
  BuildContext context,
  WidgetRef ref, {
  required String vaultId,
  required String name,
  required Future<SetupLeft> Function() remove,
}) async {
  while (true) {
    try {
      final left = await remove();
      if (!context.mounted) return;
      return await afterRemoving(
        context,
        ref,
        left,
        vaultId: vaultId,
        name: name,
      );
    } catch (e) {
      debugPrint('removing a vault: ${describeError(e)}');
      if (!context.mounted) return;
      final again = await showAppConfirm(
        context,
        title: 'Couldn\'t remove "$name"',
        body: '$thisDeviceTitle couldn\'t change its saved keys.',
        confirmLabel: 'Try again',
        cancelLabel: 'Not now',
      );
      if (!again || !context.mounted) return;
    }
  }
}

Future<void> afterRemoving(
  BuildContext context,
  WidgetRef ref,
  SetupLeft left, {
  required String vaultId,
  required String name,
}) async {
  switch (left) {
    case SetupLeft.gone:
      context.go(ref.read(vaultProvider).landing);
    case SetupLeft.finished:
      await openFinished(context, ref, vaultId);
    case SetupLeft.mayExist:
      await deleteSignedSetup(context, ref, vaultId: vaultId, name: name);
    case SetupLeft.changed:
      await openVault(context, ref, vaultId);
    case SetupLeft.unsaved:
      final saves = await showAppConfirm(
        context,
        title: 'Couldn\'t save "$name"',
        body:
            'The vault is ready, so your key wasn\'t deleted. $thisDeviceTitle '
            'still has to save it.',
        confirmLabel: 'Try again',
        cancelLabel: 'Not now',
        destructive: false,
      );
      if (saves && context.mounted) await openVault(context, ref, vaultId);
    case SetupLeft.unchecked:
      final anyway = await showAppConfirm(
        context,
        title: 'Couldn\'t check "$name"',
        body:
            'Zafe couldn\'t ask the vault\'s server, so nothing was deleted. '
            'The others may already have this vault, with you as a signer. '
            'Nothing brings this key back.',
        confirmLabel: 'Delete anyway',
        cancelLabel: 'Keep it',
      );
      if (!anyway || !context.mounted) return;
      await removeAsTold(
        context,
        ref,
        vaultId: vaultId,
        name: name,
        remove: () => ref
            .read(vaultProvider.notifier)
            .deleteSetup(vaultId, unchecked: true),
      );
  }
}

String deletingCosts({required int threshold, required int signers}) {
  final others = signers - 1;
  final rest = threshold > others
      ? 'Without your key, money paid in is lost for good.'
      : threshold == others
      ? 'Without your key, payments need every one of the others.'
      : 'Without your key, payments need $threshold of the other $others signers.';
  return '$rest\n\n$_askFirst';
}

const _askFirst =
    'The others may already have this vault, with you as a signer. Ask them '
    'first. Nothing brings this key back.';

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
        ? _askFirst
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
  await removeAsTold(
    context,
    ref,
    vaultId: vaultId,
    name: name,
    remove: () => showAppWait(
      context,
      'Checking the vault once more...',
      vaults.deleteSetup(vaultId),
    ),
  );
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
