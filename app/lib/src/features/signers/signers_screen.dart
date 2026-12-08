import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/layout/mobile/mobile_top_nav.dart';
import '../../core/layout/mobile/mobile_top_scroll_fade.dart';
import '../../core/formatting/member_label.dart';
import '../../core/security/unlock_gate.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_confirm.dart';
import '../../core/widgets/action_button.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/vault_provider.dart';
import '../../providers/linked_computers_provider.dart';
import '../../rust/api/proposals.dart'
    as rust
    show PendingSeatMove, RepairInfo, RepairRestart;
import '../home/rename_sheet.dart';
import '../../core/widgets/line_icon.dart';
import '../backup/backup_prompt_screen.dart' show backupStatusProvider;
import 'keep_seat.dart';
import '../../core/security/desktop_secrets.dart'
    show isDesktopPlatform, yourDeviceTitle;
import '../../desktop/desk_home.dart' show DeskAsk;
import '../../desktop/desktop_kit.dart';
import '../../desktop/desktop_page.dart';

part '../../desktop/desk_signers.dart';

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
                  MobileSurfaceCard(
                    cornerRadius: AppRadii.large,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$threshold of ${members.length} to send',
                          style: AppTypography.headlineSmall.copyWith(
                            color: colors.text.accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                  for (final m in proposals.pendingSeatMoves) ...[
                    const SizedBox(height: AppSpacing.md),
                    PendingSeatCard(
                      who: memberLabel(m.oldKeyHex, me: me, names: names),
                      mine: m.oldKeyHex == me,
                      canKeep: m.canKeep,
                      left: timeLeft(m.completesAt),
                      keptOn: dayOf(m.keptAt),
                      helped: m.helped.length,
                      helpers: m.helpers.length,
                      stopped: [
                        for (final k in m.stopped)
                          memberLabel(k, me: me, names: names),
                      ],
                      onKeep: m.oldKeyHex == me && m.canKeep
                          ? () => keepMySeatOrThrow(context, ref)
                          : null,
                      onStop: m.helpers.contains(me) && !m.stopped.contains(me)
                          ? () => _stopHelping(
                              context,
                              ref,
                              m.replacement,
                              memberLabel(m.oldKeyHex, me: me, names: names),
                            )
                          : null,
                    ),
                  ],
                  if (proposals.seatFinishing) ...[
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      'Your seat is still finishing on the server.',
                      style: AppTypography.bodySmall.copyWith(
                        color: colors.text.secondary,
                      ),
                    ),
                  ],
                  for (final move in proposals.seatMoves) ...[
                    const SizedBox(height: AppSpacing.md),
                    SeatMoveCard(
                      who: memberLabel(move.oldKeyHex, me: me, names: names),
                      approvals: move.approvals.length,
                      needed: move.needed,
                      keptOn: dayOf(move.keptAt),
                      onApprove:
                          move.oldKeyHex == me || move.approvals.contains(me)
                          ? null
                          : () => context.push(
                              '/replace-signer',
                              extra: (move.oldKeyHex, move.code),
                            ),
                    ),
                  ],
                  for (final r in proposals.repairs)
                    if (r.newKeyHex != me &&
                        (!r.pending ||
                            proposals.pendingSeatMoves.any(
                              (m) =>
                                  m.replacement == r.replacement &&
                                  m.oldKeyHex != me &&
                                  m.completesAt != null &&
                                  timeLeft(m.completesAt) == null,
                            ))) ...[
                      const SizedBox(height: AppSpacing.md),
                      RepairCard(
                        who: memberLabel(r.newKeyHex, me: me, names: names),
                        helpers: [
                          for (final h in r.helpers)
                            (h, memberLabel(h, me: me, names: names)),
                        ],
                        meHelping: r.helpers.contains(me),
                        offers: [
                          for (final x in r.restarts)
                            if (_change(r, x) case (final stalled, final taker))
                              _offer(
                                context,
                                ref,
                                r.replacement,
                                x,
                                stalled,
                                taker,
                                me: me,
                                label: (k) =>
                                    memberLabel(k, me: me, names: names),
                              ),
                        ],
                        onTakeOver: r.restarts.any((x) => x.asked.contains(me))
                            ? null
                            : (stalled, name) => _takeOver(
                                context,
                                ref,
                                r.replacement,
                                stalled,
                                name,
                                me!,
                              ),
                      ),
                    ],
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
                  const SizedBox(height: AppSpacing.md),
                  MobileSurfaceCard(
                    cornerRadius: AppRadii.large,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final m in members)
                          SignerRow(
                            keyHex: m,
                            me: me,
                            name: names.nameOf(m),
                            trailing: backedUp == null
                                ? null
                                : BackupLabel(backedUp: backedUp.contains(m)),
                            onTap: m == me
                                ? () => showMyNameSheet(context, ref)
                                : () => showRenameSignerSheet(context, ref, m),
                          ),
                      ],
                    ),
                  ),
                  if (members.length > 1) ...[
                    const SizedBox(height: AppSpacing.md),
                    AppButton(
                      expand: true,
                      variant: AppButtonVariant.secondary,
                      leading: const AppIcon(AppIcons.renew, size: 20),
                      onPressed: () => context.push('/replace-signer'),
                      child: const Text('Replace a lost device'),
                    ),
                  ],
                  if (vault.canSign) ...[
                    SizedBox(
                      height: members.length > 1 ? AppSpacing.s : AppSpacing.md,
                    ),
                    AppButton(
                      expand: true,
                      variant: AppButtonVariant.secondary,
                      leading: const AppIcon(AppIcons.monitor, size: 20),
                      onPressed: () => context.push('/linked-computers'),
                      child: Text(
                        ref.watch(linkedComputersProvider).anyLinked
                            ? 'Linked computer'
                            : 'Link a computer',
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

Future<void> _stopHelping(
  BuildContext context,
  WidgetRef ref,
  BigInt replacement,
  String who,
) async {
  final ok = await showAppConfirm(
    context,
    title: 'Stop helping move $who\'s seat?',
    body:
        'Only if $who says they didn\'t lose their device. You can\'t help this move again.',
    confirmLabel: 'Stop helping',
  );
  if (!ok || !context.mounted) throw const ActionCancelled();
  if (!await confirmUnlock(
    context,
    ref,
    reason: 'Stop helping this move',
    action: 'Stop helping',
  )) {
    throw const ActionCancelled();
  }
  await ref.read(proposalsProvider.notifier).stopHelping(replacement);
}

(String, String)? _change(rust.RepairInfo r, rust.RepairRestart x) {
  final leaving = r.helpers.where((h) => !x.helpers.contains(h)).toList();
  final taking = x.helpers.where((h) => !r.helpers.contains(h)).toList();
  return leaving.length == 1 && taking.length == 1
      ? (leaving.single, taking.single)
      : null;
}

RepairOffer _offer(
  BuildContext context,
  WidgetRef ref,
  BigInt replacement,
  rust.RepairRestart x,
  String stalled,
  String taker, {
  required String? me,
  required String Function(String keyHex) label,
}) {
  final waiting = x.helpers
      .where((h) => !x.asked.contains(h))
      .map((h) => h == me ? 'you' : label(h));
  return (
    text: taker == me
        ? 'You offered to help instead of ${label(stalled)}.'
        : '${label(taker)} offers to help instead of ${label(stalled)}.',
    waitingFor: waiting.isEmpty ? null : waiting.join(' and '),
    onAgree: x.helpers.contains(me) && !x.asked.contains(me)
        ? () => _agree(context, ref, replacement, stalled, taker, label)
        : null,
  );
}

Future<void> _takeOver(
  BuildContext context,
  WidgetRef ref,
  BigInt replacement,
  String stalled,
  String name,
  String me,
) async {
  final ok = await showAppConfirm(
    context,
    title: 'Help instead of $name?',
    body:
        '$yourDeviceTitle takes $name\'s place once the other helpers agree, and the rebuild '
        'starts over. Only do this if $name can\'t open Zafe for a while.',
    confirmLabel: 'Help instead',
    destructive: false,
  );
  if (!ok || !context.mounted) throw const ActionCancelled();
  if (!await confirmUnlock(
    context,
    ref,
    reason: 'Help rebuild a key',
    action: 'Help instead',
  )) {
    throw const ActionCancelled();
  }
  await ref
      .read(proposalsProvider.notifier)
      .retryRepair(replacement, stalled, me);
}

Future<void> _agree(
  BuildContext context,
  WidgetRef ref,
  BigInt replacement,
  String stalled,
  String taker,
  String Function(String keyHex) label,
) async {
  final ok = await showAppConfirm(
    context,
    title: 'Let ${label(taker)} help?',
    body:
        'The rebuild starts over with ${label(taker)} instead of ${label(stalled)}. '
        'Only agree if ${label(stalled)} can\'t open Zafe for a while.',
    confirmLabel: 'Agree',
    destructive: false,
  );
  if (!ok || !context.mounted) throw const ActionCancelled();
  if (!await confirmUnlock(
    context,
    ref,
    reason: 'Help rebuild a key',
    action: 'Agree',
  )) {
    throw const ActionCancelled();
  }
  await ref
      .read(proposalsProvider.notifier)
      .retryRepair(replacement, stalled, taker);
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

class BackupLabel extends StatelessWidget {
  const BackupLabel({super.key, required this.backedUp});

  final bool backedUp;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Text(
      backedUp ? 'Backed up' : 'No backup',
      style: AppTypography.bodySmall.copyWith(
        color: backedUp ? colors.text.muted : colors.text.warning,
      ),
    );
  }
}

class SeatMoveCard extends StatelessWidget {
  const SeatMoveCard({
    super.key,
    required this.who,
    required this.approvals,
    required this.needed,
    this.keptOn,
    this.onApprove,
  });

  final String who;
  final int approvals;
  final int needed;

  final String? keptOn;

  final VoidCallback? onApprove;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AppIcon(AppIcons.renew, size: 22, color: colors.icon.accent),
              const SizedBox(width: AppSpacing.s),
              Expanded(
                child: Text(
                  '$who is moving to a new device',
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.accent,
                  ),
                ),
              ),
            ],
          ),
          if (keptOn case final day?) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              'The old device said it still has this seat on $day: call $who first.',
              style: AppTypography.bodySmall.copyWith(
                color: colors.text.warning,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.xs),
          Text(
            onApprove == null
                ? 'Approvals: $approvals of $needed.'
                : 'Approvals: $approvals of $needed. Compare safety words with $who '
                      'before approving.',
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.secondary,
            ),
          ),
          if (onApprove != null) ...[
            const SizedBox(height: AppSpacing.s),
            SizedBox(
              width: double.infinity,
              child: AppButton(
                expand: true,
                size: AppButtonSize.medium,
                onPressed: onApprove,
                child: const Text('Check and approve'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class PendingSeatCard extends StatelessWidget {
  const PendingSeatCard({
    super.key,
    required this.who,
    required this.mine,
    required this.canKeep,
    required this.left,
    required this.helped,
    required this.helpers,
    this.stopped = const [],
    this.keptOn,
    this.onKeep,
    this.onStop,
  });

  final String who;

  final bool mine;
  final bool canKeep;

  final String? left;
  final int helped;
  final int helpers;
  final String? keptOn;

  final List<String> stopped;
  final Future<void> Function()? onKeep;

  final Future<void> Function()? onStop;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final when = left == null ? 'soon' : 'in $left';
    final text = mine
        ? canKeep
              ? 'Every approval is in. It moves $when unless you keep it.'
              : 'You kept it on $keptOn; your co-signers asked again. Call them.'
        : canKeep
        ? 'Every approval is in. It moves $when unless their old device keeps it. '
              'Helpers done: $helped of $helpers.'
        : 'Asked again after the old device kept it on $keptOn. It moves $when. '
              'Helpers done: $helped of $helpers.';
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AppIcon(AppIcons.renew, size: 22, color: colors.icon.accent),
              const SizedBox(width: AppSpacing.s),
              Expanded(
                child: Text(
                  mine
                      ? 'Your seat is moving to a new device'
                      : '$who is moving to a new device',
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.accent,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            text,
            style: AppTypography.bodySmall.copyWith(
              color: mine ? colors.text.warning : colors.text.secondary,
            ),
          ),
          for (final who in stopped) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              '$who stopped helping',
              style: AppTypography.bodySmall.copyWith(
                color: colors.text.warning,
              ),
            ),
          ],
          if (onStop != null) ...[
            const SizedBox(height: AppSpacing.s),
            SizedBox(
              width: double.infinity,
              child: ActionButton(
                label: 'Stop helping',
                doneLabel: 'Stopped',
                variant: AppButtonVariant.secondary,
                size: AppButtonSize.medium,
                errorFallback: 'Couldn\'t stop. Try again.',
                onPressed: onStop!,
              ),
            ),
          ],
          if (onKeep != null) ...[
            const SizedBox(height: AppSpacing.s),
            SizedBox(
              width: double.infinity,
              child: ActionButton(
                label: 'Keep my seat',
                doneLabel: 'Kept',
                size: AppButtonSize.medium,
                errorFallback: 'Couldn\'t keep your seat. Try again.',
                onPressed: onKeep!,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

typedef RepairOffer = ({
  String text,
  String? waitingFor,
  Future<void> Function()? onAgree,
});

class RepairCard extends StatelessWidget {
  const RepairCard({
    super.key,
    required this.who,
    required this.helpers,
    required this.meHelping,
    this.offers = const [],
    this.onTakeOver,
  });

  final String who;

  final List<(String, String)> helpers;
  final bool meHelping;
  final List<RepairOffer> offers;
  final Future<void> Function(String stalled, String name)? onTakeOver;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final names = helpers.map((h) => h.$2).join(' and ');
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AppIcon(AppIcons.key, size: 22, color: colors.icon.accent),
              const SizedBox(width: AppSpacing.s),
              Expanded(
                child: Text(
                  'Rebuilding $who\'s key',
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.accent,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            meHelping
                ? '$yourDeviceTitle is a helper, with $names. It does its part whenever '
                      'Zafe runs.'
                : '$names rebuild it on $who\'s new device when they open Zafe. If '
                      'one can\'t for a while, help in their place.',
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.secondary,
            ),
          ),
          for (final o in offers) ...[
            const SizedBox(height: AppSpacing.s),
            Text(
              o.waitingFor == null
                  ? o.text
                  : '${o.text} Waiting for ${o.waitingFor} to agree.',
              style: AppTypography.bodySmall.copyWith(
                color: colors.text.secondary,
              ),
            ),
            if (o.onAgree != null) ...[
              const SizedBox(height: AppSpacing.xs),
              SizedBox(
                width: double.infinity,
                child: ActionButton(
                  label: 'Agree',
                  variant: AppButtonVariant.secondary,
                  size: AppButtonSize.medium,
                  errorFallback: 'Couldn\'t agree. Try again.',
                  onPressed: o.onAgree!,
                ),
              ),
            ],
          ],
          if (!meHelping && onTakeOver != null)
            for (final (key, name) in helpers) ...[
              const SizedBox(height: AppSpacing.s),
              SizedBox(
                width: double.infinity,
                child: ActionButton(
                  label: 'Help instead of $name',
                  variant: AppButtonVariant.secondary,
                  size: AppButtonSize.medium,
                  errorFallback: 'Couldn\'t start over. Try again.',
                  onPressed: () => onTakeOver!(key, name),
                ),
              ),
            ],
        ],
      ),
    );
  }
}
