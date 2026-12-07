import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_icon.dart';
import '../../providers/vault_provider.dart';
import '../../core/widgets/line_icon.dart';

class VaultProtectionScreen extends ConsumerWidget {
  const VaultProtectionScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(vaultProvider).summary;
    if (summary == null) return const SizedBox.shrink();
    return ZafeScreen(
      title: 'How it\'s protected',
      children: [
        VaultProtectionBody(
          threshold: summary.threshold,
          signers: summary.members.length,
        ),
      ],
    );
  }
}

class VaultProtectionBody extends StatelessWidget {
  const VaultProtectionBody({
    super.key,
    required this.threshold,
    required this.signers,
  });

  final int threshold;
  final int signers;

  @override
  Widget build(BuildContext context) {
    final spare = signers - threshold;
    final loss = spare == 0
        ? 'If any signer loses both their device and backup, the funds are lost for good.'
        : 'If more than $spare of the $signers signers lose both their device '
              'and backup, the funds are lost for good.';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Point(
          icon: AppIcons.users,
          title: 'A payment needs $threshold of $signers signers',
          body:
              'Each signer approves on their own device. The full key never exists, so no single signer, and not Zafe, can move funds.',
        ),
        const _Point(
          icon: AppIcons.eye,
          title: 'Every signer sees everything',
          body:
              'Every signer sees all payments, memos and the balance, past and future. This can\'t be revoked.',
        ),
        _Point(icon: AppIcons.lock, title: 'Keep a backup', body: loss),
        const _Point(
          icon: AppIcons.warningCircle,
          title: 'Quantum computers',
          body:
              'If quantum computers ever break today\'s cryptography, one signer\'s copy of the vault secret could be enough to spend, and so could a recording of the server traffic from a setup or seat recovery done with Zafe 0.1.29 or earlier. Then move the funds to a quantum-safe vault once Zcash offers one.',
          last: true,
        ),
      ],
    );
  }
}

class _Point extends StatelessWidget {
  const _Point({
    required this.icon,
    required this.title,
    required this.body,
    this.last = false,
  });

  final String icon;
  final String title;
  final String body;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LineIcon(
            size: 22,
            line: AppTypography.labelLarge,
            icon: AppIcon(icon, size: 22, color: colors.icon.accent),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.accent,
                  ),
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  body,
                  style: AppTypography.bodySmall.copyWith(
                    color: colors.text.secondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
