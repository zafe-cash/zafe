import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:share_plus/share_plus.dart';

import '../link/on_the_phone.dart';
import '../home/reading_line.dart';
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
import '../../providers/link_problem_provider.dart';
import '../../providers/member_changes_provider.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../../providers/words_differ_provider.dart';
import '../../rust/api/error.dart';
import '../../rust/api/members.dart' as rust;
import '../../rust/api/vault.dart' show VaultSummary;
import '../payments/payment_acts.dart' show kApprovalStands, kNoUndo;
import '../home/rename_sheet.dart' show showRenameSignerSheet;
import '../home/server_trust.dart'
    show ServerTrustCards, approvingIsPaused, hiddenActivityProvider;
import '../onboarding/onboarding_art.dart' show OnboardingBanner;
import '../onboarding/setup_words.dart' show kGetBackIn;
import '../../core/storage/vault_summaries.dart';
import '../payments/payment_widgets.dart';
import '../proposals/declined_card.dart';
import '../proposals/objection_words.dart';
import '../proposals/proposal_timeline.dart';
import '../vaults/vault_actions.dart';
import '../../core/security/desktop_secrets.dart';
import '../../desktop/desk_rows.dart';
import '../proposals/tell_sheet.dart';
import '../../rust/api/vault_ops.dart' show MyVote, ProposalInfo, ProposalStage;
import '../../core/formatting/chain_day.dart' show kBlockSeconds;
import '../../core/formatting/zec_amount.dart';
import '../../core/security/unlock_act.dart';
import '../../desktop/desk_dial.dart';
import '../../desktop/desk_document.dart';
import '../../desktop/desk_trust.dart';
import '../../desktop/desk_onboarding.dart';
import '../../desktop/desk_scene.dart';
import '../../desktop/desk_seats.dart';
import '../../desktop/desk_unlinked.dart' show canFollow;
import '../../desktop/desk_words.dart';
import '../../desktop/desktop_kit.dart';
import '../../desktop/desktop_page.dart';
import '../backup/backup_prompt_screen.dart'
    show backupDateProvider, backupStatusProvider;
import '../payments/payment_page_model.dart' show zecText;
import 'change_model.dart';
import 'safety_words.dart';
import 'words_block.dart';

part '../../desktop/desk_change.dart';
part '../../desktop/desk_change_plan.dart';
part '../../desktop/desk_change_words.dart';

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
    isWatching: !vault.canSign,
    hasNextBackup:
        change.action == rust.MemberChangeAction.saveAndBackUp &&
        ((read
                    ? ref.read(nextBackupProvider(change.id))
                    : ref.watch(nextBackupProvider(change.id)))
                .value ??
            false),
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

const kSignersChanged = 'Signers changed';
const kShowNewAddress = 'Show the new address';

String switchedBody(PastChange change) =>
    '${change.text.isEmpty ? '' : '${change.text}. '}The vault has a new address. Give it to whoever pays you.';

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
              kSignersChanged,
              body: switchedBody(latest),
              icon: AppIcons.checkCircle,
            ),
            const SizedBox(height: AppSpacing.s),
            AppButton(
              expand: true,
              onPressed: () {
                unawaited(actions.seenSwitch());
                context.push('/receive');
              },
              child: const Text(kShowNewAddress),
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
  final summary = changeHeadline(
    ChangeInput(
      change: change,
      me: ref.read(vaultProvider).myKeyHex,
      names: ref.read(signerNamesProvider),
      clock: null,
    ),
  );
  if (!await confirmUnlock(
    context,
    ref,
    reason: kSwitchLabel,
    action: 'Switch',
    act: UnlockAct(
      title: kSwitchLabel,
      facts: [('Signers', summary), ('To send', _newSize(change))],
      line: 'This computer opens the vault at its new address.',
    ),
  )) {
    throw const ActionCancelled();
  }
  return ref.read(memberChangeActionsProvider).follow(summary: summary);
}

String _newSize(rust.MemberChangeInfo c) =>
    '${c.newThreshold} of ${c.newMembers}';

