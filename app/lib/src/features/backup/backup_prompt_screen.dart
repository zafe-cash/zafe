import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../desktop/desk_onboarding.dart';
import '../../desktop/desktop_kit.dart';
import '../../core/security/desktop_secrets.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/storage/vault_summaries.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../onboarding/onboarding_art.dart';

final backupDateProvider = FutureProvider.autoDispose<DateTime?>((ref) async {
  await ref.watch(backupStatusProvider.future);
  final id = ref.watch(vaultProvider.select((v) => v.activeId));
  return id == null ? null : (await VaultSummaries.read(id)).backedUpAt;
});

final backupStatusProvider = FutureProvider.autoDispose<bool>((ref) async {
  final id = ref.watch(vaultProvider.select((v) => v.activeId));
  void reread() => ref.invalidateSelf();
  VaultSummaries.changes.addListener(reread);
  ref.onDispose(() => VaultSummaries.changes.removeListener(reread));
  if (id == null) return true;
  return (await VaultSummaries.read(id)).backedUp;
});

class BackupPromptScreen extends ConsumerWidget {
  const BackupPromptScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final name = ref.watch(activeVaultNameProvider) ?? 'your vault';
    if (isDesktopPlatform) {
      return DeskSplit(
        art: 'backup_seal',
        artAlignment: const Alignment(-0.5, 0),
        showBack: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DeskHeading(
              title: '“$name” is ready',
              sub:
                  'Your key exists only on $thisDevice. With a backup, you can '
                  'restore it yourself if $theDevice is lost.',
            ),
            const SizedBox(height: 26),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                DeskButton(
                  label: 'Back up now',
                  large: true,
                  onPressed: () => context.push('/export?then=home'),
                ),
                DeskButton(
                  label: 'Later',
                  kind: DeskButtonKind.ghost,
                  large: true,
                  onPressed: () => context.go('/home'),
                ),
              ],
            ),
          ],
        ),
      );
    }
    return ZafeScreen(
      title: 'Back up vault',
      showBack: false,
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppButton(
            expand: true,
            leading: const AppIcon(AppIcons.lock, size: 20),
            onPressed: () => context.push('/export?then=home'),
            child: const Text('Back up now'),
          ),
          const SizedBox(height: AppSpacing.xs),
          AppButton(
            expand: true,
            variant: AppButtonVariant.ghost,
            onPressed: () => context.go('/home'),
            child: const Text('Later'),
          ),
        ],
      ),
      children: [
        const OnboardingBanner('backup_seal'),
        const SizedBox(height: AppSpacing.md),
        Text(
          '“$name” is ready',
          style: AppTypography.title.copyWith(color: colors.text.accent),
        ),
        const SizedBox(height: AppSpacing.s),
        Text(
          'Your key exists only on $thisDevice. With a backup, you can restore it '
          'yourself if $theDevice is lost.',
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
      ],
    );
  }
}
