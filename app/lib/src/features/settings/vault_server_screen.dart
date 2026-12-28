import '../../core/security/desktop_secrets.dart';
import '../../desktop/desk_group.dart';
import '../../desktop/desk_move.dart';
import '../../desktop/desk_onboarding.dart';
import '../../desktop/desktop_kit.dart';
import '../../core/errors/zafe_error_copy.dart'
    show UserFacingError, kVaultJustChanged;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/relay_presets.dart';
import '../../core/formatting/member_label.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/security/unlock_gate.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/action_button.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/mobile/mobile_list_row.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../core/widgets/mobile_text_field.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/relay_move_provider.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../../providers/vault_relay.dart';
import '../../rust/api/vault.dart' as rust;
import '../home/sync_status_screen.dart' show currentSyncFailure;
import '../relay_move/move_link_screens.dart';
import '../relay_move/relay_move_screen.dart';
import 'relay_picker.dart';

part '../../desktop/desk_vault_server.dart';

class VaultServerScreen extends ConsumerStatefulWidget {
  const VaultServerScreen({super.key});

  @override
  ConsumerState<VaultServerScreen> createState() => _VaultServerScreenState();
}

class _VaultServerScreenState extends ConsumerState<VaultServerScreen> {
  RelayCheckResult _result = const RelayCheckResult.checking();
  final _token = TextEditingController();
  final _tokenFocus = FocusNode();

  bool _sawMoving = false;

  @override
  void initState() {
    super.initState();
    final url = ref.read(activeVaultRelayProvider)?.url;
    if (url != null) {
      checkRelayAt(url).then((r) {
        if (mounted) setState(() => _result = r);
      });
    }
    ref.read(relayMoveProvider.notifier).refresh();
  }

  @override
  void dispose() {
    _token.dispose();
    _tokenFocus.dispose();
    super.dispose();
  }

  String get _vaultName =>
      ref.read(activeVaultNameProvider) ??
      ref.read(vaultProvider).summary?.name ??
      'the vault';

  Future<void> _saveToken() async {
    final vault = ref.read(vaultProvider);
    final id = vault.activeId, material = vault.material;
    if (id == null || material == null) return;
    if (!await confirmUnlock(
      context,
      ref,
      reason: 'Confirm it\'s you to save the create token',
      action: 'Confirm',
    )) {
      throw const ActionCancelled();
    }
    final updated = rust.setVaultCreateToken(
      material: material,
      token: _token.text.trim(),
    );
    final isReplaced = await ref
        .read(vaultProvider.notifier)
        .replaceMaterial(id, updated, madeFrom: material);
    if (!isReplaced) throw const UserFacingError(kVaultJustChanged);
    _token.clear();
  }

  Future<void> _move() async {
    final current = ref.read(activeVaultRelayProvider)?.url ?? '';
    final choice = await showRelayPicker(
      context,
      title: 'Move to',
      selectedUrl: current,
      currentUrl: current,
    );
    if (choice == null || !mounted) throw const ActionCancelled();
    if (!await confirmUnlock(
      context,
      ref,
      reason: 'Move $_vaultName to ${relayHost(choice.url)}',
      action: 'Move',
    )) {
      throw const ActionCancelled();
    }
    await ref
        .read(relayMoveProvider.notifier)
        .start(choice.url, token: choice.token);
  }

  Future<void> _nudge(String host, String link) =>
      shareMoveLink(vaultName: _vaultName, host: host, link: link);

  void _deskRefresh() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final relay = ref.watch(activeVaultRelayProvider);
    final view = ref.watch(relayMoveProvider);
    final vault = ref.watch(vaultProvider);
    final names = ref.watch(signerNamesProvider);
    final me = vault.myKeyHex;
    final name =
        ref.watch(activeVaultNameProvider) ?? vault.summary?.name ?? '';
    final status = view.status;
    final down = currentSyncFailure(ref)?.isVaultServerAway ?? false;
    if (relay == null) {
      return isDesktopPlatform
          ? const DeskNothingHere(
              title: 'Server',
              body: 'Couldn\'t read this vault\'s server.',
            )
          : const ZafeScreen(title: 'Server', children: []);
    }
    if (isDesktopPlatform) {
      final members = vault.summary?.members ?? const <String>[];
      return _desk(
        name: name,
        relay: relay,
        view: view,
        isDown: down,
        members: [
          for (final m in [?me, ...members.where((m) => m != me)])
            (
              memberLabel(m, me: me, names: names),
              status?.arrived.contains(m) ?? false,
            ),
        ],
      );
    }