String? _amountOf(BigInt zat) =>
    zat == BigInt.zero ? null : ZecAmount.fromZatoshi(zat).receipt.amountText;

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
    if (isDesktopPlatform) {
      return DeskNextCard(
        icon: DeskIcons.check,
        title: kMovedTitle,
        lines: [_note ?? payAgainLine(changeInputOf(ref, c))],
        onOpen: () => context.push('/signers/change/${c.id}'),
        actions: [
          if (c.canFollow)
            DeskActionButton(
              label: kSwitchLabel,
              doneLabel: 'Switched',
              onPressed: _follow,
            ),
        ],
      );
    }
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
    final backup = _leaverBackup(ref, change);
    void backUp() => context.push('/export');
    final lines = [model.sub, ?model.stripBody, ?backup.line];
    if (isDesktopPlatform) {
      return DeskNextCard(
        icon: DeskIcons.signers,
        title: model.headline,
        lines: lines,
        onOpen: () => context.push('/signers/change/${change.id}'),
        actions: [
          if (model.primary case final remove?)
            DeskButton(
              label: remove.label,
              kind: backup.isMissing
                  ? DeskButtonKind.ghost
                  : DeskButtonKind.secondary,
              onPressed: () => removeLeftVault(context, ref, change),
            ),
          if (backup.isMissing)
            DeskButton(
              label: kBackUpFirst,
              leading: DeskIcons.lock,
              onPressed: backUp,
            ),
        ],
      );
    }
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTappable(
            onTap: () => context.push('/signers/change/${change.id}'),
            child: NextLine(
              model.headline,
              body: lines.join('\n'),
              icon: AppIcons.users,
            ),
          ),
          const SizedBox(height: AppSpacing.s),
          if (backup.isMissing) ...[
            AppButton(
              expand: true,
              leading: const AppIcon(AppIcons.lock, size: 20),
              onPressed: backUp,
              child: const Text(kBackUpFirst),
            ),
            const SizedBox(height: AppSpacing.xs),
          ],
          AppButton(
            expand: true,
            variant: backup.isMissing
                ? AppButtonVariant.ghost
                : AppButtonVariant.secondary,
            onPressed: () => removeLeftVault(context, ref, change),
            child: Text(model.primary!.label),
          ),
        ],
      ),
    );
  }
}

const kBackUpFirst = 'Back up first';

({bool isMissing, String? line}) _leaverBackup(
  WidgetRef ref,
  rust.MemberChangeInfo c,
) {
  if (c.lateCoinsCanFollow || !ref.watch(canSignProvider)) {
    return (isMissing: false, line: null);
  }
  return switch (ref.watch(backupStatusProvider).value) {
    null => (isMissing: false, line: null),
    false => (isMissing: true, line: 'Back it up before you remove it.'),
    true => (
      isMissing: false,
      line: keepBackupLine(ref.watch(backupDateProvider).value),
    ),
  };
}

Future<void> removeLeftVault(
  BuildContext context,
  WidgetRef ref,
  rust.MemberChangeInfo change,
) async {
  final vault = ref.read(vaultProvider);
  final isBackedUp =
      change.lateCoinsCanFollow ||
      (await VaultSummaries.read(vault.activeId!)).backedUp;
  if (!context.mounted) return;
  unawaited(
    confirmRemoveVault(
      context,
      ref,
      vaultId: vault.activeId!,
      name: vault.summary?.name ?? 'this vault',
      body: removeLeftBody(
        isNeeded: !change.lateCoinsCanFollow,
        isBackedUp: isBackedUp,
      ),
    ),
  );
}

const kCombineLabel = 'Combine the small amounts';

Future<void> _combinePieces(BuildContext context, WidgetRef ref) async {
  if (!await confirmUnlock(
    context,
    ref,
    reason: kCombineLabel,
    action: 'Combine',
    act: const UnlockAct(
      title: kCombineLabel,
      line: 'The money stays in this vault.',
    ),
  )) {
    throw const ActionCancelled();
  }
  final payments = await ref.read(memberChangeActionsProvider).combine();
  if (context.mounted && payments.isNotEmpty) {
    openProposal(context, payments.first);
  }
}

