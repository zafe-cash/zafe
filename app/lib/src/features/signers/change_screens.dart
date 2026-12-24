import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/errors/zafe_error_copy.dart';
import '../../core/formatting/member_label.dart';
import '../../core/layout/detail_pane.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/security/unlock_gate.dart';
import '../../core/storage/vault_summaries.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/action_button.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_loading_icon.dart';
import '../../core/widgets/copy_button.dart';
import '../../core/widgets/dot_qr_shape.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../core/widgets/point_row.dart';
import '../../providers/chain_clock_provider.dart';
import '../../providers/member_changes_provider.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/policy_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/error.dart';
import '../../rust/api/members.dart' as rust;
import '../payments/payment_page_model.dart' show zecText;
import '../payments/payment_widgets.dart';
import '../proposals/proposal_timeline.dart';
import '../vaults/vault_actions.dart';
import 'change_model.dart';

ChangeInput changeInputOf(WidgetRef ref, rust.MemberChangeInfo change) {
  final vault = ref.watch(vaultProvider);
  final loaded = ref.watch(policyProvider);
  final policy = loaded.value?.now;
  return ChangeInput(
    change: change,
    me: vault.myKeyHex,
    names: ref.watch(signerNamesProvider),
    clock: ref.watch(chainClockProvider),
    waitDays: policy == null ? null : policy.delayDays + 1,
    policyKnown: loaded.hasValue,
    vaultName:
        ref.watch(activeVaultNameProvider) ??
        vault.summary?.name ??
        'the vault',
  );
}

void showInTheWay(GlobalKey key) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final context = key.currentContext;
    if (context != null && context.mounted) {
      unawaited(
        Scrollable.ensureVisible(
          context,
          alignment: 0.1,
          duration: const Duration(milliseconds: 200),
        ),
      );
    }
  });
}

class InTheWay extends ConsumerWidget {
  const InTheWay({super.key, required this.items});
  final List<InTheWayItem> items;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final proposals = ref.watch(proposalsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final item in items) ...[
          switch (item.kind) {
            InTheWayKind.payment => AlertCard(
              proposals.byId(item.id) == null
                  ? 'An approved payment is in the way'
                  : 'An approved ${zecText(proposals.byId(item.id)!.totalZat)} payment is in the way',
              body:
                  'This change would leave its money stuck. Cancel it, or wait until it is paid; about 13 minutes after that is confirmed, try again.',
              onTap: () => openProposal(context, item.id),
            ),
          },
          const SizedBox(height: AppSpacing.s),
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
  });
  final List<String> leaving;
  final int joining;

  @override
  ConsumerState<ChangePlanScreen> createState() => _ChangePlanState();
}

