import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/security/desktop_secrets.dart';
import '../../core/storage/zafe_secure_store.dart';
import '../../desktop/desk_group.dart';
import '../../desktop/desktop_kit.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import 'vault_actions.dart';
import 'vault_switcher_sheet.dart';

class ManageVaultsScreen extends ConsumerWidget {
  const ManageVaultsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final state = ref.watch(vaultProvider);
    final names = ref.watch(vaultNamesProvider);
    final current = state.vaults.where((v) => v.id == state.activeId).toList();
    final others = state.vaults.where((v) => v.id != state.activeId).toList();
    void back() => context.canPop()
        ? context.pop()
        : context.go(ref.read(vaultProvider).landing);
    void add() {
      ref.read(vaultProvider.notifier).beginAddVault();
      context.go('/welcome');
    }

    Widget group(String title, List<Widget> rows) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: AppSpacing.xxs),
          child: Text(
            title,
            style: AppTypography.labelMedium.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.s,
            vertical: AppSpacing.xs,
          ),
          child: Column(children: rows),
        ),
        const SizedBox(height: AppSpacing.md),
      ],
    );
    Widget row(StoredVault v) => VaultRow(
      vault: v,
      localName: names[v.id],
      showRule: true,
      onTap: () async {
        if (v.id != state.activeId) {
          await ref.read(vaultProvider.notifier).switchTo(v.id);
        }
        if (context.mounted) context.go(ref.read(vaultProvider).landing);
      },
      trailing: VaultActionsMenu(vaultId: v.id),
    );
    if (isDesktopPlatform) {
      Widget card(String title, List<StoredVault> vaults) => DeskCard(
        padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: DesktopType.section.copyWith(color: context.desk.ink),
            ),
            for (final v in vaults) row(v),
          ],
        ),
      );
      return DeskColumnPage(
        title: 'Vaults',
        onBack: back,
        children: [
          if (current.isNotEmpty) card('Current', current),
          if (current.isNotEmpty && others.isNotEmpty)
            const SizedBox(height: 14),
          if (others.isNotEmpty) card('Other', others),
          const SizedBox(height: 22),
          Align(
            alignment: Alignment.centerLeft,
            child: DeskButton(
              label: 'Add vault',
              kind: DeskButtonKind.secondary,
              leading: DeskIcons.plus,
              onPressed: add,
            ),
          ),
        ],
      );
    }
    return ZafeScreen(
      title: 'Vaults',
      onBack: back,
      bottom: AppButton(
        expand: true,
        variant: AppButtonVariant.secondary,
        leading: const AppIcon(AppIcons.plus, size: 20),
        onPressed: add,
        child: const Text('Add vault'),
      ),
      children: [
        if (current.isNotEmpty)
          group('Current', [for (final v in current) row(v)]),
        if (others.isNotEmpty) group('Other', [for (final v in others) row(v)]),
      ],
    );
  }
}