Future<void> _moveStuck(
  BuildContext context,
  WidgetRef ref,
  List<StuckLine> lines,
) async {
  if (!await confirmUnlock(
    context,
    ref,
    reason: 'Move this money to the vault',
    action: 'Move',
    act: UnlockAct(
      title: 'Move this money to the vault',
      facts: [
        for (final line in lines)
          if (line.offer == StuckOffer.move)
            ('From', compactAddress(line.address)),
      ],
      line: 'It goes to the vault\'s own address.',
    ),
  )) {
    throw const ActionCancelled();
  }
  final payments = await ref.read(memberChangeActionsProvider).moveLate();
  if (context.mounted && payments.isNotEmpty) {
    openProposal(context, payments.first);
  }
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clock = ref.watch(chainClockProvider);
    final proposals = ref.watch(proposalsProvider);
    if (isDesktopPlatform) {
      return _DeskBlockers(
        title: title,
        lines: [
          for (final item in items)
            (
              blockerLine(item, clock: clock, approvals: approvals),
              proposals.byId(item.id) == null ? null : item.id,
            ),
        ],
        onCombine: () => _combinePieces(context, ref),
      );
    }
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
                what: (line.title, line.body),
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
                      label: kCombineLabel,
                      variant: AppButtonVariant.secondary,
                      resetAfterDone: true,
                      onPressed: () => _combinePieces(context, ref),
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

String newPhoneOf(String name) => 'New device for $name';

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

List<StuckLine> stuckLinesOf(WidgetRef ref, List<rust.LateCoinsInfo> stuck) {
  final changes = ref.watch(memberChangesProvider);
  return stuckLines(
    stuck,
    late: changes.late,
    canMove: !changes.changes.any(changeHoldsPayments),
  );
}

class MoveFirstButton extends ConsumerWidget {
  const MoveFirstButton(this.lines, {super.key, this.isMain = false});
  final List<StuckLine> lines;
  final bool isMain;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final moves = movesNow(lines);
    final asked = lines
        .where((line) => line.offer == StuckOffer.openMove)
        .firstOrNull;
    if (!moves && asked == null) return const SizedBox.shrink();
    void open() => openProposal(context, asked!.movePayment!);
    if (isDesktopPlatform) {
      final kind = isMain ? DeskButtonKind.primary : DeskButtonKind.secondary;
      return moves
          ? DeskActionButton(
              label: kMoveFirst,
              kind: kind,
              afterSeen: isMain,
              errorFallback: 'Couldn\'t move it.',
              onPressed: () => _moveStuck(context, ref, lines),
            )
          : DeskButton(label: kOpenItsMove, kind: kind, onPressed: open);
    }
    final variant = isMain
        ? AppButtonVariant.primary
        : AppButtonVariant.secondary;
    return moves
        ? ActionButton(
            label: kMoveFirst,
            variant: variant,
            resetAfterDone: true,
            afterSeen: isMain,
            errorFallback: 'Couldn\'t move it.',
            onPressed: () => _moveStuck(context, ref, lines),
          )
        : AppButton(
            expand: true,
            variant: variant,
            onPressed: open,
            child: const Text(kOpenItsMove),
          );
  }
}

const kMoveFirst = 'Move it first';
const kOpenItsMove = 'Open its move';

class StuckMoney extends ConsumerWidget {
  const StuckMoney({super.key, required this.stuck, this.movesBelow = false});
  final List<rust.LateCoinsInfo> stuck;
  final bool movesBelow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lines = stuckLinesOf(ref, stuck);
    if (isDesktopPlatform) {
      return _DeskStuck(lines: lines, movesBelow: movesBelow);
    }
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
        ],
        if (!movesBelow && canMoveFirst(lines)) ...[
          const SizedBox(height: AppSpacing.xs),
          MoveFirstButton(lines),
        ],
      ],
    );
  }
}

typedef PlanPoint = ({String icon, String title, String body});

List<PlanPoint> planPoints({
  required int threshold,
  required int members,
  required int joining,
  required BigInt? waitSecs,
  String? leaver,
}) => [
  (
    icon: AppIcons.wallet,
    title: 'The vault gets a new address',
    body: 'Give the new one to whoever pays you. Stop using the old one.',
  ),
  (
    icon: AppIcons.time,
    title: waitSecs == null || waitSecs == BigInt.zero
        ? 'The money moves when $threshold of $members approve'
        : 'The money moves ${waitText(waitSecs).replaceFirst(' later', '')} after $threshold of $members approve',
    body: 'No new payments from approval until it has moved.',
  ),
  (
    icon: AppIcons.lock,
    title: joining > 0 ? 'Safety words, then new backups' : 'New backups first',
    body: joining > 0
        ? 'Each signer compares safety words with ${leaver == null ? 'the new signer' : '$leaver on a call'}, and saves a new backup before approving.'
        : 'Each signer saves a new backup before approving.',
  ),
];

