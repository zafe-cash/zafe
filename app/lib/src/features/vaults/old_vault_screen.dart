import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/docs_links.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/layout/mobile/mobile_top_nav.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/privacy/amount_display.dart';
import '../../core/storage/old_vault.dart';
import '../../core/storage/vault_summaries.dart';
import '../../core/storage/zafe_secure_store.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/line_icon.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../providers/privacy_mode_provider.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import 'vault_actions.dart';
import 'vault_emblem.dart';
import 'vault_switcher_sheet.dart';

final oldVaultSeenProvider = FutureProvider.autoDispose<VaultSummaryInfo>((
  ref,
) {
  final id = ref.watch(vaultProvider.select((v) => v.activeId));
  void reread() => ref.invalidateSelf();
  VaultSummaries.changes.addListener(reread);
  ref.onDispose(() => VaultSummaries.changes.removeListener(reread));
  return VaultSummaries.read(id ?? '');
});

class OldVaultScreen extends ConsumerWidget {
  const OldVaultScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(vaultProvider.select((v) => v.active));
    final old = active?.old;
    if (active == null || old == null) return const SizedBox.shrink();
    final name = ref.watch(activeVaultNameProvider) ?? old.name;
    final seen = ref.watch(oldVaultSeenProvider).value;
    final backedUp = seen?.backedUp ?? false;
    void addVault() {
      ref.read(vaultProvider.notifier).beginAddVault();
      context.go('/welcome');
    }

