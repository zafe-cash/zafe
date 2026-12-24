import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/point_row.dart';

class NoBackupScreen extends StatelessWidget {
  const NoBackupScreen({super.key});

  @override
  Widget build(BuildContext context) {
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
          'Another signer can replace you',
          style: AppTypography.heading.copyWith(color: colors.text.accent),
        ),
        const SizedBox(height: AppSpacing.md),
        const PointRow(
          icon: AppIcons.users,
          title: 'Ask one of them',
          body: 'They open Signers, tap your name, then Replace.',
        ),
        const PointRow(
          icon: AppIcons.link,
          title: 'They send you an invite',
          body: 'Join with it on this phone.',
        ),
        const PointRow(
          icon: AppIcons.check,
          title: 'The others approve',
          body: 'Enough of them must still have their phones.',
          last: true,
        ),
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }
}