    if (status != null && view.moving) {
      _sawMoving = true;
      final members = vault.summary?.members ?? const <String>[];
      final missing = status.needed - status.arrived.length;
      return ZafeScreen(
        title: 'Server',
        bottom: status.mine
            ? ActionButton(
                label: 'Cancel move',
                variant: AppButtonVariant.ghost,
                errorFallback: 'Couldn\'t cancel. Try again.',
                onPressed: () => ref.read(relayMoveProvider.notifier).cancel(),
              )
            : null,
        children: [
          MoveWaitingRoom(
            vaultName: name,
            host: status.host,
            link: status.link,
            isOldServerDown: down,
            members: [
              for (final m in [?me, ...members.where((m) => m != me)])
                (
                  memberLabel(m, me: me, names: names),
                  status.arrived.contains(m),
                  m == me ? null : () => _nudge(status.host, status.link),
                ),
            ],
            needed: status.needed,
            total: status.members,
            resume: down && missing > 0
                ? paymentsResumeText(missing, status.host)
                : null,
          ),
        ],
      );
    }
    if (status != null && status.switched && status.mine && _sawMoving) {
      return ZafeScreen(
        title: 'Server',
        bottom: AppButton(
          expand: true,
          onPressed: () => context.pop(),
          child: const Text('Done'),
        ),
        children: [
          MovedBody(vaultName: name, host: status.host, link: status.link),
        ],
      );
    }
    return ZafeScreen(
      title: 'Server',
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppButton(
            expand: true,
            variant: AppButtonVariant.secondary,
            onPressed: () => context.push('/vault-server/link'),
            child: const Text(kHaveMoveLink),
          ),
          const SizedBox(height: AppSpacing.xs),
          ActionButton(
            label: 'Move to another server',
            variant: AppButtonVariant.secondary,
            enabled: !view.twoMoves,
            errorFallback: 'Couldn\'t start the move. Try again.',
            onPressed: _move,
          ),
        ],
      ),
      children: [
        VaultServerBody(
          vaultName: name,
          url: relay.url,
          hasCreateToken: relay.hasCreateToken,
          result: _result,
          token: _token,
          tokenFocus: _tokenFocus,
          onTokenChanged: (_) => setState(() {}),
          onSaveToken: _token.text.trim().isEmpty ? null : _saveToken,
          twoMoves: view.twoMoves,
          isDown: down,
          onMoveLink:
              status != null && status.switched && status.relayUrl == relay.url
              ? () => context.push('/vault-server/moved')
              : null,
        ),
      ],
    );
  }
}

class VaultServerBody extends StatelessWidget {
  const VaultServerBody({
    super.key,
    required this.vaultName,
    required this.url,
    required this.hasCreateToken,
    required this.result,
    required this.token,
    required this.tokenFocus,
    this.onTokenChanged,
    this.onSaveToken,
    this.twoMoves = false,
    this.isDown = false,
    this.onMoveLink,
  });

  final bool isDown;
  final VoidCallback? onMoveLink;