void _readAgain(WidgetRef ref) =>
    ref.read(proposalsProvider.notifier).refreshSoon();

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

  void _pick(int threshold) => setState(() => _threshold = threshold);

  String _title(String? me, SignerNames names) => widget.leaving.isEmpty
      ? 'Add a signer'
      : widget.joining == 0
      ? 'Remove ${memberLabel(widget.leaving.first, me: me, names: names)}'
      : widget.samePerson
      ? newPhoneOf(memberLabel(widget.leaving.first, me: me, names: names))
      : 'Replace ${memberLabel(widget.leaving.first, me: me, names: names)}';

  String? _leaver(String? me, SignerNames names) =>
      widget.samePerson && widget.leaving.isNotEmpty
      ? memberLabel(widget.leaving.first, me: me, names: names)
      : null;

  Future<void> _propose(int threshold) async {
    final before = ref.read(vaultProvider).summary?.threshold ?? threshold;
    final fewer = fewerToSend(before, threshold);
    if (!await confirmUnlock(
      context,
      ref,
      reason:
          'Propose this change of signers${fewer == null ? '' : '. $fewer'}',
      action: 'Propose',
      act: _planAct(threshold),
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
      if (isStillReading(e)) _readAgain(ref);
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
    final leaver = _leaver(me, names);
    final stuck = stuckLinesOf(ref, preview?.stuckAtOldAddresses ?? const []);
    final movesFirst = !blocked && canMoveFirst(stuck);
    final propose = widget.joining > 0 ? 'Propose and invite' : 'Propose';
    final points = planPoints(
      leaver: leaver,
      threshold: summary.threshold,
      members: summary.members.length,
      joining: widget.joining,
      waitSecs: preview?.waitSecs,
    );
    void proposed() {
      final done = _proposed;
      if (!mounted || done == null) return;
      context.pushReplacement(
        done.invite == null
            ? '/signers/change/${done.id}'
            : '/signers/change/${done.id}/invite?new=1${widget.samePerson ? '&phone=1&leave=${widget.leaving.single}' : ''}',
      );
    }

    final title = _title(me, names);
    if (isDesktopPlatform) {
      return _desk(
        title: title,
        summary: summary,
        k: k,
        n: n,
        found: found,
        points: points,
        leaver: leaver,
        stuck: movesFirst ? stuck : const [],
        propose: movesFirst ? leaveBehind('Propose', stuck) : propose,
        onDone: proposed,
      );
    }
    Widget stepButton(String icon, String does, VoidCallback? onTap) =>
        AppButton(
          size: AppButtonSize.medium,
          variant: AppButtonVariant.secondary,
          onPressed: onTap,
          child: Semantics(label: does, child: AppIcon(icon, size: 18)),
        );
    return ZafeScreen(
      title: title,
      commits: true,
      bottom: n < 2
          ? null
          : Builder(
              builder: (context) {
                final isAllSeen = SeenGate.allSeenIn(context);
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (movesFirst) MoveFirstButton(stuck, isMain: true),
                    if (movesFirst && isAllSeen)
                      const SizedBox(height: AppSpacing.xs),
                    if (!movesNow(stuck) || isAllSeen)
                      ActionButton(
                        label: movesFirst
                            ? leaveBehind('Propose', stuck)
                            : propose,
                        variant: movesFirst
                            ? AppButtonVariant.secondary
                            : AppButtonVariant.primary,
                        doneLabel: 'Proposed',
                        enabled: preview != null && !blocked,
                        afterSeen: true,
                        onPressed: () => _propose(k),
                        onDone: proposed,
                      ),
                  ],
                );
              },
            ),
      children: [
        if (leaver != null) ...[
          RestoreFirst(leaver),
          const SizedBox(height: AppSpacing.md),
        ],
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
                        label: leaver == null ? 'Leaves' : 'Old device',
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
                        ? '$leaver joins again on the new device, with an invite'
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
                  'Fewer approvals',
                  k > 2 ? () => setState(() => _threshold = k - 1) : null,
                ),
                const SizedBox(width: AppSpacing.xs),
                stepButton(
                  AppIcons.plus,
                  'More approvals',
                  k < n ? () => setState(() => _threshold = k + 1) : null,
                ),
              ],
            ),
          ),
        ),
        if (fewerToSend(summary.threshold, k) case final fewer?) ...[
          const SizedBox(height: AppSpacing.s),
          AlertCard(fewer),
        ],
        if (k != summary.threshold || n != summary.members.length) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Was ${summary.threshold} of ${summary.members.length}.',
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ],
        if (preview != null) const ReadingLine(offersServer: true),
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
          if (isStillReading(found.error)) const PickZcashServer(),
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
          StuckMoney(
            stuck: preview.stuckAtOldAddresses,
            movesBelow: movesFirst,
          ),
          for (final warning in stayWarnings(
            stuckZat: blocked ? BigInt.zero : preview.stuckIfApprovedZat,
            lateCoinsCanFollow: preview.lateCoinsCanFollow,
            everyoneMustApprove: preview.everyoneMustApprove,
            members: n,
          )) ...[const SizedBox(height: AppSpacing.s), AlertCard(warning)],
          if (!preview.lateCoinsCanFollow) ...[
            const SizedBox(height: AppSpacing.xs),
            const PageNote(kStallNote),
          ],
        ],
        const SizedBox(height: AppSpacing.md),
        for (final (i, point) in points.indexed)
          MustSee(
            what: point,
            child: PointRow(
              icon: point.icon,
              title: point.title,
              body: point.body,
              last: i == points.length - 1,
            ),
          ),
      ],
    );
  }
}

