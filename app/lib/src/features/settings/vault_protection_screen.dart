import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/widgets/app_icon.dart';
import '../../providers/vault_provider.dart';
import '../../core/widgets/point_row.dart';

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
        PointRow(
          icon: AppIcons.users,
          title: 'A payment needs $threshold of $signers signers',
          body:
              'Each signer approves on their own device with their own key, so no single signer, and not Zafe, can move funds.',
        ),
        const PointRow(
          icon: AppIcons.globe,
          title: 'The balance and payments are public',
          body: 'Anyone with the vault\'s address can see them.',
        ),
        const PointRow(
          icon: AppIcons.eye,
          title: 'Every signer sees everything',
          body:
              'Every signer sees all payments, memos and the balance, past and future. This can\'t be revoked.',
        ),
        PointRow(
          icon: AppIcons.lock,
          title: 'Keep a backup',
          body: loss,
          last: true,
        ),
      ],
    );
  }
}
