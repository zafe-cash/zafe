import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/storage/member_names.dart';
import '../../core/errors/sync_failure.dart'
    show kServerBusyBody, kServerBusyTitle;
import '../../core/errors/zafe_error_copy.dart';
import '../../core/formatting/member_label.dart';
import '../../core/layout/mobile/seen_gate.dart';
import '../../core/layout/detail_pane.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/security/unlock_gate.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/action_button.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_loading_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../../core/widgets/copy_button.dart';
import '../../core/widgets/dot_qr_shape.dart';
import '../../core/widgets/mobile/mobile_address_verify_sheet.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../core/widgets/point_row.dart';
import '../../providers/chain_clock_provider.dart';
import '../../providers/member_changes_provider.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/quiet_changes_provider.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/error.dart';
import '../../rust/api/members.dart' as rust;
import '../home/rename_sheet.dart' show showRenameSignerSheet;
import '../payments/payment_widgets.dart';
import '../proposals/proposal_timeline.dart';
import '../vaults/vault_actions.dart';
import '../../rust/api/vault_ops.dart' show ProposalInfo, ProposalStage;
import '../payments/payment_acts.dart' show kApprovalStands, kNoUndo;
import 'change_model.dart';
import 'safety_words.dart';

ChangeInput changeInputOf(
  WidgetRef ref,
  rust.MemberChangeInfo change, {
  bool read = false,
}) {
  T of<T>(Provider<T> provider) =>
      read ? ref.read(provider) : ref.watch(provider);
  final vault = read ? ref.read(vaultProvider) : ref.watch(vaultProvider);
  return ChangeInput(
    change: change,
    me: vault.myKeyHex,
    names: of(signerNamesProvider),
    clock: of(chainClockProvider),
    vaultName:
        of(activeVaultNameProvider) ?? vault.summary?.name ?? 'the vault',
  );
}

class ChangeWatch extends ConsumerStatefulWidget {
  const ChangeWatch({super.key});

  @override
  ConsumerState<ChangeWatch> createState() => _ChangeWatchState();
}

class _ChangeWatchState extends ConsumerState<ChangeWatch> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (ref.read(memberChangesProvider).changes.any(changeWaitsForPhones)) {
        ref.read(memberChangesProvider.notifier).refreshSoon();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class SwitchedCard extends ConsumerWidget {
  const SwitchedCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final past = ref.watch(pastChangesProvider).value ?? const <PastChange>[];
    final latest = past.where((c) => !c.seen).firstOrNull;
    if (latest == null) return const SizedBox.shrink();
    final actions = ref.read(memberChangeActionsProvider);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: MobileSurfaceCard(
        cornerRadius: AppRadii.large,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NextLine(
              'Signers changed',
              body:
                  '${latest.text.isEmpty ? '' : '${latest.text}. '}The vault has a new address. Give it to whoever pays you.',
              icon: AppIcons.checkCircle,
            ),
            const SizedBox(height: AppSpacing.s),
            AppButton(
              expand: true,
              onPressed: () {
                unawaited(actions.seenSwitch());
                context.push('/receive');
              },
              child: const Text('Show the new address'),
            ),
            const SizedBox(height: AppSpacing.xs),
            AppButton(
              expand: true,
              variant: AppButtonVariant.ghost,
              onPressed: () => unawaited(actions.seenSwitch()),
              child: const Text('Got it'),
            ),
          ],
        ),
      ),
    );
  }
}

Future<bool> followChange(
  BuildContext context,
  WidgetRef ref,
  rust.MemberChangeInfo change,
) async {
  if (!await confirmUnlock(
    context,
    ref,
    reason: kSwitchLabel,
    action: 'Switch',
  )) {
    throw const ActionCancelled();
  }
  final summary = changeHeadline(
    ChangeInput(
      change: change,
      me: ref.read(vaultProvider).myKeyHex,
      names: ref.read(signerNamesProvider),
      clock: null,
    ),
  );
  return ref.read(memberChangeActionsProvider).follow(summary: summary);
}

const kNotSwitchedYet = 'Not yet. Try again in a few minutes.';

class MovedCard extends ConsumerStatefulWidget {
  const MovedCard({super.key, required this.change});
  final rust.MemberChangeInfo change;

  @override
  ConsumerState<MovedCard> createState() => _MovedCardState();
}

class _MovedCardState extends ConsumerState<MovedCard> {
  String? _note;

  Future<void> _follow() async {
    if (!await followChange(context, ref, widget.change)) {
      if (mounted) setState(() => _note = kNotSwitchedYet);
      throw const ActionCancelled();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.change;
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTappable(
            onTap: () => context.push('/signers/change/${c.id}'),
            child: NextLine(
              kMovedTitle,
              body: _note ?? payAgainLine(changeInputOf(ref, c)),
              icon: AppIcons.checkCircle,
            ),
          ),
          if (c.canFollow) ...[
            const SizedBox(height: AppSpacing.s),
            ActionButton(
              label: kSwitchLabel,
              doneLabel: 'Switched',
              onPressed: _follow,
            ),
          ],
        ],
      ),
    );
  }
}