class RestoreFirst extends StatelessWidget {
  const RestoreFirst(this.name, {super.key});
  final String name;

  @override
  Widget build(BuildContext context) {
    final title = 'Does $name have a backup?';
    final body =
        'If the old device wasn\'t stolen, $name can restore it on the new one. Nothing moves.\nNo backup, or stolen? Carry on.';
    void tell() =>
        unawaited(showTellSheet(context, kRestoreHow, title: 'Tell $name how'));
    if (isDesktopPlatform) {
      return _DeskWithAction(
        notice: DeskNext(title, body: body, icon: DeskIcons.lock, lifted: true),
        action: DeskButton(
          label: 'Tell $name how',
          kind: DeskButtonKind.secondary,
          onPressed: tell,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InfoStrip(title, body: body, icon: AppIcons.lock),
        const SizedBox(height: AppSpacing.xs),
        AppButton(
          expand: true,
          variant: AppButtonVariant.secondary,
          leading: const AppIcon(AppIcons.share, size: 20),
          onPressed: tell,
          child: Text('Tell $name how'),
        ),
      ],
    );
  }
}

const kRestoreHow =
    'Install Zafe on the new device, open $kGetBackIn and choose your backup file. You need its 12 words.';

const kStillMoves = 'Until they agree, the vault still moves.';

String inviteOnlyTo(String? leaver) => leaver == null
    ? 'Send it only to the new signer, over a channel you trust. Anyone with it can join.'
    : 'Send it only to $leaver. Anyone with it can join, so don\'t use a chat the lost device can open.';
const kWordsFollow =
    'Each signer compares safety words with whoever joins before approving.';
const kNoInvite = 'This change has no invite';

class ChangeInviteScreen extends ConsumerWidget {
  const ChangeInviteScreen({
    super.key,
    required this.id,
    this.fresh = false,
    this.samePerson = false,
    this.leaving,
  });
  final String id;
  final String? leaving;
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
    final leavingKey = leaving ?? change?.leaving.singleOrNull;
    final leaver = samePerson && leavingKey != null
        ? memberLabel(
            leavingKey,
            me: ref.watch(vaultProvider).myKeyHex,
            names: ref.watch(signerNamesProvider),
          )
        : null;
    if (isDesktopPlatform) {
      return _DeskChangeInvite(
        id: id,
        fresh: fresh,
        leaver: leaver,
        name: name,
      );
    }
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
                    : kNoInvite,
                icon: AppIcons.warningCircle,
              );
            }
            return MobileSurfaceCard(
              cornerRadius: AppRadii.large,
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
              child: Column(
                children: [
                  Text(
                    inviteOnlyTo(leaver),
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
        const PageNote(kWordsFollow),
      ],
    );
  }
}

String get kWaitingForTheirs => 'Waiting for their device';

