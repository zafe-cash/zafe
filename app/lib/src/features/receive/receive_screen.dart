import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/formatting/member_label.dart';
import '../../core/errors/zafe_error_copy.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../desktop/desk_receive.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_tappable.dart';
import '../../core/widgets/copy_button.dart';
import '../../core/widgets/full_address_viewer.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_loading_icon.dart';
import '../../core/widgets/scan_qr.dart';
import '../../providers/address_left_provider.dart';
import '../../providers/vault_address_provider.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../home/unapproved_spend.dart' show moneyAtRisk, receiveRisk;
import '../payments/payment_widgets.dart' show AlertCard;
import '../payments/unapproved_words.dart';
import '../../core/widgets/action_button.dart';
import '../signers/change_model.dart' show kSwitchLabel;
import '../signers/change_screens.dart' show followChange, kNotSwitchedYet;
import '../signers/join_change_screen.dart' show NotASignerYet, notASignerYet;
import 'address_left_alert.dart';
import 'not_everyone_here.dart';
import 'paying_wallets.dart';
import 'replaced_address.dart';

class ReceiveScreen extends ConsumerWidget {
  const ReceiveScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final vault = ref.watch(vaultProvider);
    final summary = vault.summary;
    if (summary == null) return const SizedBox.shrink();
    if (isDesktopPlatform && !(vault.canSign && notASignerYet(ref))) {
      return const DeskReceive();
    }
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
    final held = changeReplacingAddress(ref);
    final left = held == null ? ref.watch(addressLeftProvider).value : null;
    final isUnsafe = moneyAtRisk(ref) && (held == null || !isOldAddress(held));
    if (left != null) {
      return ZafeScreen(
        title: 'Receive',
        children: [
          AddressLeftAlert(txid: left),
          if (!isUnsafe) ...[
            const SizedBox(height: AppSpacing.md),
            _OldAddress(address),
          ],
        ],
      );
    }
    if (isUnsafe) {
      return ZafeScreen(
        title: 'Receive',
        children: [
          AlertCard(kUnapprovedReceive, urgent: true, body: receiveRisk(ref)),
          const SizedBox(height: AppSpacing.md),
          AppButton(
            expand: true,
            onPressed: () => context.push('/unapproved'),
            child: const Text(kSeeWhatToDo),
          ),
        ],
      );
    }
    if (held != null) {
      return ZafeScreen(
        title: 'Receive',
        children: [
          AlertCard(
            replacedTitle(held),
            body: replacedBody(ref, held),
            onTap: () => context.push('/signers/change/${held.id}'),
          ),
          if (held.canFollow) ...[
            const SizedBox(height: AppSpacing.s),
            ActionButton(
              label: kSwitchLabel,
              onPressed: () async {
                if (!await followChange(context, ref, held)) {
                  throw const UserFacingError(kNotSwitchedYet);
                }
              },
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          if (isOldAddress(held))
            _OldAddress(address)
          else ...[
            FullAddressText(address: address),
            const SizedBox(height: AppSpacing.md),
            CopyButton(
              key: ValueKey(address),
              label: kCopyReplaced,
              text: address,
              variant: AppButtonVariant.secondary,
            ),
          ],
        ],
      );
    }

    final notEveryone = notEveryoneHere(ref);
    final insets = MediaQuery.viewPaddingOf(context).vertical;
    final isShort = MediaQuery.sizeOf(context).height - insets < 700;
    return ZafeScreen(
      title: 'Receive',
      children: [
        if (notEveryone != null) NotEveryoneAlert(notEveryone),
        const SizedBox(height: AppSpacing.md),
        Center(
          child: ScanQr(
            data: address,
            size: isShort ? 244 : 292,
            radius: AppRadii.xLarge,
            semanticsLabel: 'QR code of the vault address',
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Center(
          child: Text(
            ref.watch(activeVaultNameProvider) ?? summary.name,
            textAlign: TextAlign.center,
            style: AppTypography.bodyLarge.copyWith(
              color: colors.text.accent,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xxs),
        Center(
          child: Text(
            compactAddress(address),
            textAlign: TextAlign.center,
            style: AppTypography.labelLarge.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.s),
        Text(
          kAddressIsPublic,
          textAlign: TextAlign.center,
          style: AppTypography.bodySmall.copyWith(color: colors.text.secondary),
        ),
        const _PayingWallets(),
        AppButton(
          expand: true,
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

class _PayingWallets extends StatelessWidget {
  const _PayingWallets();

  @override
  Widget build(BuildContext context) {
    final color = context.colors.text.secondary;
    return Center(
      child: AppTappable(
        semanticsLabel: kPayingWallets,
        onTap: () => unawaited(openPayingWallets()),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.s,
            vertical: AppSpacing.s,
          ),
          child: Text(
            kPayingWallets,
            textAlign: TextAlign.center,
            style: AppTypography.bodySmall.copyWith(
              color: color,
              decoration: TextDecoration.underline,
              decorationColor: color,
            ),
          ),
        ),
      ),
    );
  }
}

class _OldAddress extends StatefulWidget {
  const _OldAddress(this.address);
  final String address;

  @override
  State<_OldAddress> createState() => _OldAddressState();
}

class _OldAddressState extends State<_OldAddress> {
  bool _isOpen = false;

  @override
  Widget build(BuildContext context) {
    final style = AppTypography.labelLarge.copyWith(
      color: context.colors.text.secondary,
    );
    if (_isOpen) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(kOldAddress, style: style),
          const SizedBox(height: AppSpacing.xs),
          FullAddressText(address: widget.address),
        ],
      );
    }
    return AppTappable(
      semanticsLabel: kShowOldAddress,
      onTap: () => setState(() => _isOpen = true),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.s),
        child: Row(
          children: [
            Expanded(child: Text(kShowOldAddress, style: style)),
            AppIcon(
              AppIcons.chevronForward,
              size: 16,
              color: context.colors.icon.muted,
            ),
          ],
        ),
      ),
    );
  }
}
