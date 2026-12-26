import '../../desktop/desk_document.dart' show DeskFact;
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart' show DetailRow;
import '../../rust/api/members.dart' as rust_members;
import '../../core/formatting/member_label.dart' show shortKey;
import '../../core/storage/join_invite.dart';
import '../policy/spending_policy_screen.dart'
    show DeskPolicyRule, PolicyRuleCard;
import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import '../../core/storage/member_names.dart';
import '../../core/storage/my_name.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/storage/old_vault.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/action_button.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../../core/widgets/mobile_text_field.dart';
import '../payments/payment_widgets.dart'
    show InfoStrip, PageNote, kPublicVaultNote;
import '../../providers/vault_provider.dart';
import '../settings/relay_picker.dart' show relayHost;
import '../../rust/api/vault.dart' as rust;
import 'invite_link.dart';
import 'onboarding_art.dart';

import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../desktop/desk_onboarding.dart';
import '../../desktop/desktop_kit.dart';
import '../../desktop/keeper.dart' show ZafeLogoTile;
import '../../rust/api/link.dart' as rust_link;
import '../link/link_records.dart' show kLinkCodeElsewhere;
import 'setup_words.dart';

part '../../desktop/desk_join.dart';

class JoinVaultScreen extends ConsumerStatefulWidget {
  const JoinVaultScreen({super.key, this.initialInvite});

  final String? initialInvite;

  @override
  ConsumerState<JoinVaultScreen> createState() => _JoinVaultScreenState();
}

class _JoinVaultScreenState extends ConsumerState<JoinVaultScreen> {
  final _invite = TextEditingController();
  final _focus = FocusNode();
  final _myName = TextEditingController();
  final _myNameFocus = FocusNode();
  final _deskJoinButton = GlobalKey<DeskActionButtonState>();
  rust.InviteInfo? _info;
  bool _fromLink = false;

  @override
  void initState() {
    super.initState();
    _prefill(widget.initialInvite);
    unawaited(
      MyName.lastUsed().then((n) {
        if (mounted && _myName.text.isEmpty) _myName.text = n;
      }),
    );
  }

  @override
  void didUpdateWidget(JoinVaultScreen old) {
    super.didUpdateWidget(old);
    if (widget.initialInvite != old.initialInvite) {
      _prefill(widget.initialInvite);
      setState(() {});
    }
  }

  void _prefill(String? invite) {
    if (invite == null || invite.isEmpty) return;
    _invite.text = invite;
    _fromLink = true;
    _info = _tryParse(invite);
  }

  static rust.InviteInfo? _tryParse(String text) {
    final invite = extractInvite(text);
    if (invite == null) return null;
    try {
      if (invite.startsWith('zafe-join-v')) {
        final info = rust_members.readJoinInvite(invite: invite);
        return rust.InviteInfo(
          vaultId: info.vaultId,
          name: info.name,
          threshold: info.threshold,
          members: info.members,
          creatorHex: info.proposer,
          relayUrl: info.relayUrl,
          policy: info.policy,
        );
      }
      return rust.parseInvite(invite: invite);
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    _invite.dispose();
    _focus.dispose();
    _myName.dispose();
    _myNameFocus.dispose();
    super.dispose();
  }

  void _parse() {
    _info = _tryParse(_invite.text);
    setState(() {});
  }

  Future<void> _scan() async {
    final scanned = await context.push<String>('/scan-invite');
    if (scanned == null || !mounted) return;
    _invite.text = scanned;
    _fromLink = false;
    _parse();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null) {
      _invite.text = data!.text!.trim();
      _fromLink = false;
      _parse();
    }
  }

  bool _askedName = false;
  final _nameKey = GlobalKey();

  bool get _nameless => _myName.text.trim().isEmpty;

  void _askName(BuildContext button) {
    setState(() => _askedName = true);
    _showName(Scrollable.maybeOf(button)?.position);
  }

