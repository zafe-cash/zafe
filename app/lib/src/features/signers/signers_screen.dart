import 'dart:math' as math;

import '../../core/widgets/app_menu.dart';
import '../../core/widgets/app_tappable.dart';
import '../../providers/member_changes_provider.dart';
import '../../core/formatting/chain_day.dart';
import '../../providers/chain_clock_provider.dart';
import '../home/server_trust.dart' show longUnheard;
import '../payments/payment_widgets.dart';
import 'join_change_screen.dart' show notASignerYet;
import 'change_model.dart';
import 'change_screens.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/layout/mobile/mobile_top_nav.dart';
import '../../core/layout/mobile/mobile_top_scroll_fade.dart';
import '../../core/formatting/member_label.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/vault_provider.dart';
import '../../providers/linked_computers_provider.dart';
import '../home/rename_sheet.dart';
import '../../core/widgets/line_icon.dart';
import '../backup/backup_prompt_screen.dart' show backupStatusProvider;
import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../desktop/desk_dial.dart' show DeskTone;
import '../../desktop/desk_document.dart';
import '../../desktop/desk_scene.dart';
import '../../desktop/desktop_kit.dart';
import '../../desktop/desktop_frame.dart' show DeskNewPayment;
import '../../rust/api/members.dart' show MemberChangeInfo;

part '../../desktop/desk_signers.dart';

String whoCanSend(int threshold, int members) => threshold >= members
    ? 'All $members must approve to send'
    : 'Any $threshold of these $members can send';

String linkComputerLabel(int linked) => switch (linked) {
  0 => 'Link a computer',
  1 => 'Linked computer',
  _ => 'Linked computers',
};

