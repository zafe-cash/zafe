import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../desktop/desk_document.dart';
import '../../core/security/desktop_secrets.dart';
import '../../desktop/desk_onboarding.dart';
import '../../desktop/desktop_kit.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/point_row.dart';

class NoBackupScreen extends StatelessWidget {
  const NoBackupScreen({super.key});

  @override
  Widget build(BuildContext context) {
    if (isDesktopPlatform) return const _DeskNoBackup();
    final colors = context.colors;
    return ZafeScreen(
      title: 'No backup',
      bottom: AppButton(
        expand: true,
        onPressed: () => context.push('/join'),
        leading: const AppIcon(AppIcons.link, size: 20),
        child: const Text('Join with an invite'),
      ),
      children: [
        Text(
          'The others can let you back in',
          style: AppTypography.heading.copyWith(color: colors.text.accent),
        ),
        const SizedBox(height: AppSpacing.md),
        const PointRow(
          icon: AppIcons.users,
          title: 'Ask one of them',
          body: 'They open Signers, tap your name, then Lost or new device.',
        ),
        const PointRow(
          icon: AppIcons.link,
          title: 'They send you an invite',
          body: 'Join with it on this phone.',
        ),
        const PointRow(
          icon: AppIcons.check,
          title: 'The others approve',
          body:
              'Once the money has moved, your old device can\'t approve payments here.',
          last: true,
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          'This needs as many signers as a payment does. If too few are left, the money can\'t be reached without a backup.',
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }
}

class _DeskNoBackup extends StatelessWidget {
  const _DeskNoBackup();

  @override
  Widget build(BuildContext context) => DeskSplit(
    art: 'restore_key',
    artAlignment: const Alignment(-0.6, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const DeskHeading(title: 'The others can let you back in'),
        const SizedBox(height: 18),
        const Column(
          children: [
            DeskPoint(
              icon: DeskIcons.signers,
              title: 'Ask one of them',
              body:
                  'They open Signers, choose your name, then Lost or new device.',
            ),
            DeskPoint(
              icon: DeskIcons.received,
              title: 'They send you an invite',
              body: 'Join with it on this computer.',
            ),
            DeskPoint(
              icon: DeskIcons.check,
              title: 'The others approve',
              body:
                  'Once the money has moved, your old device can\'t approve '
                  'payments here.',
            ),
          ],
        ),
        const SizedBox(height: 14),
        const DeskNote(
          'This needs as many signers as a payment does. If too few are left, '
          'the money can\'t be reached without a backup.',
        ),
        const SizedBox(height: 22),
        DeskButton(
          label: 'Join with an invite',
          large: true,
          onPressed: () => context.push('/join'),
        ),
      ],
    ),
  );
}