    final backUp = AppButton(
      expand: true,
      variant: backedUp ? AppButtonVariant.secondary : AppButtonVariant.primary,
      leading: const AppIcon(AppIcons.lock, size: 20),
      onPressed: () => context.push('/export'),
      child: Text(backedUp ? 'Back up again' : 'Back up now'),
    );
    final addNew = AppButton(
      expand: true,
      variant: old.canBackUp
          ? AppButtonVariant.ghost
          : AppButtonVariant.primary,
      onPressed: addVault,
      child: const Text('Add a new vault'),
    );
    return ZafeScreen(
      title: name,
      nav: MobileTopNav.account(
        accountName: name,
        avatar: VaultEmblem(vaultId: active.id),
        onAccountTap: () => showVaultSwitcher(context),
      ),
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (old.canBackUp) ...[backUp, const SizedBox(height: AppSpacing.xs)],
          addNew,
        ],
      ),
      children: switch (old.kind) {
        OldVaultKind.vault => _vault(context, ref, active, name, seen),
        OldVaultKind.setup => _stopped(
          context,
          ref,
          active,
          name,
          title: 'This setup can\'t be finished here',
          body:
              'It was started with an earlier Zafe. Nothing on this phone was '
              'deleted. Start a new vault, or finish it in Zafe '
              '$kLastOldVersion on other phones.',
        ),
        OldVaultKind.recovery => _stopped(
          context,
          ref,
          active,
          name,
          title: 'This recovery can\'t be finished here',
          body:
              'It was started with an earlier Zafe. Nothing on this phone was '
              'deleted. Start it again in Zafe $kLastOldVersion on another '
              'phone.',
        ),
      },
    );
  }

  List<Widget> _vault(
    BuildContext context,
    WidgetRef ref,
    StoredVault vault,
    String name,
    VaultSummaryInfo? seen,
  ) {
    final colors = context.colors;
    final old = vault.old!;
    final facts = old.facts;
    final balance = seen?.balanceZat;
    return [
      _title(context, 'Move this money out soon'),
      const SizedBox(height: AppSpacing.xs),
      _body(
        context,
        'This vault was made with an earlier Zafe. This version can\'t open it '
        'or pay from it, and a Zcash upgrade could lose money left in it for '
        'good.',
      ),
      if (balance != null || facts != null) ...[
        const SizedBox(height: AppSpacing.md),
        if (balance != null)
          DetailRow(
            label: 'Last balance',
            value: amountWithTicker(
              ZecAmount.fromZatoshi(balance).balance.amountText,
              hide: ref.watch(privacyModeProvider),
            ),
          ),
        if (facts != null)
          DetailRow(
            label: 'Approval rule',
            value: '${facts.threshold} of ${facts.members} signers',
          ),
      ],
      const SizedBox(height: AppSpacing.md),
      Text(
        'What to do',
        style: AppTypography.labelLarge.copyWith(color: colors.text.secondary),
      ),
      const SizedBox(height: AppSpacing.xs),
      MobileSurfaceCard(
        cornerRadius: AppRadii.large,
        child: Column(
          children: [
            _Step(
              number: 1,
              done: seen?.backedUp ?? false,
              text: old.canBackUp
                  ? 'Back up this vault.'
                  : 'Find a backup of this vault. This phone can\'t make one.',
            ),
            const SizedBox(height: AppSpacing.s),
            const _Step(
              number: 2,
              text:
                  'Restore the backup in Zafe $kLastOldVersion on another '
                  'Android phone.',
            ),
            const SizedBox(height: AppSpacing.s),
            const _Step(
              number: 3,
              text:
                  'Pay the money out from there. The signers who approve need '
                  'Zafe $kLastOldVersion too.',
            ),
          ],
        ),
      ),
      if (facts != null && facts.threshold < facts.members) ...[
        const SizedBox(height: AppSpacing.sm),
        _body(
          context,
          facts.threshold == 1
              ? 'Or another signer who still has Zafe $kLastOldVersion or older '
                    'can pay it out without you.'
              : 'Or, if ${facts.threshold} other signers still have Zafe '
                    '$kLastOldVersion or older, they can pay it out without you.',
        ),
      ],
      const SizedBox(height: AppSpacing.sm),
      Text(
        'Nothing on this phone was deleted. Don\'t uninstall Zafe or clear its '
        'data: that deletes your key.',
        style: AppTypography.bodySmall.copyWith(color: colors.text.warning),
      ),
      ..._links(context, ref, vault, name),
    ];
  }

  List<Widget> _stopped(
    BuildContext context,
    WidgetRef ref,
    StoredVault vault,
    String name, {
    required String title,
    required String body,
  }) => [
    _title(context, title),
    const SizedBox(height: AppSpacing.xs),
    _body(context, body),
    ..._links(context, ref, vault, name),
  ];

  List<Widget> _links(
    BuildContext context,
    WidgetRef ref,
    StoredVault vault,
    String name,
  ) => [
    const SizedBox(height: AppSpacing.sm),
    Wrap(
      spacing: AppSpacing.s,
      runSpacing: AppSpacing.xs,
      children: [
        AppButton(
          variant: AppButtonVariant.secondary,
          size: AppButtonSize.mediumLarge,
          onPressed: () => unawaited(
            launchUrl(
              Uri.parse(kDocsOldVaultsUrl),
              mode: LaunchMode.externalApplication,
            ),
          ),
          child: const Text('Read the guide'),
        ),
        AppButton(
          variant: AppButtonVariant.ghost,
          size: AppButtonSize.mediumLarge,
          onPressed: () =>
              unawaited(confirmRemoveOldVault(context, ref, vault, name)),
          child: const Text('Remove'),
        ),
      ],
    ),
    const SizedBox(height: AppSpacing.sm),
  ];

  Widget _title(BuildContext context, String text) => Text(
    text,
    style: AppTypography.title.copyWith(color: context.colors.text.accent),
  );

  Widget _body(BuildContext context, String text) => Text(
    text,
    style: AppTypography.bodyMedium.copyWith(
      color: context.colors.text.secondary,
    ),
  );
}

class _Step extends StatelessWidget {
  const _Step({required this.number, required this.text, this.done = false});

  final int number;
  final String text;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: MediaQuery.textScalerOf(context).scale(28),
          child: done
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: LineIcon(
                    size: 20,
                    line: AppTypography.bodyMedium,
                    icon: AppIcon(
                      AppIcons.checkCircle,
                      size: 20,
                      color: colors.icon.value,
                    ),
                  ),
                )
              : Text(
                  '$number',
                  style: AppTypography.bodyMedium.copyWith(
                    color: colors.text.secondary,
                  ),
                ),
        ),
        Expanded(
          child: Text(
            text,
            style: AppTypography.bodyMedium.copyWith(
              color: colors.text.primary,
            ),
          ),
        ),
      ],
    );
  }
}