class LeftCard extends ConsumerWidget {
  const LeftCard({super.key, required this.change});
  final rust.MemberChangeInfo change;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = changePage(changeInputOf(ref, change));
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTappable(
            onTap: () => context.push('/signers/change/${change.id}'),
            child: NextLine(
              model.headline,
              body: [model.sub, ?model.stripBody].join('\n'),
              icon: AppIcons.users,
            ),
          ),
          const SizedBox(height: AppSpacing.s),
          AppButton(
            expand: true,
            variant: AppButtonVariant.secondary,
            onPressed: () => removeLeftVault(context, ref),
            child: Text(model.primary!.label),
          ),
        ],
      ),
    );
  }
}

void removeLeftVault(BuildContext context, WidgetRef ref) {
  final vault = ref.read(vaultProvider);
  final left = ref
      .read(memberChangesProvider)
      .changes
      .where((c) => c.action == rust.MemberChangeAction.left)
      .firstOrNull;
  unawaited(
    confirmRemoveVault(
      context,
      ref,
      vaultId: vault.activeId!,
      name: vault.summary?.name ?? 'this vault',
      body:
          'This deletes your key from this phone. ${left?.lateCoinsCanFollow ?? false ? 'The others don\'t need it any more.' : 'Money sent to the old address may need it: keep your backup.'}',
    ),
  );
}

class Blockers extends ConsumerWidget {
  const Blockers({
    super.key,
    required this.items,
    required this.approvals,
    required this.title,
  });
  final String title;
  final List<rust.MemberChangeBlocker> items;
  final int approvals;