  final String vaultName;
  final String url;
  final bool hasCreateToken;
  final RelayCheckResult result;
  final TextEditingController token;
  final FocusNode tokenFocus;
  final ValueChanged<String>? onTokenChanged;
  final Future<void> Function()? onSaveToken;
  final bool twoMoves;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final info = result.info;
    final operator = relayPresetFor(url)?.operator;
    final status = result.checking
        ? 'Checking...'
        : result.tooOld
        ? 'Needs an update'
        : result.error != null
        ? 'Can\'t reach it'
        : 'Connected';
    final secondary = AppTypography.bodyMedium.copyWith(
      color: colors.text.secondary,
    );
    final askToken = !hasCreateToken && (info?.createTokenRequired ?? false);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          child: Column(
            children: [
              DetailRow(label: 'Address', value: relayHost(url)),
              if (operator != null) DetailRow(label: 'Run by', value: operator),
              DetailRow(label: 'Status', value: status),
              if (info != null && !info.tooOld)
                DetailRow(
                  label: 'Notifications',
                  value: info.push ? 'On' : 'Not on this server',
                ),
              if (hasCreateToken)
                const DetailRow(label: 'Create token', value: 'Saved'),
              if (onMoveLink != null)
                MobileListRow(
                  label: 'Move link',
                  showChevron: true,
                  onTap: onMoveLink,
                ),
            ],
          ),
        ),
        if (isDown) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            '$kAskFirst $kMayHaveStarted',
            style: AppTypography.bodyMedium.copyWith(
              color: colors.text.warning,
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.sm),
        Text(
          'Everyone in $vaultName uses this server to work on payments together. '
          'It only sees encrypted messages.',
          style: secondary,
        ),
        if (askToken) ...[
          const SizedBox(height: AppSpacing.md),
          Text(
            'Create token',
            style: AppTypography.labelMedium.copyWith(
              color: colors.text.secondary,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          MobileTextField(
            secret: true,
            controller: token,
            focusNode: tokenFocus,
            hintText: 'Needed to restore the vault here',
            textInputAction: TextInputAction.done,
            inputFormatters: [LengthLimitingTextInputFormatter(200)],
            onChanged: onTokenChanged,
          ),
          const SizedBox(height: AppSpacing.sm),
          ActionButton(
            label: 'Save token',
            doneLabel: 'Saved',
            enabled: onSaveToken != null,
            errorFallback: 'Couldn\'t save the token.',
            onPressed: onSaveToken ?? () async {},
          ),
        ],
        if (twoMoves) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Two moves were found. Ask your group which server to use.',
            style: AppTypography.bodyMedium.copyWith(
              color: colors.text.warning,
            ),
          ),
        ],
      ],
    );
  }
}

class MoveWaitingRoom extends StatelessWidget {
  const MoveWaitingRoom({
    super.key,
    required this.vaultName,
    required this.host,
    required this.members,
    required this.needed,
    required this.total,
    required this.link,
    this.isOldServerDown = false,
    this.resume,
  });

  final String link;
  final bool isOldServerDown;

  final String vaultName;
  final String host;

  final List<(String, bool, VoidCallback?)> members;
  final int needed;
  final int total;

  final String? resume;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final waiting = [
      for (final (label, moved, _) in members)
        if (!moved) label,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MoveHeading('Moving $vaultName to $host'),
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          child: Column(
            children: [
              for (final (label, moved, nudge) in members)
                MobileListRow(
                  leading: AppIcon(
                    moved ? AppIcons.checkCircle : AppIcons.time,
                    size: 20,
                    active: moved,
                    color: moved ? colors.icon.accent : colors.icon.muted,
                  ),
                  label: label,
                  value: moved ? 'Moved' : null,
                  minRowHeight: 48,
                  trailing: moved || nudge == null
                      ? null
                      : AppButton(
                          size: AppButtonSize.small,
                          growWithContent: true,
                          enabledBackgroundColor: colors.background.brandAlpha,
                          enabledLabelColor: colors.text.brand,
                          enabledBorderColor: const Color(0x00000000),
                          onPressed: nudge,
                          child: const Text('Nudge'),
                        ),
                ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          resume ?? switchesWhenText(vaultName, needed, total),
          style: AppTypography.bodyMedium.copyWith(
            color: resume == null ? colors.text.secondary : colors.text.warning,
          ),
        ),
        if (waiting.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            isOldServerDown
                ? 'The old server is down, so they may not see the move in Zafe. '
                      'Send them the link.'
                : 'They see the move in Zafe. Nudge sends one of them the link.',
            style: AppTypography.bodyMedium.copyWith(
              color: colors.text.secondary,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          MoveLinkCard(vaultName: vaultName, host: host, link: link),
          const SizedBox(height: AppSpacing.md),
        ],
      ],
    );
  }
}
