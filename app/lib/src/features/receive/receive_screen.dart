import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/formatting/member_label.dart';
import '../../core/errors/zafe_error_copy.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../desktop/desk_receive.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/copy_button.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_loading_icon.dart';
import '../../core/widgets/dot_qr_shape.dart';
import '../../providers/member_changes_provider.dart';
import '../../providers/vault_address_provider.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/members.dart' show MemberChangeInfo, MemberChangeStage;
import '../payments/payment_widgets.dart' show AlertCard;
import '../../core/widgets/action_button.dart';
import '../signers/change_model.dart' show changeHoldsPayments, kSwitchLabel;
import '../signers/change_screens.dart' show followChange, kNotSwitchedYet;
import '../signers/join_change_screen.dart' show NotASignerYet, notASignerYet;

class ReceiveScreen extends ConsumerWidget {
  const ReceiveScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (isDesktopPlatform) return const DeskReceive();
    final colors = context.colors;
    final vault = ref.watch(vaultProvider);
    final summary = vault.summary;
    if (summary == null) return const SizedBox.shrink();
    if (notASignerYet(ref)) {
      return const NotASignerYet(
        title: 'Receive',
        body: 'The address shows once the change of signers is done.',
      );
    }
    final found = ref.watch(vaultAddressProvider);
    final address = found.value;
    if (address == null) {
      return ZafeScreen(
        title: 'Receive',
        bottom: needsBackup(found.error)
            ? AppButton(
                expand: true,
                leading: const AppIcon(AppIcons.lock, size: 20),
                onPressed: () => context.push('/export'),
                child: const Text('Back up now'),
              )
            : null,
        children: [
          const SizedBox(height: 120),
          Center(
            child: found.hasError
                ? Text(
                    zafeErrorMessage(found.error!),
                    textAlign: TextAlign.center,
                    style: AppTypography.bodyMedium.copyWith(
                      color: colors.text.secondary,
                    ),
                  )
                : AppLoadingIcon(size: 24, color: colors.icon.muted),
          ),
        ],
      );
    }
    final compact = compactAddress(address);

    MemberChangeInfo? held;
    for (final c in ref.watch(memberChangesProvider).changes) {
      if (changeHoldsPayments(c)) held = c;
    }

    final warned = held != null;
    final moved = held?.stage == MemberChangeStage.done;

    return ZafeScreen(
      title: 'Receive',
      children: [
        if (held case final change?) ...[
          AlertCard(
            moved
                ? 'This is the old address'
                : 'This address is being replaced',
            body: moved
                ? change.canFollow
                      ? 'The vault has moved. Switch to see the new address.'
                      : 'The vault has moved. The new address shows here in a few minutes.'
                : change.lateCoinsCanFollow
                ? 'Signers are changing. Money sent here after the move stays behind until signers move it.'
                : 'Signers are changing. Money sent here after the move can\'t be moved.',
            onTap: () => context.push('/signers/change/${change.id}'),
          ),
          if (change.canFollow) ...[
            const SizedBox(height: AppSpacing.s),
            ActionButton(
              label: kSwitchLabel,
              onPressed: () async {
                if (!await followChange(context, ref, change)) {
                  throw const UserFacingError(kNotSwitchedYet);
                }
              },
            ),
          ],
        ],
        const SizedBox(height: AppSpacing.md),
        Center(
          child: Opacity(
            opacity: warned ? 0.35 : 1,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: warned ? 200 : 292),
              child: AspectRatio(
                aspectRatio: 292 / 308,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 24,
                  ),
                  decoration: BoxDecoration(
                    color: colors.background.darkCard,
                    borderRadius: BorderRadius.circular(AppRadii.xLarge),
                    border: Border.all(color: colors.border.subtleOpacity),
                  ),
                  child: PrettyQrView.data(
                    data: address,
                    decoration: PrettyQrDecoration(
                      shape: DotQrShape(color: colors.text.darkCard),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Center(
          child: Text(
            ref.watch(activeVaultNameProvider) ?? summary.name,
            style: AppTypography.bodyLarge.copyWith(
              color: colors.text.accent,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xxs),
        Center(
          child: Text(
            compact,
            style: AppTypography.labelLarge.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.s),
        Text(
          'Anyone with this address can see the vault\'s balance and payments.',
          textAlign: TextAlign.center,
          style: AppTypography.bodySmall.copyWith(color: colors.text.secondary),
        ),
        const SizedBox(height: AppSpacing.base),
        AppButton(
          expand: true,
          variant: warned
              ? AppButtonVariant.secondary
              : AppButtonVariant.primary,
          onPressed: () => SharePlus.instance.share(ShareParams(text: address)),
          leading: const AppIcon(AppIcons.share, size: 20),
          child: const Text('Share vault address'),
        ),
        const SizedBox(height: AppSpacing.s),
        CopyButton(
          key: ValueKey(address),
          label: 'Copy vault address',
          text: address,
        ),
      ],
    );
  }
}