  Future<void> _combine(BuildContext context, WidgetRef ref) async {
    if (!await confirmUnlock(
      context,
      ref,
      reason: 'Combine the small amounts',
      action: 'Combine',
    )) {
      throw const ActionCancelled();
    }
    final payments = await ref.read(memberChangeActionsProvider).combine();
    if (context.mounted && payments.isNotEmpty) {
      openProposal(context, payments.first);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clock = ref.watch(chainClockProvider);
    final proposals = ref.watch(proposalsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(title),
        for (final item in items) ...[
          const SizedBox(height: AppSpacing.s),
          Builder(
            builder: (context) {
              final line = blockerLine(
                item,
                clock: clock,
                approvals: approvals,
              );
              final opens =
                  line.act == BlockerAct.openPayment &&
                  proposals.byId(item.id) != null;
              final strip = MustSee(
                what: line.title,
                child: InfoStrip(
                  line.title,
                  body: line.body,
                  icon: line.waits ? AppIcons.time : AppIcons.warningCircle,
                ),
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  opens
                      ? AppTappable(
                          onTap: () => openProposal(context, item.id),
                          child: strip,
                        )
                      : strip,
                  if (line.act == BlockerAct.combine) ...[
                    const SizedBox(height: AppSpacing.xs),
                    ActionButton(
                      label: 'Combine the small amounts',
                      variant: AppButtonVariant.secondary,
                      resetAfterDone: true,
                      onPressed: () => _combine(context, ref),
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}

const kKnowFirst = 'Know this first';

String newPhoneOf(String name) => 'New phone for $name';

class GroupLabel extends StatelessWidget {
  const GroupLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: AppTypography.labelLarge.copyWith(
      color: context.colors.text.accent,
      fontWeight: FontWeight.w600,
    ),
  );
}

class StuckMoney extends ConsumerWidget {
  const StuckMoney({super.key, required this.stuck});
  final List<rust.LateCoinsInfo> stuck;

  Future<void> _move(BuildContext context, WidgetRef ref) async {
    if (!await confirmUnlock(
      context,
      ref,
      reason: 'Move this money to the vault',
      action: 'Move',
    )) {
      throw const ActionCancelled();
    }
    final payments = await ref.read(memberChangeActionsProvider).moveLate();
    if (context.mounted && payments.isNotEmpty) {
      openProposal(context, payments.first);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final changes = ref.watch(memberChangesProvider);
    final lines = stuckLines(
      stuck,
      late: changes.late,
      canMove: !changes.changes.any(changeHoldsPayments),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final line in lines) ...[
          const SizedBox(height: AppSpacing.s),
          AlertCard(
            line.title,
            body: '${line.body}\n${compactAddress(line.address)}',
            onTap: () => showMobileAddressVerifySheet(
              context,
              title: 'Old address',
              address: line.address,
            ),
          ),
          if (line.offer == StuckOffer.openMove) ...[
            const SizedBox(height: AppSpacing.xs),
            AppButton(
              expand: true,
              variant: AppButtonVariant.secondary,
              onPressed: () => openProposal(context, line.movePayment!),
              child: const Text('Open its move'),
            ),
          ],
        ],
        if (lines.any((line) => line.offer == StuckOffer.move)) ...[
          const SizedBox(height: AppSpacing.xs),
          ActionButton(
            label: 'Move it first',
            variant: AppButtonVariant.secondary,
            resetAfterDone: true,
            errorFallback: 'Couldn\'t move it.',
            onPressed: () => _move(context, ref),
          ),
        ],
      ],
    );
  }
}

class ChangePlanScreen extends ConsumerStatefulWidget {
  const ChangePlanScreen({
    super.key,
    this.leaving = const [],
    this.joining = 0,
    this.samePerson = false,
  });
  final List<String> leaving;
  final int joining;
  final bool samePerson;

  @override
  ConsumerState<ChangePlanScreen> createState() => _ChangePlanState();
}

class _ChangePlanState extends ConsumerState<ChangePlanScreen> {
  int? _threshold;
  rust.MemberChangeProposed? _proposed;

  ChangePlan _plan(int threshold) => (
    leaving: widget.leaving.join(','),
    joining: widget.joining,
    threshold: threshold,
  );

  Future<void> _propose(int threshold) async {
    if (!await confirmUnlock(
      context,
      ref,
      reason: 'Propose this change of signers',
      action: 'Propose',
    )) {
      throw const ActionCancelled();
    }
    try {
      _proposed = await ref
          .read(memberChangeActionsProvider)
          .propose(
            leaving: widget.leaving,
            joining: widget.joining,
            threshold: threshold,
          );
    } on ZafeError catch (e) {
      if (e.kind != ZafeErrorKind.paymentsInTheWay) rethrow;
      ref.invalidate(changePreviewProvider(_plan(threshold)));
      throw const ActionCancelled();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final vault = ref.watch(vaultProvider);
    final summary = vault.summary;
    if (summary == null) {
      return const ZafeScreen(title: 'Signers', children: []);
    }
    final names = ref.watch(signerNamesProvider);
    final me = vault.myKeyHex;
    final n = summary.members.length - widget.leaving.length + widget.joining;
    final k = (_threshold ?? summary.threshold).clamp(2, n < 2 ? 2 : n);
    final found = ref.watch(changePreviewProvider(_plan(k)));
    final preview = found.value;
    ref.listen(memberChangesProvider, (before, now) {
      if (before != null && !identical(before.late, now.late)) {
        ref.invalidate(changePreviewProvider(_plan(k)));
      }
    });
    final blocked = preview?.blockers.isNotEmpty ?? false;
    final title = widget.leaving.isEmpty
        ? 'Add a signer'
        : widget.joining == 0
        ? 'Remove ${memberLabel(widget.leaving.first, me: me, names: names)}'
        : widget.samePerson
        ? newPhoneOf(memberLabel(widget.leaving.first, me: me, names: names))
        : 'Replace ${memberLabel(widget.leaving.first, me: me, names: names)}';
    final leaver = widget.samePerson && widget.leaving.isNotEmpty
        ? memberLabel(widget.leaving.first, me: me, names: names)
        : null;
    Widget stepButton(String icon, VoidCallback? onTap) => AppButton(
      size: AppButtonSize.medium,
      variant: AppButtonVariant.secondary,
      onPressed: onTap,
      child: AppIcon(icon, size: 18),
    );
    return ZafeScreen(
      title: title,
      commits: true,
      bottom: n < 2
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ActionButton(
                  label: widget.joining > 0 ? 'Propose and invite' : 'Propose',
                  doneLabel: 'Proposed',
                  enabled: preview != null && !blocked,
                  afterSeen: true,
                  onPressed: () => _propose(k),
                  onDone: () {
                    final proposed = _proposed;
                    if (!mounted || proposed == null) return;
                    context.pushReplacement(
                      proposed.invite == null
                          ? '/signers/change/${proposed.id}'
                          : '/signers/change/${proposed.id}/invite?new=1${widget.samePerson ? '&phone=1' : ''}',
                    );
                  },
                ),
              ],
            ),
      children: [
        if (widget.leaving.isNotEmpty)
          MobileSurfaceCard(
            cornerRadius: AppRadii.large,
            child: Column(
              children: [
                for (final key in widget.leaving)
                  MustSee(
                    what: key,
                    child: SignerRow(
                      keyHex: key,
                      me: me,
                      name: names.nameOf(key),
                      trailing: SignerTag(
                        label: leaver == null ? 'Leaves' : 'Old phone',
                        color: colors.text.secondary,
                        background: colors.background.neutralSubtleOpacity,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (widget.joining > 0) ...[
          const SizedBox(height: AppSpacing.s),
          MobileSurfaceCard(
            cornerRadius: AppRadii.large,
            child: Row(
              children: [
                AppIcon(AppIcons.user, size: 20, color: colors.icon.brand),
                const SizedBox(width: AppSpacing.s),
                Expanded(
                  child: Text(
                    leaver != null
                        ? '$leaver joins again on the new phone, with an invite'
                        : widget.joining == 1
                        ? 'A new signer joins with an invite'
                        : '${widget.joining} new signers join with an invite',
                    style: AppTypography.labelLarge.copyWith(
                      color: colors.text.accent,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.s),
        MustSee(
          what: (k, n),
          child: MobileSurfaceCard(
            cornerRadius: AppRadii.large,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '$k of $n to send',
                    style: AppTypography.labelLarge.copyWith(
                      color: colors.text.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                stepButton(
                  AppIcons.cancel,
                  k > 2 ? () => setState(() => _threshold = k - 1) : null,
                ),
                const SizedBox(width: AppSpacing.xs),
                stepButton(
                  AppIcons.plus,
                  k < n ? () => setState(() => _threshold = k + 1) : null,
                ),
              ],
            ),
          ),
        ),
        if (k != summary.threshold || n != summary.members.length) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Was ${summary.threshold} of ${summary.members.length}.',
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ],
        if (found.hasError && preview == null) ...[
          const SizedBox(height: AppSpacing.xs),
          PageNote(
            zafeErrorMessage(
              found.error!,
              fallback: 'Couldn\'t check this change.',
            ),
            warning: true,
          ),
          AppButton(
            expand: true,
            variant: AppButtonVariant.ghost,
            onPressed: () => ref.invalidate(changePreviewProvider(_plan(k))),
            child: const Text('Try again'),
          ),
        ],
        if (preview != null) ...[
          if (blocked) ...[
            const SizedBox(height: AppSpacing.md),
            Blockers(
              title: 'Before it can be proposed',
              items: preview.blockers,
              approvals: summary.threshold,
            ),
          ],
          if (blocked && !preview.lateCoinsCanFollow) ...[
            const SizedBox(height: AppSpacing.md),
            const GroupLabel(kKnowFirst),
          ],
          StuckMoney(stuck: preview.stuckAtOldAddresses),
          for (final warning in stayWarnings(
            stuckZat: blocked ? BigInt.zero : preview.stuckIfApprovedZat,
            lateCoinsCanFollow: preview.lateCoinsCanFollow,
            everyoneMustApprove: preview.everyoneMustApprove,
          )) ...[const SizedBox(height: AppSpacing.s), AlertCard(warning)],
          if (!preview.lateCoinsCanFollow) ...[
            const SizedBox(height: AppSpacing.xs),
            const PageNote(kStallNote),
          ],
        ],
        const SizedBox(height: AppSpacing.md),
        const PointRow(
          icon: AppIcons.wallet,
          title: 'The vault gets a new address',
          body: 'Give the new one to whoever pays you. Stop using the old one.',
        ),
        PointRow(
          icon: AppIcons.time,
          title: preview == null || preview.waitSecs == BigInt.zero
              ? 'The money moves when ${summary.threshold} of ${summary.members.length} approve'
              : 'The money moves ${waitText(preview.waitSecs).replaceFirst(' later', '')} after ${summary.threshold} of ${summary.members.length} approve',
          body: 'No new payments from approval until it has moved.',
        ),
        PointRow(
          icon: AppIcons.lock,
          title: widget.joining > 0
              ? 'Safety words, then new backups'
              : 'New backups first',
          body: widget.joining > 0
              ? 'Each signer compares safety words with ${leaver == null ? 'the new signer' : '$leaver on a call'}, and saves a new backup before approving.'
              : 'Each signer saves a new backup before approving.',
          last: true,
        ),
      ],
    );
  }
}

class ChangeInviteScreen extends ConsumerWidget {
  const ChangeInviteScreen({
    super.key,
    required this.id,
    this.fresh = false,
    this.samePerson = false,
  });
  final String id;
  final bool samePerson;
  final bool fresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final name =
        ref.watch(activeVaultNameProvider) ??
        ref.watch(vaultProvider).summary?.name ??
        'the vault';
    final change = ref.watch(memberChangesProvider).byId(id);
    final leaver = samePerson && change != null && change.leaving.length == 1
        ? memberLabel(
            change.leaving.single,
            me: ref.watch(vaultProvider).myKeyHex,
            names: ref.watch(signerNamesProvider),
          )
        : null;
    return ZafeScreen(
      title: 'Invite',
      bottom: AppButton(
        expand: true,
        onPressed: () => !fresh && context.canPop()
            ? context.pop()
            : context.pushReplacement('/signers/change/$id'),
        child: const Text('Done'),
      ),
      children: [
        Builder(
          builder: (context) {
            final snap = ref.watch(changeInviteProvider(id));
            final invite = snap.value;
            if (snap.isLoading) {
              return Center(
                child: AppLoadingIcon(size: 24, color: colors.icon.muted),
              );
            }
            if (invite == null) {
              return InfoStrip(
                snap.hasError
                    ? zafeErrorMessage(
                        snap.error!,
                        fallback: 'Couldn\'t reach the server.',
                      )
                    : 'This change has no invite',
                icon: AppIcons.warningCircle,
              );
            }
            return MobileSurfaceCard(
              cornerRadius: AppRadii.large,
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
              child: Column(
                children: [
                  Text(
                    leaver == null
                        ? 'Send it only to the new signer, over a channel you trust. Anyone with it can join.'
                        : 'Send it only to $leaver. Anyone with it can join, so don\'t use a chat the lost phone can open.',
                    textAlign: TextAlign.center,
                    style: AppTypography.bodySmall.copyWith(
                      color: colors.text.secondary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Container(
                    width: 220,
                    height: 220,
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    decoration: BoxDecoration(
                      color: colors.surface.qrCode,
                      borderRadius: BorderRadius.circular(AppRadii.large),
                    ),
                    child: PrettyQrView.data(
                      data: invite,
                      decoration: const PrettyQrDecoration(
                        shape: DotQrShape(color: Color(0xFF0C0C0C)),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  AppButton(
                    expand: true,
                    variant: AppButtonVariant.secondary,
                    leading: const AppIcon(AppIcons.share, size: 20),
                    onPressed: () => SharePlus.instance.share(
                      ShareParams(
                        subject: 'Zafe vault invite',
                        text: 'Join "$name" on Zafe: $invite',
                      ),
                    ),
                    child: const Text('Share invite'),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  CopyButton(label: 'Copy', text: invite, sensitive: true),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: AppSpacing.md),
        const PageNote(
          'Each signer compares safety words with whoever joins before approving.',
        ),
      ],
    );
  }
}

class ChangeWordsScreen extends ConsumerStatefulWidget {
  const ChangeWordsScreen({super.key, required this.id, required this.joiner});
  final String id;
  final String joiner;

  @override
  ConsumerState<ChangeWordsScreen> createState() => _ChangeWordsScreenState();
}

class _ChangeWordsScreenState extends ConsumerState<ChangeWordsScreen> {
  String? _shown;
  bool _confirming = false;

  String get id => widget.id;
  String get joiner => widget.joiner;

  Future<void> _confirm(String words) async {
    _confirming = true;
    try {
      if (!await confirmUnlock(
        context,
        ref,
        reason: 'Confirm these safety words',
        action: 'Confirm',
      )) {
        throw const ActionCancelled();
      }
      await ref
          .read(memberChangeActionsProvider)
          .confirmWords(id, joiner, words);
    } catch (_) {
      _confirming = false;
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final change = ref.watch(memberChangesProvider).byId(id);
    rust.JoinerInfo? info;
    for (final j in change?.joiners ?? const <rust.JoinerInfo>[]) {
      if (j.member == joiner) info = j;
    }
    final words = _shown = info?.words ?? _shown;
    final confirmed = !_confirming && (info?.confirmedByMe ?? false);
    final actions = ref.read(memberChangeActionsProvider);
    final me = ref.watch(vaultProvider).myKeyHex;
    final mine = change?.proposer == me;
    final canDismiss =
        mine && change?.stage == rust.MemberChangeStage.waitingForJoiners;
    void leave() =>
        context.canPop() ? context.pop() : context.go('/signers/change/$id');
    if (words == null) {
      return ZafeScreen(
        title: 'Safety words',
        children: [
          const ChangeWatch(),
          InfoStrip(
            confirmed ? kWordsConfirmed : 'Waiting for their phone',
            icon: confirmed ? AppIcons.checkCircle : AppIcons.user,
          ),
        ],
      );
    }
    return ZafeScreen(
      title: 'Safety words',
      commits: !confirmed,
      bottom: confirmed
          ? AppButton(expand: true, onPressed: leave, child: const Text('Done'))
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ActionButton(
                  label: kReadOutAndMatch,
                  icon: AppIcons.check,
                  doneLabel: 'Confirmed',
                  afterSeen: true,
                  onPressed: () => _confirm(words),
                  onDone: () async {
                    if (ref.read(signerNamesProvider).nameOf(joiner) == null) {
                      await showRenameSignerSheet(
                        context,
                        ref,
                        joiner,
                        title: 'Who was that?',
                      );
                    }
                    if (context.mounted) leave();
                  },
                ),
                const SizedBox(height: AppSpacing.xs),
                AskThenActButton(
                  label: kDontMatch,
                  variant: AppButtonVariant.ghost,
                  ask: () => showCancelConfirm(
                    context,
                    title: canDismiss
                        ? 'The words don\'t match?'
                        : 'Don\'t approve',
                    body: canDismiss
                        ? 'Someone else may hold the invite. This removes them. Make sure the new signer gets the invite another way, not in the same chat.'
                        : mine
                        ? 'Someone else may hold the invite. Take this change back, propose it again, and send the new invite another way.'
                        : 'Someone else may hold the invite. Tell ${memberLabel(change?.proposer ?? '', me: me, names: ref.read(signerNamesProvider))}: only they can take this change back.',
                    confirmLabel: canDismiss ? kDontMatch : 'OK',
                  ),
                  act: () async {
                    if (canDismiss) await actions.dismiss(id, joiner);
                    leave();
                    return true;
                  },
                ),
              ],
            ),
      children: [
        if (confirmed) ...[
          const InfoStrip(kWordsConfirmed, icon: AppIcons.checkCircle),
          const SizedBox(height: AppSpacing.md),
        ],
        MustSee(
          what: words,
          child: MobileSurfaceCard(
            cornerRadius: AppRadii.large,
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AppIcon(
                      AppIcons.shieldKeyhole,
                      size: 18,
                      color: colors.icon.brand,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'With ${shortKey(joiner)}',
                          maxLines: 1,
                          softWrap: false,
                          style: AppTypography.labelMedium.copyWith(
                            color: colors.text.secondary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.s),
                Text(
                  words,
                  textAlign: TextAlign.center,
                  style: AppTypography.headlineLarge.copyWith(
                    color: colors.text.accent,
                  ),
                ),
                if (!confirmed) ...[
                  const SizedBox(height: AppSpacing.s),
                  Text(
                    'Call the new signer. They read you the words under your code, ${shortKey(me ?? '')}. $kNotInThatChat',
                    textAlign: TextAlign.center,
                    style: AppTypography.bodySmall.copyWith(
                      color: colors.text.secondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _People extends StatelessWidget {
  const _People({required this.change, required this.me, required this.names});
  final rust.MemberChangeInfo change;
  final String? me;
  final SignerNames names;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final c = change;
    final ended = changeEnded(c);
    final done = c.stage == rust.MemberChangeStage.done;
    Widget row(String key, String label, {Color? color, String? unnamed}) =>
        MustSee(
          what: key,
          child: SignerRow(
            keyHex: key,
            me: me,
            name: names.nameOf(key) ?? (key == me ? null : unnamed),
            trailing: SignerTag(
              label: label,
              color: color ?? colors.text.secondary,
              background: colors.background.neutralSubtleOpacity,
            ),
          ),
        );
    final after = [
      for (final j in c.joiners)
        if (j.member case final key?)
          ended
              ? row(key, 'Didn\'t join', unnamed: 'New signer')
              : j.confirmedByMe || !changeOpen(c)
              ? row(
                  key,
                  done ? 'Joined' : 'Joins',
                  color: colors.text.brand,
                  unnamed: 'New signer',
                )
              : row(
                  key,
                  'Not compared',
                  color: colors.text.warning,
                  unnamed: 'New signer',
                ),
      if (!ended && !done)
        for (final key in c.staying) row(key, 'Stays'),
    ];
    final leaving = [
      for (final key in c.leaving)
        row(
          key,
          ended
              ? 'Still a signer'
              : done
              ? 'Past signer'
              : 'Leaves',
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final rows in [after, leaving])
          if (rows.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            if (rows == after && !ended && !done) ...[
              const GroupLabel('Will control the money'),
              const SizedBox(height: AppSpacing.xs),
            ],
            MobileSurfaceCard(
              cornerRadius: AppRadii.large,
              child: Column(children: rows),
            ),
          ],
      ],
    );
  }
}

const kSomeoneCancels = 'A cancel is waiting for approvals';

ProposalInfo? stoppingOf(
  rust.MemberChangeInfo c,
  List<ProposalInfo> proposals,
) =>
    c.stage != rust.MemberChangeStage.waiting &&
        c.stage != rust.MemberChangeStage.approved
    ? null
    : proposals
          .where(
            (p) =>
                p.payments.isEmpty &&
                !p.isAtTheOldAddress &&
                p.stage == ProposalStage.open &&
                p.createdAt >= c.createdAt,
          )
          .firstOrNull;

String stoppingBody(ProposalInfo p) =>
    '${p.approvals.length} of ${p.threshold} approved. Until they agree, the vault still moves.';

class ChangeScreen extends ConsumerStatefulWidget {
  const ChangeScreen({super.key, required this.id});
  final String id;

  @override
  ConsumerState<ChangeScreen> createState() => _ChangeScreenState();
}

class _ChangeScreenState extends ConsumerState<ChangeScreen> {
  String? _note;
  bool _backedUp = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(memberChangesProvider.notifier).refreshSoon(),
    );
  }

  MemberChangeActions get _actions => ref.read(memberChangeActionsProvider);

  Future<bool> _unlock(String reason, String action) =>
      confirmUnlock(context, ref, reason: reason, action: action);

  Future<void> _backUp() async {
    if (!_backedUp) {
      await _actions.saveNext(widget.id);
      if (!mounted) return;
      await context.push('/export');
      if (!await _actions.backedUp()) throw const ActionCancelled();
      if (mounted) setState(() => _backedUp = true);
    }
    await _actions.ready(widget.id);
  }

  Future<void> _approve(BigInt stuckSeen, {required bool waits}) async {
    if (_note != null) setState(() => _note = null);
    if (!await _unlock(
      'Approve this change of signers. ${waits ? kApprovalStands : kNoUndo}',
      'Approve',
    )) {
      throw const ActionCancelled();
    }
    try {
      await _actions.approve(widget.id, stuckSeen: stuckSeen);
    } on ZafeError catch (e) {
      final grew = e.kind == ZafeErrorKind.stuckAmountChanged;
      if (!grew && e.kind != ZafeErrorKind.paymentsInTheWay) rethrow;
      final now = grew ? BigInt.tryParse(e.message) : null;
      if (mounted && now != null) setState(() => _note = stuckAgain(now));
      await ref.read(memberChangesProvider.notifier).refresh();
      throw const ActionCancelled();
    }
  }

  Future<void> _follow(rust.MemberChangeInfo c) async {
    if (!await followChange(context, ref, c)) {
      if (mounted) setState(() => _note = kNotSwitchedYet);
      throw const ActionCancelled();
    }
    if (mounted) context.go('/home');
  }

  void _leavePage() {
    if (!mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/home');
    }
  }

  Widget _button(rust.MemberChangeInfo c, ChangeButton b, {required bool top}) {
    final variant = b.quiet
        ? AppButtonVariant.secondary
        : top
        ? AppButtonVariant.primary
        : AppButtonVariant.ghost;
    switch (b.act) {
      case ChangeAct.showInvite:
        return AppButton(
          expand: true,
          variant: variant,
          onPressed: () => context.push('/signers/change/${c.id}/invite'),
          child: Text(b.label),
        );
      case ChangeAct.compareWords:
        final next = joinersToCompare(c).firstOrNull;
        return AppButton(
          expand: true,
          variant: variant,
          onPressed: next == null
              ? null
              : () => context.push(
                  '/signers/change/${c.id}/words/${next.member}',
                ),
          child: Text(b.label),
        );
      case ChangeAct.backUp:
        return ActionButton(
          label: b.label,
          variant: variant,
          icon: AppIcons.lock,
          doneLabel: 'Saved',
          resetAfterDone: true,
          onPressed: _backUp,
        );
      case ChangeAct.approve:
        return ActionButton(
          label: b.label,
          variant: variant,
          icon: AppIcons.check,
          doneLabel: 'Approved',
          resetAfterDone: true,
          afterSeen: true,
          onPressed: () =>
              _approve(c.stuckAtOldZat, waits: c.waitSecs > BigInt.zero),
        );
      case ChangeAct.follow:
        return ActionButton(
          label: b.label,
          doneLabel: 'Switched',
          onPressed: () => _follow(c),
          onDone: () {
            if (mounted) context.go('/home');
          },
        );
      case ChangeAct.takeBack:
        return AskThenActButton(
          label: b.label,
          variant: AppButtonVariant.ghost,
          doneLabel: 'Taken back',
          ask: () => showCancelConfirm(
            context,
            title: 'Take back this change?',
            body: 'Nothing moves. The invite stops working.',
            confirmLabel: 'Take back',
          ),
          act: () async {
            if (!await _unlock('Take back this change', 'Take back')) {
              return false;
            }
            await _actions.takeBack(c.id);
            return true;
          },
        );
      case ChangeAct.callOff:
        return AskThenActButton(
          label: b.label,
          variant: variant,
          ask: () => showCancelConfirm(
            context,
            title: 'Ask to cancel the change?',
            body:
                'It takes ${c.oldThreshold} of ${c.oldMembers} signers. Until they agree, the vault still moves.',
            confirmLabel: 'Ask to cancel',
          ),
          act: () async {
            if (!await _unlock('Cancel this change', 'Cancel')) return false;
            final payment = await _actions.callOff(c.id);
            if (mounted) openProposal(context, payment);
            return false;
          },
        );
      case ChangeAct.putAway:
        return ActionButton(
          label: b.label,
          variant: variant,
          onPressed: () => _actions.putAway(c.id),
          onDone: _leavePage,
        );
      case ChangeAct.notNow:
        return AppButton(
          expand: true,
          variant: variant,
          onPressed: () {
            unawaited(
              ref
                  .read(quietChangesProvider.notifier)
                  .notNow(c.id, quietMoment(changeInputOf(ref, c, read: true))),
            );
            _leavePage();
          },
          child: Text(b.label),
        );
      case ChangeAct.removeVault:
        return AppButton(
          expand: true,
          variant: variant,
          onPressed: () => removeLeftVault(context, ref),
          child: Text(b.label),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final changes = ref.watch(memberChangesProvider);
    final c = changes.byId(widget.id);
    if (c == null) {
      return ZafeScreen(
        title: 'Signer change',
        children: [
          const SizedBox(height: 120),
          Center(
            child: changes.loaded || changes.error != null
                ? Text(
                    changes.loaded ? 'This change is over' : changes.error!,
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
    final input = changeInputOf(ref, c);
    final model = changePage(input, backedUp: _backedUp);
    final names = ref.watch(signerNamesProvider);
    final vault = ref.watch(vaultProvider);
    final me = vault.myKeyHex;
    final blocked = c.blockers.isNotEmpty && changeOpen(c);
    final quiet = ref.watch(quietChangesProvider).contains(quietMoment(input));
    final stopping = stoppingOf(c, ref.watch(proposalsProvider).items);
    final buttons = [
      if (vault.canSign)
        for (final b in model.buttons)
          if ((!quiet || b.act != ChangeAct.notNow) &&
              (stopping == null || b.act != ChangeAct.callOff))
            b,
    ];
    return ZafeScreen(
      title: 'Signer change',
      commits: true,
      bottom: buttons.isEmpty
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_note case final note?) ...[
                  PageNote(note),
                  const SizedBox(height: AppSpacing.xs),
                ],
                for (final (i, b) in buttons.indexed) ...[
                  if (i > 0) const SizedBox(height: AppSpacing.xs),
                  _button(c, b, top: i == 0),
                ],
                if (model.askAgainNote case final note?) ...[
                  const SizedBox(height: AppSpacing.xxs),
                  PageNote(note),
                ],
              ],
            ),
      children: [
        const ChangeWatch(),
        const SizedBox(height: AppSpacing.s),
        if (changes.isServerBusy) ...[
          const InfoStrip(
            kServerBusyTitle,
            body: kServerBusyBody,
            icon: AppIcons.renew,
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (c.action != rust.MemberChangeAction.left) ...[
          Text(
            '${c.proposer == me ? 'You' : memberLabel(c.proposer, me: me, names: names)} ${c.proposer != me && changeOpen(c) && !changeEnded(c) ? 'asks' : 'asked'} to change signers',
            textAlign: TextAlign.center,
            style: AppTypography.bodyMedium.copyWith(
              color: colors.text.secondary,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
        ],
        MustSee(
          what: model.headline,
          child: Text(
            model.headline,
            textAlign: TextAlign.center,
            style: AppTypography.headlineLarge.copyWith(
              color: colors.text.accent,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xxs),
        Text(
          model.sub,
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        if (stopping case final asked?) ...[
          MustSee(
            what: asked.id,
            child: AlertCard(
              kSomeoneCancels,
              body: stoppingBody(asked),
              onTap: () => openProposal(context, asked.id),
            ),
          ),
          const SizedBox(height: AppSpacing.s),
        ],
        if (newPhoneLine(input) case final line?) ...[
          MustSee(
            what: line,
            child: InfoStrip(line.title, body: line.body, icon: AppIcons.user),
          ),
          const SizedBox(height: AppSpacing.s),
        ],
        if (model.showsStrip && !blocked)
          MustSee(
            what: (model.stripTitle, model.stripBody),
            child: InfoStrip(
              model.stripTitle,
              body: model.stripBody,
              icon: model.stripIcon,
            ),
          ),
        if (blocked) ...[
          Blockers(
            title: 'Before it can be approved',
            items: c.blockers,
            approvals: c.oldThreshold,
          ),
          if (model.warnings.isNotEmpty ||
              c.stuckAtOldAddresses.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            const GroupLabel(kKnowFirst),
          ],
        ],
        StuckMoney(stuck: c.stuckAtOldAddresses),
        for (final warning in model.warnings) ...[
          const SizedBox(height: AppSpacing.s),
          AlertCard(warning),
        ],
        if (model.note case final note?) ...[
          const SizedBox(height: AppSpacing.xs),
          PageNote(note),
        ],
        _People(change: c, me: me, names: names),
        if (model.steps.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          ProposalTimeline(
            steps: [
              for (final s in model.steps)
                TimelineStep(
                  s.done ? StepState.done : StepState.current,
                  s.title,
                  s.detail,
                ),
            ],
          ),
        ],
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }
}