String askForWords(String me) =>
    'Call the new signer. They read you the words under your code, ${shortKey(me)}. $kNotInThatChat';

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
        act: UnlockAct(
          title: 'Confirm these safety words',
          facts: [('With', shortKey(joiner)), ('Words', words)],
        ),
      )) {
        throw const ActionCancelled();
      }
      await ref
          .read(memberChangeActionsProvider)
          .confirmWords(id, joiner, words);
      if (ref.read(wordsDifferProvider).contains((id, joiner))) {
        await ref.read(wordsDifferProvider.notifier).again(id, joiner);
      }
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
    if (isDesktopPlatform) {
      return _desk(
        change: change,
        words: words,
        confirmed: confirmed,
        canDismiss: canDismiss,
        leave: leave,
      );
    }
    if (words == null) {
      return ZafeScreen(
        title: 'Safety words',
        children: [
          const ChangeWatch(),
          InfoStrip(
            confirmed ? kWordsConfirmed : kWaitingForTheirs,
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
                    body: change == null
                        ? ''
                        : mismatchBody(
                            changeInputOf(ref, change, read: true),
                            canDismiss: canDismiss,
                          ),
                    confirmLabel: canDismiss ? kDontMatch : 'OK',
                  ),
                  act: () async {
                    await ref
                        .read(wordsDifferProvider.notifier)
                        .differ(id, joiner);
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
                WordsBlock(words),
                if (!confirmed) ...[
                  const SizedBox(height: AppSpacing.s),
                  Text(
                    askForWords(me ?? ''),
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
    final seats = changeSeats(c);
    Widget row(ChangeSeat seat) => MustSee(
      what: seat.keyHex,
      child: SignerRow(
        keyHex: seat.keyHex,
        me: me,
        name: seat.nameIn(names, me: me),
        trailing: SignerTag(
          label: seat.label,
          color: switch (seat.tone) {
            SeatTone.plain => colors.text.secondary,
            SeatTone.joins => colors.text.brand,
            SeatTone.unknown => colors.text.warning,
          },
          background: colors.background.neutralSubtleOpacity,
        ),
      ),
    );
    final after = [for (final seat in seats.after) row(seat)];
    final leaving = [for (final seat in seats.leaving) row(seat)];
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
    '${p.approvals.length} of ${p.threshold} approved. $kStillMoves';

class ChangeScreen extends ConsumerStatefulWidget {
  const ChangeScreen({super.key, required this.id});
  final String id;

  @override
  ConsumerState<ChangeScreen> createState() => _ChangeScreenState();
}

class _ChangeScreenState extends ConsumerState<ChangeScreen> {
  String? _note;

  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(memberChangesProvider.notifier).refreshSoon(),
    );
  }

  MemberChangeActions get _actions => ref.read(memberChangeActionsProvider);

  Future<bool> _unlock(String reason, String action, {UnlockAct? act}) =>
      confirmUnlock(context, ref, reason: reason, action: action, act: act);

  ChangeInput? _inputNow() {
    final c = ref.read(memberChangesProvider).byId(widget.id);
    return c == null ? null : changeInputOf(ref, c, read: true);
  }

  Future<bool> _askTakeBack() => showCancelConfirm(
    context,
    title: 'Take back this change?',
    body: 'Nothing moves. The invite stops working.',
    confirmLabel: 'Take back',
  );

  Future<bool> _takeBack(rust.MemberChangeInfo c) async {
    if (!await _unlock(
      'Take back this change',
      'Take back',
      act: _changeAct('Take back this change', _inputNow(), line: null),
    )) {
      return false;
    }
    await _actions.takeBack(c.id);
    return true;
  }

  Future<bool> _askCallOff(rust.MemberChangeInfo c) => showCancelConfirm(
    context,
    title: 'Ask to cancel the change?',
    body: 'It takes ${c.oldThreshold} of ${c.oldMembers} signers. $kStillMoves',
    confirmLabel: 'Ask to cancel',
  );

  Future<bool> _callOff(rust.MemberChangeInfo c) async {
    final input = _inputNow();
    if (!await _unlock(
      'Cancel this change',
      'Cancel',
      act: _changeAct(
        'Ask to cancel the change',
        input,
        line: input == null ? null : changePage(input).askAgainNote,
      ),
    )) {
      return false;
    }
    final payment = await _actions.callOff(c.id);
    if (mounted) openProposal(context, payment);
    return false;
  }

  Future<void> _backUp() async {
    if (!await _actions.hasNextBackup(widget.id)) {
      await _actions.saveNext(widget.id);
      if (!mounted) return;
      await context.push('/export');
      if (!await _actions.backedUp(widget.id)) throw const ActionCancelled();
      if (mounted) ref.invalidate(nextBackupProvider(widget.id));
    }
    await _actions.ready(widget.id);
  }

  String? _fewer(rust.MemberChangeInfo c, List<ChangeButton> buttons) =>
      changeEnded(c) && !buttons.any((b) => b.act == ChangeAct.approve)
      ? null
      : fewerNeeded(c);

  Future<void> _approve(rust.MemberChangeInfo c) async {
    if (_note != null) setState(() => _note = null);
    final fewer = fewerNeeded(c);
    if (!await _unlock(
      'Approve this change of signers. ${fewer == null ? '' : '$fewer. '}${c.waitSecs > BigInt.zero ? kApprovalStands : kNoUndo}',
      'Approve',
      act: _approveAct(_inputNow()),
    )) {
      throw const ActionCancelled();
    }
    try {
      await _actions.approve(widget.id, stuckSeen: c.stuckAtOldZat);
    } on ZafeError catch (e) {
      if (isStillReading(e)) _readAgain(ref);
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

  Future<void> _decline(rust.MemberChangeInfo c) async {
    final isLogged = await _actions.decline(c.id);
    if (!isLogged && mounted) setState(() => _note = kNotDeclined);
    if (!isLogged) throw const ActionCancelled();
  }

  void _warnOthers() {
    final input = _inputNow();
    if (input == null) return;
    unawaited(
      showTellSheet(context, warnAboutChange(input), title: kWarnOthers),
    );
  }

  void _leavePage() {
    if (!mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/home');
    }
  }

  ({bool isMissing, String? line}) _backupOf(rust.MemberChangeInfo c) =>
      c.action == rust.MemberChangeAction.left
      ? _leaverBackup(ref, c)
      : (isMissing: false, line: null);

  String? _stripBody(rust.MemberChangeInfo c, ChangePageModel model) {
    final parts = [?model.stripBody, ?_backupOf(c).line];
    return parts.isEmpty ? null : parts.join(' ');
  }

  List<String> _differ(rust.MemberChangeInfo c) {
    final differ = ref.watch(wordsDifferProvider);
    return [
      if (ref.watch(canSignProvider) && changeOpen(c))
        for (final j in joinersToCompare(c))
          if (differ.contains((c.id, j.member!))) j.member!,
    ];
  }

  bool _shows(ChangeButton b, {required ProposalInfo? stopping}) =>
      !(stopping?.myVote == MyVote.approved && b.act == ChangeAct.callOff);

  List<StuckLine> _movesFirst(
    rust.MemberChangeInfo c,
    List<ChangeButton> buttons,
  ) {
    if (!buttons.any((b) => b.act == ChangeAct.approve)) return const [];
    final lines = stuckLinesOf(ref, c.stuckAtOldAddresses);
    return canMoveFirst(lines) ? lines : const [];
  }

  String _approveLabel(ChangeButton b, List<StuckLine> stuck) =>
      ref.watch(hiddenActivityProvider) != null
      ? kApproveAnyway
      : stuck.isNotEmpty
      ? leaveBehind('Approve', stuck)
      : b.label;

  Widget _button(
    rust.MemberChangeInfo c,
    ChangeButton b, {
    required bool top,
    List<StuckLine> stuck = const [],
  }) {
    final doubted =
        b.act == ChangeAct.approve &&
        (stuck.isNotEmpty || ref.watch(hiddenActivityProvider) != null);
    final variant = b.act == ChangeAct.removeVault && _backupOf(c).isMissing
        ? AppButtonVariant.ghost
        : b.quiet || doubted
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
          label: _approveLabel(b, stuck),
          variant: variant,
          icon: AppIcons.check,
          doneLabel: 'Approved',
          enabled: !approvingIsPaused(ref),
          resetAfterDone: true,
          afterSeen: true,
          onPressed: () => _approve(c),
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
          ask: _askTakeBack,
          act: () => _takeBack(c),
        );
      case ChangeAct.callOff:
        return AskThenActButton(
          label: b.label,
          variant: variant,
          ask: () => _askCallOff(c),
          act: () => _callOff(c),
        );
      case ChangeAct.putAway:
        return ActionButton(
          label: b.label,
          variant: variant,
          onPressed: () => _actions.putAway(c.id),
          onDone: _leavePage,
        );
      case ChangeAct.decline:
        return ActionButton(
          label: b.label,
          variant: AppButtonVariant.secondary,
          doneLabel: kDeclined,
          onPressed: () => _decline(c),
        );
      case ChangeAct.warnOthers:
        return AppButton(
          expand: true,
          variant: variant,
          leading: const AppIcon(AppIcons.share, size: 20),
          onPressed: _warnOthers,
          child: Text(b.label),
        );
      case ChangeAct.removeVault:
        return AppButton(
          expand: true,
          variant: variant,
          onPressed: () => removeLeftVault(context, ref, c),
          child: Text(b.label),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final changes = ref.watch(memberChangesProvider);
    final c = changes.byId(widget.id);
    if (isDesktopPlatform) return _desk(changes, c);
    if (c == null) {
      return ZafeScreen(
        title: 'Signer change',
        children: [
          const SizedBox(height: 120),
          Center(
            child: changes.loaded || changes.error != null
                ? Text(
                    changes.loaded ? kChangeOver : changes.error!,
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
    final model = changePage(input);
    final names = ref.watch(signerNamesProvider);
    final vault = ref.watch(vaultProvider);
    final me = vault.myKeyHex;
    final blocked = c.blockers.isNotEmpty && changeOpen(c);
    final stopping = stoppingOf(c, ref.watch(proposalsProvider).items);
    final differ = _differ(c);
    final buttons = [
      if (vault.canSign)
        for (final b in model.buttons)
          if (_shows(b, stopping: stopping)) b,
    ];
    final stuck = _movesFirst(c, buttons);
    final declines = buttons.any((b) => b.act == ChangeAct.decline);
    final warns = buttons.any((b) => b.act == ChangeAct.warnOthers);
    return ZafeScreen(
      title: 'Signer change',
      commits: true,
      bottom: buttons.isEmpty
          ? null
          : Builder(
              builder: (context) {
                final isAllSeen = SeenGate.allSeenIn(context);
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_note case final note?) ...[
                      PageNote(note),
                      const SizedBox(height: AppSpacing.xs),
                    ],
                    if (_backupOf(c).isMissing) ...[
                      AppButton(
                        expand: true,
                        leading: const AppIcon(AppIcons.lock, size: 20),
                        onPressed: () => context.push('/export'),
                        child: const Text(kBackUpFirst),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                    ],
                    if (stuck.isNotEmpty) ...[
                      MoveFirstButton(stuck, isMain: true),
                    ],
                    for (final (i, b) in buttons.indexed)
                      if ((b.act != ChangeAct.warnOthers || !declines) &&
                          (b.act != ChangeAct.approve ||
                              !movesNow(stuck) ||
                              isAllSeen)) ...[
                        if (i > 0 || stuck.isNotEmpty)
                          const SizedBox(height: AppSpacing.xs),
                        if (b.act == ChangeAct.decline)
                          SayNoButtons(
                            decline: _button(c, b, top: false, stuck: stuck),
                            onWarn: warns ? _warnOthers : null,
                          )
                        else
                          _button(c, b, top: i == 0, stuck: stuck),
                      ],
                    if (model.askAgainNote case final note?) ...[
                      const SizedBox(height: AppSpacing.xxs),
                      PageNote(note),
                    ],
                  ],
                );
              },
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
        if (c.stage == rust.MemberChangeStage.done && !hasLeft(c, me)) ...[
          const OnboardingBanner('create_stones', aspectRatio: 1080 / 280),
          const SizedBox(height: AppSpacing.md),
        ],
        if (!hasLeft(c, me)) ...[
          Text(
            askedLine(input),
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
        if (_fewer(c, buttons) case final fewer?) ...[
          AlertCard(fewer),
          const SizedBox(height: AppSpacing.s),
        ],
        if (buttons.any((b) => b.act == ChangeAct.approve))
          const ServerTrustCards(),
        if (changeOpen(c))
          ReadingLine(
            offersServer: buttons.any((b) => b.act == ChangeAct.approve),
          ),
        DeclinedCard(changeDeclined(input)),
        CrowdAlert(
          changeOpen(c) ? c.crowd : rust.RoomCrowd.usual,
          way: crowdWay(c, me: me, names: names),
        ),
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
        for (final joiner in differ) ...[
          AlertCard(
            kWordsDiffer(shortKey(joiner)),
            urgent: true,
            body: mismatchBody(input, canDismiss: false),
          ),
          const SizedBox(height: AppSpacing.s),
        ],
        if (model.showsStrip && !blocked && differ.isEmpty)
          MustSee(
            what: (model.stripTitle, _stripBody(c, model)),
            child: InfoStrip(
              model.stripTitle,
              body: _stripBody(c, model),
              icon: model.stripIcon,
            ),
          ),
        if (model.whose case final line?) ...[
          const SizedBox(height: AppSpacing.s),
          MustSee(
            what: line,
            child: InfoStrip(line.title, body: line.body, icon: AppIcons.user),
          ),
        ],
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
        StuckMoney(stuck: c.stuckAtOldAddresses, movesBelow: stuck.isNotEmpty),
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
        if (vault.canSign) SayNoStrip(model.sayNo),
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }
}
