import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/security/desktop_secrets.dart';
import '../../desktop/desk_group.dart';
import '../../desktop/desk_move.dart';
import '../../desktop/desk_onboarding.dart';
import '../../desktop/desktop_kit.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../../core/widgets/copy_button.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile_text_field.dart';
import '../../core/widgets/scan_qr.dart';
import '../../providers/relay_move_provider.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/relay_move.dart' as rust;
import '../../services/invite_links.dart' show moveLinks;
import 'move_link.dart';
import 'relay_move_screen.dart';

const kHaveMoveLink = 'I have a move link';

const _kWhoHasIt =
    'The signer who is moving the vault has it on their Server screen.';

Future<void> shareMoveLink({
  required String vaultName,
  required String host,
  required String link,
}) => SharePlus.instance.share(
  ShareParams(
    text: rust.moveShareText(
      vaultName: vaultName,
      host: host,
      link: sharedMoveLink(link),
    ),
  ),
);

class MoveLinkCard extends StatelessWidget {
  const MoveLinkCard({
    super.key,
    required this.vaultName,
    required this.host,
    required this.link,
  });

  final String vaultName;
  final String host;
  final String link;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shared = sharedMoveLink(link);
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
      child: Column(
        children: [
          Text(
            'Move link',
            style: AppTypography.bodyLarge.copyWith(
              color: colors.text.accent,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            'A signer who hasn\'t moved opens it, or scans it in Zafe: '
            'Settings, Server, $kHaveMoveLink.',
            textAlign: TextAlign.center,
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.secondary,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          ScanQr(
            data: shared,
            size: 240,
            semanticsLabel: 'QR code of the move link',
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  variant: AppButtonVariant.secondary,
                  onPressed: () => shareMoveLink(
                    vaultName: vaultName,
                    host: host,
                    link: link,
                  ),
                  leading: const AppIcon(AppIcons.share, size: 20),
                  child: const Text('Share link'),
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: CopyButton(
                  label: 'Copy',
                  text: shared,
                  variant: AppButtonVariant.secondary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class EnterMoveLinkScreen extends ConsumerStatefulWidget {
  const EnterMoveLinkScreen({super.key});

  @override
  ConsumerState<EnterMoveLinkScreen> createState() =>
      _EnterMoveLinkScreenState();
}

class _EnterMoveLinkScreenState extends ConsumerState<EnterMoveLinkScreen> {
  final _link = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _link.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _take(String text) => setState(() => _link.text = text.trim());

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text case final text? when mounted) _take(text);
  }

  Future<void> _scan() async {
    final scanned = await context.push<String>('/vault-server/link/scan');
    if (scanned == null || !mounted) return;
    _take(scanned);
    _open();
  }

  void _open() {
    final vaults = ref.read(vaultProvider);
    final link = readMoveLink(_link.text);
    if (moveLinkProblem(vaults, link) != null) return;
    _focus.unfocus();
    if (vaultWithId(vaults.vaults, link!.vaultId)!.id == vaults.activeId) {
      context.push(followMovePath(link.link));
    } else {
      moveLinks.value = link.link;
    }
  }

  Widget _actions() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Tooltip(
        message: 'Scan QR code',
        child: AppTappable(
          semanticsLabel: 'Scan QR code',
          onTap: _scan,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Center(
              child: AppIcon(
                AppIcons.qr,
                size: 22,
                color: context.colors.icon.accent,
              ),
            ),
          ),
        ),
      ),
      AppButton(
        variant: AppButtonVariant.secondary,
        size: _isLarge ? AppButtonSize.large : AppButtonSize.mediumLarge,
        onPressed: _paste,
        child: const Text('Paste'),
      ),
    ],
  );

  bool get _isLarge => MediaQuery.textScalerOf(context).scale(10) > 13;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isEmpty = _link.text.trim().isEmpty;
    final link = isEmpty ? null : readMoveLink(_link.text);
    final problem = isEmpty
        ? null
        : moveLinkProblem(ref.watch(vaultProvider), link);
    if (isDesktopPlatform) {
      return DeskColumnPage(
        title: 'Move link',
        sub: _kWhoHasIt,
        children: [
          DeskInput(
            controller: _link,
            focusNode: _focus,
            hint: 'Paste the link',
            autofocus: true,
            invalid: problem != null,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (!isEmpty && problem == null) _open();
            },
          ),
          if (problem != null)
            DeskNote(problem, color: context.desk.destructiveText),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              DeskChip('Paste', onTap: _paste),
              DeskChip('From a QR code', onTap: _scan),
            ],
          ),
          const SizedBox(height: 26),
          Align(
            alignment: Alignment.centerLeft,
            child: DeskButton(
              label: 'Continue',
              large: true,
              onPressed: isEmpty || problem != null ? null : _open,
            ),
          ),
        ],
      );
    }
    return ZafeScreen(
      title: 'Move link',
      bottom: AppButton(
        expand: true,
        onPressed: isEmpty || problem != null ? null : _open,
        child: const Text('Continue'),
      ),
      children: [
        Text(
          _kWhoHasIt,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        MobileTextField(
          controller: _link,
          focusNode: _focus,
          hintText: 'Paste the link',
          onChanged: (_) => setState(() {}),
          trailing: _isLarge ? null : _actions(),
        ),
        if (_isLarge) ...[
          const SizedBox(height: AppSpacing.xs),
          Align(alignment: Alignment.centerLeft, child: _actions()),
        ],
        if (problem != null) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            problem,
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.destructive,
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }
}

class VaultMovedScreen extends ConsumerWidget {
  const VaultMovedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(relayMoveProvider).status;
    final name =
        ref.watch(activeVaultNameProvider) ??
        ref.watch(vaultProvider).summary?.name ??
        '';
    if (isDesktopPlatform) {
      return status == null
          ? DeskColumnPage(
              title: kRelayMoveTitle,
              sub: 'This vault has no move to share.',
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: DeskButton(
                    label: 'Open Server',
                    kind: DeskButtonKind.secondary,
                    onPressed: () => context.go('/vault-server'),
                  ),
                ),
              ],
            )
          : DeskVaultMoved(name: name, host: status.host, link: status.link);
    }
    return ZafeScreen(
      title: kRelayMoveTitle,
      children: [
        if (status != null)
          MovedBody(vaultName: name, host: status.host, link: status.link),
      ],
    );
  }
}