  void _showName(ScrollPosition? page) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final field = _nameKey.currentContext;
      if (field != null) {
        unawaited(
          Scrollable.ensureVisible(
            field,
            duration: const Duration(milliseconds: 200),
          ).then((_) {
            if (mounted) _myNameFocus.requestFocus();
          }),
        );
      } else if (page != null && page.pixels > 0) {
        page.jumpTo(math.max(0, page.pixels - page.viewportDimension / 2));
        _showName(page);
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Future<void> _join() async {
    final invite = extractInvite(_invite.text) ?? _invite.text;
    final vaults = ref.read(vaultProvider.notifier);
    if (invite.trim().startsWith('zafe-join-v')) {
      await vaults.joinChange(invite, myName: _myName.text);
    } else {
      await vaults.joinVault(invite, myName: _myName.text);
    }
    if (mounted) context.go('/setup');
  }

  Widget _inviteActions() => Row(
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
        size: MediaQuery.textScalerOf(context).scale(10) > 13
            ? AppButtonSize.large
            : AppButtonSize.mediumLarge,
        onPressed: _paste,
        child: const Text('Paste'),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (isDesktopPlatform) return _desk();
    final colors = context.colors;
    final info = _info;
    final large = MediaQuery.textScalerOf(context).scale(10) > 13;
    return ZafeScreen(
      title: 'Join a vault',
      bottom: info != null && _nameless && !_askedName
          ? Builder(
              builder: (button) => AppButton(
                expand: true,
                onPressed: () => _askName(button),
                child: const Text('Join vault'),
              ),
            )
          : ActionButton(
              label: _nameless && info != null
                  ? 'Join without a name'
                  : 'Join vault',
              enabled: info != null,
              errorFallback: 'Couldn\'t join. Try again.',
              onPressed: _join,
            ),
      children: [
        const OnboardingBanner('join_doorway'),
        const SizedBox(height: AppSpacing.md),
        Text(
          'Invite',
          style: AppTypography.labelMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        MobileTextField(
          secret: true,
          controller: _invite,
          focusNode: _focus,
          hintText: 'Paste the invite or link you received',
          onChanged: (_) {
            _fromLink = false;
            _parse();
          },
          trailing: large ? null : _inviteActions(),
        ),
        if (large) ...[
          const SizedBox(height: AppSpacing.xs),
          Align(alignment: Alignment.centerLeft, child: _inviteActions()),
        ],
        const SizedBox(height: AppSpacing.md),
        if (info != null)
          InviteFacts(
            info,
            isToChange: isJoinInvite(extractInvite(_invite.text) ?? ''),
          )
        else if (_invite.text.trim().isNotEmpty)
          Text(
            rust_link.isLinkCode(text: _invite.text)
                ? kLinkCodeElsewhere
                : oldCodeMessage(_invite.text) ??
                      'This doesn\'t look like a Zafe invite.',
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.destructive,
            ),
          ),
        if (info != null) ...[
          const SizedBox(height: AppSpacing.md),
          Column(
            key: _nameKey,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Your name',
                style: AppTypography.labelMedium.copyWith(
                  color: colors.text.secondary,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              MobileTextField(
                controller: _myName,
                focusNode: _myNameFocus,
                hintText: 'e.g. Alice',
                onChanged: (_) => setState(() {}),
                inputFormatters: [
                  MemberNames.ownName,
                  LengthLimitingTextInputFormatter(MemberNames.maxLength),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              PageNote(
                _askedName && _nameless
                    ? 'Without a name, the others see only a code for you.'
                    : 'The other signers see it.',
                warning: _askedName && _nameless,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          const InfoStrip(kPublicVaultNote, icon: AppIcons.globe),
        ],
        if (info?.policy case final policy?) ...[
          const SizedBox(height: AppSpacing.md),
          PolicyRuleCard(
            policy: policy,
            threshold: info!.threshold,
            members: info.members,
          ),
        ],
        if (info != null && _fromLink) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            kFromALink,
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ],
      ],
    );
  }
}

class InviteFacts extends StatelessWidget {
  const InviteFacts(this.info, {super.key, this.isToChange = false});

  final rust.InviteInfo info;
  final bool isToChange;

  @override
  Widget build(BuildContext context) => MobileSurfaceCard(
    cornerRadius: AppRadii.large,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          info.name,
          style: AppTypography.labelLarge.copyWith(
            color: context.colors.text.accent,
            fontWeight: FontWeight.w600,
          ),
        ),
        for (final (label, value) in inviteFacts(info, isToChange: isToChange))
          DetailRow(label: label, value: value),
      ],
    ),
  );
}

List<(String, String)> inviteFacts(
  rust.InviteInfo info, {
  bool isToChange = false,
}) => [
  ('To send', '${info.threshold} of ${info.members} signers'),
  ('Server', relayHost(info.relayUrl)),
  if (isToChange) ('Invited by', shortKey(info.creatorHex)),
];
