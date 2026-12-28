import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/desk_document.dart';
import '../../core/security/desktop_secrets.dart';
import '../../desktop/desk_group.dart';
import '../../desktop/desktop_kit.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/widgets/app_icon.dart';
import '../../providers/vault_provider.dart';
import '../../core/widgets/point_row.dart';

const _kTitle = 'How it\'s protected';
const _kOwnKeys =
    'Each signer approves on their own device with their own key, so no single signer, and not Zafe, can move funds.';
const _kPublicTitle = 'The balance and payments are public';
const _kPublic = 'Anyone with the vault\'s address can see them.';
const _kSeesTitle = 'Every signer sees everything';
const _kSees =
    'Every signer sees all payments, memos and the balance, past and future. This can\'t be revoked.';
const _kBackupTitle = 'Keep a backup';

class VaultProtectionScreen extends ConsumerWidget {
  const VaultProtectionScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(vaultProvider).summary;
    if (summary == null) return const SizedBox.shrink();
    final body = VaultProtectionBody(
      threshold: summary.threshold,
      signers: summary.members.length,
    );
    return isDesktopPlatform
        ? DeskColumnPage(title: _kTitle, children: [body])
        : ZafeScreen(title: _kTitle, children: [body]);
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
    if (isDesktopPlatform) {
      return DeskCard(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          children: [
            DeskPoint(
              icon: DeskIcons.signers,
              title: 'A payment needs $threshold of $signers signers',
              body: _kOwnKeys,
            ),
            const DeskPoint(
              icon: DeskIcons.search,
              title: _kPublicTitle,
              body: _kPublic,
            ),
            const DeskPoint(
              icon: DeskIcons.eye,
              title: _kSeesTitle,
              body: _kSees,
            ),
            DeskPoint(icon: DeskIcons.lock, title: _kBackupTitle, body: loss),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PointRow(
          icon: AppIcons.users,
          title: 'A payment needs $threshold of $signers signers',
          body: _kOwnKeys,
        ),
        const PointRow(
          icon: AppIcons.globe,
          title: _kPublicTitle,
          body: _kPublic,
        ),
        const PointRow(icon: AppIcons.eye, title: _kSeesTitle, body: _kSees),
        PointRow(
          icon: AppIcons.lock,
          title: _kBackupTitle,
          body: loss,
          last: true,
        ),
      ],
    );
  }
}