class SignersScreen extends ConsumerWidget {
  const SignersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (isDesktopPlatform) return const _DeskSigners();
    final colors = context.colors;
    final vault = ref.watch(vaultProvider);
    final summary = vault.summary;
    if (summary == null) return const SizedBox.shrink();
    final names = ref.watch(signerNamesProvider);
    final me = vault.myKeyHex;
    final threshold = summary.threshold;
    final members = summary.members;
    final proposals = ref.watch(proposalsProvider);
    final backedUp = proposals.loaded ? proposals.backedUp : null;
    final iNeedBackup = ref.watch(backupStatusProvider).value == false;
    final held = ref
        .watch(memberChangesProvider)
        .changes
        .any(changeHoldsPayments);
    final notYet = notASignerYet(ref);
    final now = ref.watch(nowProvider)();
    final live = [
      for (final c in ref.watch(memberChangesProvider).changes)
        if (changeLive(c)) c,
    ];

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          const MobileTopNav.back(title: 'Signers'),
          Expanded(
            child: MobileTopScrollFade(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
                children: [
                  for (final change in live) ...[
                    AppTappable(
                      onTap: () => context.push('/signers/change/${change.id}'),
                      child: InfoStrip(
                        changeHeadline(changeInputOf(ref, change)),
                        body: changeCard(changeInputOf(ref, change))?.title,
                        icon: AppIcons.users,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                  ],
                  Text(
                    whoCanSend(threshold, members.length),
                    style: AppTypography.labelLarge.copyWith(
                      color: colors.text.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.s),
                  MobileSurfaceCard(
                    cornerRadius: AppRadii.large,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final m in members)
                          _MenuRow(
                            keyHex: m,
                            me: me,
                            name: names.nameOf(m),
                            note: SignerNote(
                              hasNoBackup:
                                  backedUp != null &&
                                  members.any(backedUp.contains) &&
                                  !backedUp.contains(m),
                              unheardSince: m == me
                                  ? null
                                  : longUnheard(proposals.contact, m, now),
                            ),
                            onTap: m == me
                                ? () => showMyNameSheet(context, ref)
                                : null,
                            menu: m == me || !vault.canSign || notYet
                                ? null
                                : [
                                    AppMenuItem(
                                      label: 'Rename',
                                      icon: AppIcons.edit,
                                      onTap: () => showRenameSignerSheet(
                                        context,
                                        ref,
                                        m,
                                      ),
                                    ),
                                    if (!held) ...[
                                      AppMenuItem(
                                        label: 'Lost or new device',
                                        icon: AppIcons.renew,
                                        onTap: () => context.push(
                                          '/signers/change?leave=$m&join=1&phone=1',
                                        ),
                                      ),
                                      AppMenuItem(
                                        label: 'Replace',
                                        icon: AppIcons.users,
                                        onTap: () => context.push(
                                          '/signers/change?leave=$m&join=1',
                                        ),
                                      ),
                                      if (members.length > 2)
                                        AppMenuItem(
                                          label: 'Remove',
                                          icon: AppIcons.cross,
                                          destructive: true,
                                          onTap: () => context.push(
                                            '/signers/change?leave=$m',
                                          ),
                                        ),
                                    ],
                                  ],
                          ),
                      ],
                    ),
                  ),
                  if (backedUp != null) ...[
                    const SizedBox(height: AppSpacing.md),
                    BackupHealthCard(
                      signers: members.length,
                      threshold: threshold,
                      backedUp: members.where(backedUp.contains).length,
                      onBackUp: iNeedBackup
                          ? () => context.push('/export')
                          : null,
                    ),
                  ],
                  if (vault.canSign && !held && !notYet) ...[
                    const SizedBox(height: AppSpacing.md),
                    AppButton(
                      expand: true,
                      variant: AppButtonVariant.secondary,
                      leading: const AppIcon(AppIcons.plus, size: 20),
                      onPressed: () => context.push('/signers/change?join=1'),
                      child: const Text('Add a signer'),
                    ),
                  ],
                  if (vault.canSign && !notYet) ...[
                    const SizedBox(height: AppSpacing.xs),
                    AppButton(
                      expand: true,
                      variant: AppButtonVariant.secondary,
                      leading: const AppIcon(AppIcons.monitor, size: 20),
                      onPressed: () => context.push('/linked-computers'),
                      child: Text(
                        linkComputerLabel(
                          ref.watch(linkedComputersProvider).linkedCount,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

@visibleForTesting
String backupHealthText({
  required int signers,
  required int threshold,
  required int backedUp,
}) {
  final missing = signers - backedUp;
  final spare = signers - threshold;
  final String body;
  if (missing <= 0) {
    body = 'Every signer has saved a backup of their key.';
  } else if (missing <= spare) {
    body =
        '${missing == 1 ? '1 signer hasn\'t' : '$missing signers haven\'t'} saved '
        'a backup yet. The vault keeps working if up to $spare '
        '${spare == 1 ? 'signer loses their device' : 'signers lose their devices'}, '
        'but each loss without a backup uses up that margin.';
  } else {
    final who = missing == 1 ? '1 signer hasn\'t' : '$missing signers haven\'t';
    final loss = spare == 0
        ? (missing == 1
              ? 'If they lose their device'
              : 'If any of them loses their device')
        : 'If more than $spare of '
              '${spare == 1 ? 'them loses their device' : 'them lose their devices'}';
    body = '$who saved a backup yet. $loss, the funds are lost for good.';
  }
  return body;
}

class BackupHealthCard extends StatelessWidget {
  const BackupHealthCard({
    super.key,
    required this.signers,
    required this.threshold,
    required this.backedUp,
    this.onBackUp,
  });

  final VoidCallback? onBackUp;

  final int signers;
  final int threshold;
  final int backedUp;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final ok = backedUp >= signers;
    final body = backupHealthText(
      signers: signers,
      threshold: threshold,
      backedUp: backedUp,
    );
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LineIcon(
            size: 22,
            line: AppTypography.labelLarge,
            icon: AppIcon(
              ok ? AppIcons.checkCircle : AppIcons.warningCircle,
              size: 22,
              color: ok ? colors.icon.accent : colors.icon.warning,
            ),
          ),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Backups: $backedUp of $signers',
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
                if (onBackUp != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  AppButton(
                    size: AppButtonSize.medium,
                    onPressed: onBackUp,
                    child: const Text('Back up now'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class SignerNote extends StatelessWidget {
  const SignerNote({super.key, this.hasNoBackup = false, this.unheardSince});
  final bool hasNoBackup;
  final DateTime? unheardSince;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (hasNoBackup)
        Text(
          'No backup',
          style: AppTypography.bodySmall.copyWith(
            color: context.colors.text.warning,
          ),
        ),
      if (unheardSince case final at?)
        Text(
          'Last seen ${dayOf(at)}',
          style: AppTypography.bodySmall.copyWith(
            color: context.colors.text.muted,
          ),
        ),
    ],
  );
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.keyHex,
    required this.me,
    required this.name,
    this.note,
    this.onTap,
    this.menu,
  });
  final String keyHex;
  final String? me;
  final String? name;
  final Widget? note;
  final VoidCallback? onTap;
  final List<AppMenuItem>? menu;

  @override
  Widget build(BuildContext context) {
    final items = menu;
    if (items == null) {
      return SignerRow(
        keyHex: keyHex,
        me: me,
        name: name,
        note: note,
        action: onTap == null ? null : AppIcons.edit,
        onTap: onTap,
      );
    }
    return AppMenu(
      items: items,
      builder: (context, open) => SignerRow(
        keyHex: keyHex,
        me: me,
        name: name,
        note: note,
        action: AppIcons.more,
        onTap: open,
      ),
    );
  }
}