class _ChangePlanState extends ConsumerState<ChangePlanScreen> {
  int? _threshold;
  List<InTheWayItem> _blocked = const [];
  final _wayKey = GlobalKey();
  rust.MemberChangeProposed? _proposed;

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
      if (mounted) setState(() => _blocked = const []);
    } on ZafeError catch (e) {
      final ids = inTheWay(e);
      if (ids.isEmpty) {
        if (e.kind == ZafeErrorKind.proposeChangeAgain) {
          throw ZafeError(
            kind: ZafeErrorKind.other,
            message: e.message,
            endpoint: e.endpoint,
          );
        }
        rethrow;
      }
      if (mounted) {
        setState(() => _blocked = ids);
        showInTheWay(_wayKey);
      }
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
    final policy = ref.watch(policyProvider).value?.now;
    final me = vault.myKeyHex;
    final n = summary.members.length - widget.leaving.length + widget.joining;
    final k = (_threshold ?? summary.threshold).clamp(2, n < 2 ? 2 : n);
    final stays = summary.members.length - widget.leaving.length;
    final strands = stays < summary.threshold;
    final title = widget.leaving.isEmpty
        ? 'Add a signer'
        : widget.joining == 0
        ? 'Remove ${memberLabel(widget.leaving.first, me: me, names: names)}'
        : 'Replace ${memberLabel(widget.leaving.first, me: me, names: names)}';
    Widget stepButton(String icon, VoidCallback? onTap) => AppButton(
      size: AppButtonSize.medium,
      variant: AppButtonVariant.secondary,
      onPressed: onTap,
      child: AppIcon(icon, size: 18),
    );
    return ZafeScreen(
      title: title,
      bottom: n < 2
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_blocked.isNotEmpty)
                  InTheWay(key: _wayKey, items: _blocked),
                ActionButton(
                  label: widget.joining > 0 ? 'Propose and invite' : 'Propose',
                  doneLabel: 'Proposed',
                  errorFallback:
                      'Couldn\'t propose this now. If the spending policy is changing, try again once it has.',
                  onPressed: () => _propose(k),
                  onDone: () {
                    final proposed = _proposed;
                    if (!mounted || proposed == null) return;
                    context.pushReplacement(
                      proposed.invite == null
                          ? '/signers/change/${proposed.id}'
                          : '/signers/change/${proposed.id}/invite?new=1',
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
                  SignerRow(
                    keyHex: key,
                    me: me,
                    name: names.nameOf(key),
                    trailing: SignerTag(
                      label: 'Leaves',
                      color: colors.text.secondary,
                      background: colors.background.neutralSubtleOpacity,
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
                    widget.joining == 1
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
        MobileSurfaceCard(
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
        if (k != summary.threshold || n != summary.members.length) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Now ${summary.threshold} of ${summary.members.length}',
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ],
        if (k == n && summary.threshold != summary.members.length) ...[
          const SizedBox(height: AppSpacing.xs),
          PageNote(
            'Every signer must approve every payment. One phone lost without a backup locks the vault.',
            warning: true,
          ),
        ],
        if (strands) ...[
          const SizedBox(height: AppSpacing.xs),
          PageNote(
            'Fewer than ${summary.threshold} of today\'s signers stay, so money that reaches the old address later can\'t be moved.',
            warning: true,
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        const PointRow(
          icon: AppIcons.wallet,
          title: 'The vault gets a new address',
          body: 'Give the new one to whoever pays you. Stop using the old one.',
        ),
        PointRow(
          icon: AppIcons.time,
          title:
              'The money moves after ${summary.threshold} of ${summary.members.length} approve',
          body: policy == null
              ? 'No new payments from approval until it has moved.'
              : 'After the policy\'s wait. No new payments from approval until it has moved.',
        ),
        PointRow(
          icon: AppIcons.lock,
          title: widget.joining > 0
              ? 'Safety words, then new backups'
              : 'New backups first',
          body: widget.joining > 0
              ? 'Each signer compares four words with the new signer and saves a new backup before approving.'
              : 'Each signer saves a new backup before approving.',
          last: true,
        ),
      ],
    );
  }
}

class ChangeInviteScreen extends ConsumerWidget {
  const ChangeInviteScreen({super.key, required this.id, this.fresh = false});
  final String id;
  final bool fresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final name =
        ref.watch(activeVaultNameProvider) ??
        ref.watch(vaultProvider).summary?.name ??
        'the vault';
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
                    'Send it only to the new signer, over a channel you trust. Anyone with it can join.',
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

class ChangeWordsScreen extends ConsumerWidget {
  const ChangeWordsScreen({super.key, required this.id, required this.joiner});
  final String id;
  final String joiner;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final change = ref.watch(memberChangesProvider).byId(id);
    rust.JoinerInfo? info;
    for (final j in change?.joiners ?? const <rust.JoinerInfo>[]) {
      if (j.member == joiner) info = j;
    }
    final words = info?.words;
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
          InfoStrip(
            info?.confirmedByMe ?? false
                ? 'You confirmed these words'
                : 'Waiting for their phone',
            icon: AppIcons.user,
          ),
        ],
      );
    }
    return ZafeScreen(
      title: 'Safety words',
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ActionButton(
            label: 'They match',
            icon: AppIcons.check,
            doneLabel: 'Confirmed',
            onPressed: () async {
              if (!await confirmUnlock(
                context,
                ref,
                reason: 'Confirm these safety words',
                action: 'Confirm',
              )) {
                throw const ActionCancelled();
              }
              await actions.confirmWords(id, joiner, words);
            },
            onDone: leave,
          ),
          const SizedBox(height: AppSpacing.xs),
          AskThenActButton(
            label: 'They differ',
            variant: AppButtonVariant.ghost,
            ask: () => showCancelConfirm(
              context,
              title: canDismiss ? 'The words differ?' : 'Don\'t approve',
              body: canDismiss
                  ? 'Someone else may hold the invite. This removes them, and the new signer can join again.'
                  : mine
                  ? 'Someone else may hold the invite. Take this change back and propose it again.'
                  : 'Someone else may hold the invite. Tell ${memberLabel(change?.proposer ?? '', me: me, names: ref.read(signerNamesProvider))}: only they can take this change back.',
              confirmLabel: canDismiss ? 'They differ' : 'OK',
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
        MobileSurfaceCard(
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
              const SizedBox(height: AppSpacing.s),
              Text(
                'Ask the new signer to read the words beside ${shortKey(me ?? '')} on their phone, on a call or in person.',
                textAlign: TextAlign.center,
                style: AppTypography.bodySmall.copyWith(
                  color: colors.text.secondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class ChangeScreen extends ConsumerStatefulWidget {
  const ChangeScreen({super.key, required this.id});
  final String id;

  @override
  ConsumerState<ChangeScreen> createState() => _ChangeScreenState();
}

class _ChangeScreenState extends ConsumerState<ChangeScreen> {
  List<InTheWayItem> _blocked = const [];
  final _wayKey = GlobalKey();
  String? _note;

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

  bool _backedUp = false;

  Future<void> _backUp() async {
    if (!_backedUp) {
      await _actions.saveNext(widget.id);
      if (!mounted) return;
      await context.push('/export');
      final id = ref.read(vaultProvider).activeId;
      if (id == null || !(await VaultSummaries.read(id)).backedUp) {
        throw const ActionCancelled();
      }
      _backedUp = true;
    }
    await _actions.ready(widget.id);
  }

  Future<void> _approve() async {
    if (!await _unlock(
      'Approve this change of signers. It can\'t be undone.',
      'Approve',
    )) {
      throw const ActionCancelled();
    }
    try {
      try {
        await _actions.approve(widget.id);
      } on ZafeError catch (e) {
        if (e.kind != ZafeErrorKind.saveNextVaultFirst) rethrow;
        _backedUp = false;
        await _backUp();
        await _actions.approve(widget.id);
      }
      if (mounted) setState(() => _blocked = const []);
    } on ZafeError catch (e) {
      final ids = inTheWay(e);
      if (ids.isEmpty) rethrow;
      if (mounted) {
        setState(() => _blocked = ids);
        showInTheWay(_wayKey);
      }
      throw const ActionCancelled();
    }
  }

  Future<void> _follow() async {
    if (!await _unlock('Switch to the new vault', 'Switch')) {
      throw const ActionCancelled();
    }
    if (!await _actions.follow()) {
      if (mounted) {
        setState(() => _note = 'Not yet. Try again in a few minutes.');
      }
      throw const ActionCancelled();
    }
  }

  Widget _primary(rust.MemberChangeInfo c, ChangeButton b) {
    switch (b.act) {
      case ChangeAct.showInvite:
        return AppButton(
          expand: true,
          onPressed: () => context.push('/signers/change/${c.id}/invite'),
          child: Text(b.label),
        );
      case ChangeAct.compareWords:
        final next = joinersToCompare(c).firstOrNull;
        return AppButton(
          expand: true,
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
          icon: AppIcons.lock,
          doneLabel: 'Saved',
          resetAfterDone: true,
          onPressed: _backUp,
        );
      case ChangeAct.approve:
        return ActionButton(
          label: b.label,
          icon: AppIcons.check,
          doneLabel: 'Approved',
          resetAfterDone: true,
          onPressed: _approve,
        );
      case ChangeAct.follow:
        return ActionButton(
          label: b.label,
          doneLabel: 'Switched',
          onPressed: _follow,
          onDone: () {
            if (mounted) context.go('/home');
          },
        );
      case ChangeAct.takeBack || ChangeAct.callOff || ChangeAct.removeVault:
        return const SizedBox.shrink();
    }
  }

  Widget _secondary(rust.MemberChangeInfo c, ChangeButton b) {
    switch (b.act) {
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
          variant: AppButtonVariant.ghost,
          ask: () => showCancelConfirm(
            context,
            title: 'Cancel the change?',
            body:
                'It takes ${c.oldThreshold} of ${c.oldMembers} signers. Until they approve, the vault still moves.',
            confirmLabel: 'Ask to cancel',
          ),
          act: () async {
            if (!await _unlock('Cancel this change', 'Cancel')) return false;
            final payment = await _actions.callOff(c.id);
            if (mounted) openProposal(context, payment);
            return false;
          },
        );
      case ChangeAct.removeVault:
        return AppButton(
          expand: true,
          variant: AppButtonVariant.ghost,
          onPressed: () {
            final vault = ref.read(vaultProvider);
            unawaited(
              confirmRemoveVault(
                context,
                ref,
                vaultId: vault.activeId!,
                name: vault.summary?.name ?? 'this vault',
              ),
            );
          },
          child: Text(b.label),
        );
      case ChangeAct.showInvite ||
          ChangeAct.compareWords ||
          ChangeAct.backUp ||
          ChangeAct.approve ||
          ChangeAct.follow:
        return const SizedBox.shrink();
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
    final model = changePage(input);
    final names = ref.watch(signerNamesProvider);
    final me = ref.watch(vaultProvider).myKeyHex;
    final hasBottom = model.primary != null || model.secondary != null;
    return ZafeScreen(
      title: 'Signer change',
      bottom: !hasBottom
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_blocked.isNotEmpty)
                  InTheWay(key: _wayKey, items: _blocked),
                if (_note case final note?) ...[
                  PageNote(note),
                  const SizedBox(height: AppSpacing.xs),
                ],
                if (model.primary case final b?) _primary(c, b),
                if (model.primary != null && model.secondary != null)
                  const SizedBox(height: AppSpacing.xs),
                if (model.secondary case final b?) _secondary(c, b),
              ],
            ),
      children: [
        const SizedBox(height: AppSpacing.s),
        Text(
          c.proposer == me
              ? 'You asked to change signers'
              : '${memberLabel(c.proposer, me: me, names: names)} asks to change signers',
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          model.headline,
          textAlign: TextAlign.center,
          style: AppTypography.headlineLarge.copyWith(
            color: colors.text.accent,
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
        InfoStrip(
          model.stripTitle,
          body: model.stripBody,
          icon: model.stripIcon,
        ),
        for (final warning in model.warnings) ...[
          const SizedBox(height: AppSpacing.s),
          AlertCard(warning),
        ],
        if (c.leaving.isNotEmpty || c.joiners.any((j) => j.member != null)) ...[
          const SizedBox(height: AppSpacing.md),
          MobileSurfaceCard(
            cornerRadius: AppRadii.large,
            child: Column(
              children: [
                for (final key in c.leaving)
                  SignerRow(
                    keyHex: key,
                    me: me,
                    name: names.nameOf(key),
                    trailing: SignerTag(
                      label: 'Leaves',
                      color: colors.text.secondary,
                      background: colors.background.neutralSubtleOpacity,
                    ),
                  ),
                for (final j in c.joiners)
                  if (j.member case final key?)
                    SignerRow(
                      keyHex: key,
                      me: me,
                      name: names.nameOf(key),
                      trailing: SignerTag(
                        label: j.confirmedByMe || !changeOpen(c)
                            ? 'Joins'
                            : 'Not compared',
                        color: j.confirmedByMe || !changeOpen(c)
                            ? colors.text.brand
                            : colors.text.warning,
                        background: colors.background.neutralSubtleOpacity,
                      ),
                    ),
              ],
            ),
          ),
        ],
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
