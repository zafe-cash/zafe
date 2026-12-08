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
              'Each signer approves on their own device. The full key never exists, so no single signer, and not Zafe, can move funds.',
        ),
        const PointRow(
          icon: AppIcons.eye,
          title: 'Every signer sees everything',
          body:
              'Every signer sees all payments, memos and the balance, past and future. This can\'t be revoked.',
        ),
        PointRow(icon: AppIcons.lock, title: 'Keep a backup', body: loss),
        const PointRow(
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
