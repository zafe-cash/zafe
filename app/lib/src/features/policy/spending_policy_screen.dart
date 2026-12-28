import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide StepState;

import '../../core/layout/mobile/seen_gate.dart';
import '../../core/config/network_config.dart';
import '../../core/errors/zafe_error_copy.dart' show UserFacingError;
import '../../core/formatting/chain_day.dart';
import '../../core/formatting/member_label.dart';
import '../../core/formatting/zec_amount.dart';
import '../send/send_screen.dart' show zecDecimal;
import '../home/server_trust.dart'
    show ServerTrustCards, approvingIsPaused, hiddenActivityProvider;
import '../../core/layout/mobile/app_mobile_sheet.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/security/unlock_gate.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/action_button.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_loading_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../../core/widgets/decimal_amount_input_formatter.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../core/widgets/mobile_text_field.dart';
import '../../core/widgets/point_row.dart';
import '../../providers/chain_clock_provider.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/policy_provider.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../../rust/api/payments.dart' as payments_api;
import '../../rust/api/vault.dart' show SpendingPolicy;
import '../../rust/api/vault_ops.dart' as rust;
import '../payments/payment_page_model.dart' show daysText, joinAnd;
import '../signers/join_change_screen.dart' show notASignerYet;
import '../payments/payment_widgets.dart';
import '../proposals/declined_card.dart';
import '../proposals/objection_words.dart';
import '../proposals/proposal_timeline.dart';
import '../proposals/tell_sheet.dart' show showTellSheet;
import '../payments/payment_acts.dart' show kNoUndo;
import 'policy_words.dart';
import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../core/security/unlock_act.dart';
import '../../core/storage/member_names.dart';
import '../../desktop/desk_dial.dart';
import '../../desktop/desk_document.dart';
import '../../desktop/desk_group.dart';
import '../../desktop/desk_trust.dart';
import '../../desktop/desk_scene.dart' show deskIsShort;
import '../../desktop/desktop_dialog.dart' show DeskDialog, showDeskDialog;
import '../../desktop/desktop_kit.dart';
import '../../desktop/desktop_page.dart';
import '../../desktop/desktop_frame.dart' show DeskLocation;

part '../../desktop/desk_limit.dart';

void _leave(BuildContext context) =>
    context.canPop() ? context.pop() : context.go('/spending-policy');

const kPolicyPeriods = [1, 7, 30];
const kPolicyDelays = [1, 3, 7];

List<(String, String)> ruleParts(
  SpendingPolicy policy,
  int threshold,
  int members,
) => [
  (
    'Up to ${limitText(policy)} in ${daysText(policy.periodDays)}',
    'Goes out when $threshold of $members approve.',
  ),
  ('Over the limit', approveInTime(policy)),
];

const kLimitTitle = 'Spending limit';
const kChangeTitle = 'Limit change';
const kLimitNotLoaded = 'Couldn\'t load the limit.';
const kSetLimit = 'Set a limit';
const kEnforced = 'How it\'s enforced';
const kCancelChange = 'Ask to cancel the change';
const kWhatCounts =
    'What left, and payments still open. Payments that waited don\'t count.';
const kAskOff = 'Ask to turn it off';
const kProposeLimit = 'Propose and approve';
const kLimitEvery = 'Every';
const kLimitDelay = 'Over the limit, goes out after';
const kChangeOver = 'This change is over';
const kChangeStaysSet = 'Until then the change stays set.';

List<(String, String, String)> enforcedPoints(int threshold, int members) => [
  (
    AppIcons.globe,
    'The network holds the wait',
    'A payment that waits can\'t be confirmed before its date, whatever app anyone uses.',
  ),
  (
    AppIcons.users,
    'Signers\' apps count the limit',
    'Each Zafe adds up what left and won\'t approve past the limit without the wait. $threshold signers on other software can skip it.',
  ),
  (
    AppIcons.warningCircle,
    'A cancel can fail',
    'It needs the approvers\' apps to help. Zafe always does. Other software may not, and then the payment goes out.',
  ),
  (
    AppIcons.user,
    'A signer who cancels everything',
    'The others can remove them in Signers. That takes $threshold of $members.',
  ),
];

String countedLabel(SpendingPolicy now) =>
    'Counted in the last ${daysText(now.periodDays)}';

String countedOf(BigInt counted, SpendingPolicy now) =>
    '${ZecAmount.fromZatoshi(counted).activity.amountText} of ${limitText(now)}';

String limitNow(SpendingPolicy now) => 'Now ${limitText(now)}';

String everyPayment(int k, int n) =>
    'Every payment goes out when $k of $n approve.';

List<(String, String, String)> firstLimitPoints(int k, int n) => [
  (
    AppIcons.time,
    'Payments past a limit wait',
    'You set the limit and how long: 2, 4 or 8 days.',
  ),
  (
    AppIcons.cross,
    'Any signer can cancel one that waits',
    'Time to notice a payment nobody expected.',
  ),
  (
    AppIcons.users,
    'Setting or changing it takes $k of $n',
    'Raising it or turning it off waits too.',
  ),
];

String _needs(rust.PolicyChangeInfo change, int k) {
  final missing = k - change.approvals.length;
  return '$missing more approval${missing == 1 ? '' : 's'}';
}

(String, String) _scheduledWords(
  rust.PolicyInfo policy,
  ChainClock? clock,
  String? me,
  SignerNames names, {
  required bool isNoteBelow,
}) {
  final at = policy.nextHeight!;
  final by = _scheduled(policy);
  final who = by == null
      ? ''
      : ' Approved by ${joinAnd([for (final a in by.approvals)
          if (a.author != me) memberLabel(a.author, me: me, names: names), if (by.approvals.any((a) => a.author == me)) 'you'])}.';
  return (
    clock == null ? 'Changes soon' : 'Changes ${clock.day(at)}',
    '${changeSummary(policy.now, policy.next)}.$who${isNoteBelow ? '' : ' $kOneCantStopChange'}',
  );
}

(String, String) _openWords(
  rust.PolicyInfo policy,
  rust.PolicyChangeInfo open,
  ChainClock? clock,
  int k,
) {
  final by = open.approveByHeight;
  final starts = open.startsAtHeight;
  final need = 'Needs ${_needs(open, k)}';
  return (
    by == null || clock == null ? need : '$need by ${clock.day(by)}',
    [
      '${changeSummary(policy.now, open.policy)}.',
      if (starts != null && clock != null)
        'Starts ${clock.day(starts)}, if approved in time.'
      else
        'Starts when approved.',
    ].join(' '),
  );
}

String _undoTitle(rust.PolicyChangeInfo undo, int k) =>
    'Cancelling it needs ${_needs(undo, k)}';

rust.PolicyChangeInfo? _undoOf(rust.PolicyInfo policy) {
  final open = _openChange(policy);
  return policy.nextHeight != null && open != null && open.policy == policy.now
      ? open
      : null;
}

Future<void> _askToKeep(
  BuildContext context,
  WidgetRef ref,
  rust.PolicyInfo policy,
) async {
  if (!await confirmUnlock(
    context,
    ref,
    reason: 'Propose keeping the current limit',
    action: 'Propose',
    act: UnlockAct(
      title: kCancelChange,
      facts: [
        ('Stops', changeSummary(policy.now, policy.next)),
        ('Keeps', policyShort(policy.now)),
      ],
    ),
  )) {
    throw const ActionCancelled();
  }
  await ref.read(policyActionsProvider).propose(policy.now);
}

typedef LimitStrip = ({String title, String? body, bool waits});

LimitStrip _quoteWords(
  rust.PolicyChangeQuote quote,
  SpendingPolicy? now,
  SpendingPolicy? typed,
  ChainClock? clock,
  int k,
  int n,
) {
  final starts = quote.startsAtHeight;
  final by = quote.approveByHeight;
  if (typed == null) {
    return (
      title: starts == null || clock == null
          ? 'Turns off when $k of $n approve'
          : 'Turns off ${clock.day(starts)}',
      body: '${_until(by, clock, k, n)}$_afterOff',
      waits: true,
    );
  }
  if (starts == null) {
    return (
      title: 'Starts when $k of $n approve',
      body: now == null
          ? null
          : 'This ${changeVerb(now, typed, PolicyChangeKind.stricter)}, so it doesn\'t wait.',
      waits: false,
    );
  }
  return (
    title: clock == null ? 'Starts later' : 'Starts ${clock.day(starts)}',
    body:
        '${_until(by, clock, k, n)}This ${changeVerb(now, typed, PolicyChangeKind.looser)}, so it waits.',
    waits: true,
  );
}

enum ChangeMark { waits, done, over }

typedef ChangeStrip = ({String title, String? body, ChangeMark mark});

ChangeStrip _changeWords(
  rust.PolicyChangeInfo c,
  PolicyChangeKind kind,
  ChainClock? clock,
  int k,
  int n,
) {
  final starts = c.startsAtHeight;
  final by = c.approveByHeight;
  if (c.lapsed) {
    return (
      title: 'Not approved in time',
      body: 'Nothing changed.',
      mark: ChangeMark.over,
    );
  }
  if (c.accepted) {
    return (
      title: starts == null || clock == null
          ? 'Approved'
          : clock.reached(starts)
          ? 'Started ${dayOf(clock.at(starts))}'
          : 'Starts ${clock.day(starts)}',
      body: null,
      mark: ChangeMark.done,
    );
  }
  if (starts == null) {
    return (
      title: 'Starts when $k of $n approve',
      body: null,
      mark: ChangeMark.done,
    );
  }
  return (
    title: kind == PolicyChangeKind.off
        ? clock == null
              ? 'Turns off later, if approved'
              : 'Turns off ${clock.day(starts)}, if approved'
        : clock == null
        ? 'Starts later, if approved'
        : 'Starts ${clock.day(starts)}, if approved',
    body: [
      if (kind == PolicyChangeKind.off) _afterOff,
      if (by != null && clock != null)
        'Ends if $k of $n haven\'t approved by ${clock.day(by)}.',
    ].join(' '),
    mark: ChangeMark.waits,
  );
}

String _approveLabel(
  SpendingPolicy? now,
  SpendingPolicy? next,
  PolicyChangeKind kind,
) => switch (kind) {
  PolicyChangeKind.looser =>
    changeVerb(now, next, kind) == 'raises the limit'
        ? 'Approve raising the limit'
        : 'Approve the looser limit',
  PolicyChangeKind.stricter => 'Approve',
  PolicyChangeKind.off => 'Approve turning it off',
};

List<TimelineStep> _changeSteps(
  rust.PolicyChangeInfo change,
  String? me,
  SignerNames names,
) => [
  TimelineStep(
    StepState.done,
    change.author == me
        ? 'You proposed'
        : 'Proposed by ${memberLabel(change.author, me: me, names: names)}',
    change.createdAt > BigInt.zero ? momentOfSeconds(change.createdAt) : null,
  ),
  for (final a in change.approvals)
    TimelineStep(
      StepState.done,
      a.author == me
          ? 'You approved'
          : 'Approved by ${memberLabel(a.author, me: me, names: names)}',
      a.at > BigInt.zero ? momentOfSeconds(a.at) : null,
    ),
  for (final d in change.declined)
    TimelineStep(
      StepState.failed,
      d.member == me
          ? 'You declined'
          : 'Declined by ${memberLabel(d.member, me: me, names: names)}',
      d.at > BigInt.zero ? momentOfSeconds(d.at) : null,
    ),
];

class _ChangeView {
  _ChangeView(this.change, this.policy, WidgetRef ref)
    : clock = ref.watch(chainClockProvider),
      vault = ref.watch(vaultProvider),
      names = ref.watch(signerNamesProvider),
      vaultName =
          ref.watch(activeVaultNameProvider) ??
          ref.watch(vaultProvider).summary?.name ??
          'the vault';

  final String vaultName;
  final rust.PolicyChangeInfo change;
  final rust.PolicyInfo policy;
  final ChainClock? clock;
  final VaultState vault;
  final SignerNames names;

  String? get me => vault.myKeyHex;
  int get k => vault.summary!.threshold;
  int get n => vault.summary!.members.length;
  SpendingPolicy? get now => policy.now;
  String get who => memberLabel(change.author, me: me, names: names);
  PolicyChangeKind get kind =>
      changeKind(change.policy, waits: change.startsAtHeight != null);
  bool get keeps =>
      policy.nextHeight != null && now != null && change.policy == now;
  bool get canApprove =>
      vault.canSign && changeOpen(change) && !change.approvedByMe;
  bool get canDecline =>
      canApprove && change.author != me && !_decliners.contains(me);
  bool get canWarn => canApprove && !keeps && change.author != me;
  ChangeStrip get strip => _changeWords(change, kind, clock, k, n);
  String get approveLabel => _approveLabel(now, change.policy, kind);
  String get asks =>
      '${change.author == me ? 'You asked' : '$who ${changeOpen(change) ? 'asks' : 'asked'}'} to ${change.policy == null ? 'turn off the limit' : 'change the spending limit'}';
  List<String> get parts => keeps
      ? ['Keep ${policyShort(now)}']
      : change.policy == null && changeOpen(change)
      ? ['$kTurnOff?']
      : changedParts(now, change.policy);
  String get below => keeps
      ? 'Stops the change${clock == null ? '' : ' set for ${clock!.day(policy.nextHeight!)}'}: ${changeSummary(now, policy.next)}'
      : unchangedParts(now, change.policy);
  String? get tag => keeps || change.policy == null
      ? null
      : changeTag(now, change.policy, kind);
  SayNoWords? get sayNo {
    final verb = changeVerb(now, change.policy, kind);
    final words = sayNoWords(
      threshold: k,
      members: vault.summary!.members,
      approvals: [for (final a in change.approvals) a.author],
      declined: _decliners,
      canDecline: canDecline && !keeps,
      proposer: change.author,
      me: me,
      nameOf: (key) => memberLabel(key, me: me, names: names),
      one: keeps ? 'keeps the limit' : verb,
      many: keeps ? 'keep the limit' : verb.replaceFirst('s ', ' '),
      canGoWrong: !keeps,
    );
    if (!keeps || words == null) return words;
    return (
      title: words.title,
      body: [?words.body, 'Without enough, the change goes ahead.'].join(' '),
    );
  }

  Iterable<String> get _decliners => change.declined.map((d) => d.member);

  DeclinedWords? get declined => !changeOpen(change)
      ? null
      : declinedWords(
          threshold: k,
          members: vault.summary!.members,
          approvals: [for (final a in change.approvals) a.author],
          declined: _decliners,
          me: me,
          nameOf: (key) => memberLabel(key, me: me, names: names),
          canApprove: canApprove,
        );

  Future<void> decline(WidgetRef ref) async {
    if (!await ref.read(policyActionsProvider).decline(change.id)) {
      throw const UserFacingError(kNotDeclined);
    }
  }

  void warnOthers(BuildContext context) => unawaited(
    showTellSheet(
      context,
      warnAboutLimit(vaultName: vaultName),
      title: kWarnOthers,
    ),
  );
  String get undoLine => switch (change.startsAtHeight) {
    null => kNoUndo,
    final starts => stopsWhen(clock, starts, k, n),
  };

  Future<void> approve(BuildContext context, WidgetRef ref) async {
    final starts = change.startsAtHeight;
    if (!await confirmUnlock(
      context,
      ref,
      reason: 'Approve this limit change. $undoLine',
      action: 'Approve',
      act: UnlockAct(
        title: approveLabel == 'Approve' ? 'Approve this change' : approveLabel,
        facts: [
          ('Change', keeps ? parts.single : changeSummary(now, change.policy)),
          if (starts != null && clock != null) ('Starts', clock!.day(starts)),
        ],
        line: undoLine,
      ),
    )) {
      throw const ActionCancelled();
    }
    await ref.read(policyActionsProvider).approve(change.id);
  }
}

class PolicyRuleCard extends StatelessWidget {
  const PolicyRuleCard({
    super.key,
    required this.policy,
    required this.threshold,
    required this.members,
  });
  final SpendingPolicy policy;
  final int threshold;
  final int members;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final [rule, over] = ruleParts(policy, threshold, members);
    Widget part(String title, String body) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: AppTypography.labelLarge.copyWith(
            color: colors.text.accent,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: AppSpacing.xxs),
        Text(
          body,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
      ],
    );
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          part(rule.$1, rule.$2),
          const DetailDivider(),
          part(over.$1, over.$2),
        ],
      ),
    );
  }
}

void showEnforcedSheet(
  BuildContext context, {
  required int threshold,
  required int members,
}) => isDesktopPlatform
    ? unawaited(_showDeskEnforced(context, threshold, members))
    : unawaited(_showPhoneEnforced(context, threshold, members));

Future<void> _showPhoneEnforced(
  BuildContext context,
  int threshold,
  int members,
) => showAppMobileSheet<void>(
  context: context,
  builder: (sheet) => MobileModalScaffold(
    title: kEnforced,
    titleMaxLines: 2,
    onClose: () => Navigator.of(sheet).pop(),
    child: Column(
      children: [
        for (final (i, (icon, title, body)) in enforcedPoints(
          threshold,
          members,
        ).indexed)
          PointRow(icon: icon, title: title, body: body, last: i == 3),
        AppButton(
          expand: true,
          variant: AppButtonVariant.ghost,
          onPressed: () {
            Navigator.of(sheet).pop();
            context.go('/signers');
          },
          child: const Text('Open Signers'),
        ),
      ],
    ),
  ),
);

const _afterOff =
    'Once off, no payment waits, and one signer can\'t cancel alone.';

String _until(int? by, ChainClock? clock, int k, int n) =>
    by == null || clock == null
    ? ''
    : 'If $k of $n approve by ${clock.day(by)}. ';

rust.PolicyChangeInfo? _openChange(rust.PolicyInfo policy) {
  for (final change in policy.changes) {
    if (changeOpen(change)) return change;
  }
  return null;
}

rust.PolicyChangeInfo? _scheduled(rust.PolicyInfo policy) {
  if (policy.nextHeight == null) return null;
  for (final change in policy.changes.reversed) {
    if (change.accepted && change.policy == policy.next) return change;
  }
  return null;
}

class SpendingPolicyScreen extends ConsumerWidget {
  const SpendingPolicyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (isDesktopPlatform) return const _DeskLimit();
    final colors = context.colors;
    final loading = ref.watch(policyProvider);
    final policy = loading.value;
    final vault = ref.watch(vaultProvider);
    final summary = vault.summary;
    if (policy == null || summary == null) {
      return ZafeScreen(
        title: kLimitTitle,
        children: [
          const SizedBox(height: 120),
          Center(
            child: loading.hasError
                ? Text(
                    kLimitNotLoaded,
                    style: AppTypography.bodyMedium.copyWith(
                      color: colors.text.secondary,
                    ),
                  )
                : AppLoadingIcon(size: 24, color: colors.icon.muted),
          ),
        ],
      );
    }
    final k = summary.threshold;
    final n = summary.members.length;
    final clock = ref.watch(chainClockProvider);
    final names = ref.watch(signerNamesProvider);
    final me = vault.myKeyHex;
    final now = policy.now;
    final open = _openChange(policy);
    final nextHeight = policy.nextHeight;
    final undo = _undoOf(policy);
    Widget? top;
    if (nextHeight != null) {
      final (title, body) = _scheduledWords(
        policy,
        clock,
        me,
        names,
        isNoteBelow: now != null && undo == null && vault.canSign,
      );
      top = InfoStrip(title, body: body, ring: 0);
    } else if (open != null) {
      final (title, body) = _openWords(policy, open, clock, k);
      top = AppTappable(
        onTap: () => context.push('/spending-policy/change/${open.id}'),
        child: InfoStrip(title, body: body, ring: 0),
      );
    }
    if (undo != null && top != null) {
      top = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          top,
          const SizedBox(height: AppSpacing.s),
          AppTappable(
            onTap: () => context.push('/spending-policy/change/${undo.id}'),
            child: InfoStrip(
              _undoTitle(undo, k),
              body: kChangeStaysSet,
              icon: AppIcons.users,
            ),
          ),
        ],
      );
    }
    final notYet = notASignerYet(ref);
    final busy = open != null || nextHeight != null || notYet;
    if (now == null) {
      return ZafeScreen(
        title: kLimitTitle,
        bottom: busy || !vault.canSign
            ? null
            : AppButton(
                expand: true,
                onPressed: () => context.push('/spending-policy/edit'),
                child: const Text(kSetLimit),
              ),
        children: [
          if (top != null) ...[top, const SizedBox(height: AppSpacing.md)],
          Text(
            everyPayment(k, n),
            style: AppTypography.headlineSmall.copyWith(
              color: colors.text.accent,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          for (final (i, (icon, title, body)) in firstLimitPoints(k, n).indexed)
            PointRow(icon: icon, title: title, body: body, last: i == 2),
        ],
      );
    }
    return ZafeScreen(
      title: kLimitTitle,
      bottom: undo != null || !vault.canSign
          ? null
          : nextHeight != null
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ActionButton(
                  label: kCancelChange,
                  variant: AppButtonVariant.secondary,
                  doneLabel: 'Proposed',
                  resetAfterDone: true,
                  onPressed: () => _askToKeep(context, ref, policy),
                ),
                const SizedBox(height: AppSpacing.xs),
                PageNote(stopsWhen(clock, nextHeight, k, n)),
              ],
            )
          : open != null || notYet
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppButton(
                  expand: true,
                  variant: AppButtonVariant.secondary,
                  onPressed: () => context.push('/spending-policy/edit'),
                  child: const Text('Change'),
                ),
                const SizedBox(height: AppSpacing.xs),
                AppButton(
                  expand: true,
                  variant: AppButtonVariant.ghost,
                  onPressed: () => context.push('/spending-policy/edit?off=1'),
                  child: const Text('Turn off'),
                ),
              ],
            ),
      children: [
        if (top != null) ...[top, const SizedBox(height: AppSpacing.md)],
        PolicyRuleCard(policy: now, threshold: k, members: n),
        const SizedBox(height: AppSpacing.md),
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.md,
          ),
          child: DetailRow(
            label: countedLabel(now),
            value: countedOf(policy.countedZat, now),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        const PageNote(kWhatCounts),
        const SizedBox(height: AppSpacing.s),
        MobileSurfaceCard(
          cornerRadius: AppRadii.large,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xs,
          ),
          child: AppTappable(
            onTap: () => showEnforcedSheet(context, threshold: k, members: n),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                children: [
                  AppIcon(AppIcons.help, size: 20, color: colors.icon.regular),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      kEnforced,
                      style: AppTypography.labelLarge.copyWith(
                        color: colors.text.accent,
                      ),
                    ),
                  ),
                  AppIcon(
                    AppIcons.chevronForward,
                    size: 16,
                    color: colors.icon.muted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class PolicyEditorScreen extends ConsumerStatefulWidget {
  const PolicyEditorScreen({super.key, this.turnOff = false});
  final bool turnOff;

  @override
  ConsumerState<PolicyEditorScreen> createState() => _PolicyEditorState();
}

class _PolicyEditorState extends ConsumerState<PolicyEditorScreen> {
  final _limit = TextEditingController();
  final _focus = FocusNode();
  int _period = 7;
  int _delay = 1;
  bool _seeded = false;
  Timer? _soon;
  rust.PolicyChangeQuote? _quote;
  String? _quoteFor;
  String? _quoteError;
  String? _wanted;

  @override
  void dispose() {
    _soon?.cancel();
    _limit.dispose();
    _focus.dispose();
    super.dispose();
  }

  SpendingPolicy? get _typed {
    if (widget.turnOff) return null;
    final zat = payments_api.parseZec(text: _limit.text.trim());
    if (zat == null || zat <= BigInt.zero) return null;
    return SpendingPolicy(
      limitZat: zat,
      periodDays: _period,
      delayDays: _delay,
    );
  }

  String _keyOf(SpendingPolicy? p) =>
      p == null ? 'off' : '${p.limitZat}|${p.periodDays}|${p.delayDays}';

  void _quoteSoon() {
    _soon?.cancel();
    final typed = _typed;
    if (typed == null && !widget.turnOff) {
      setState(() {
        _quote = null;
        _quoteFor = null;
      });
      return;
    }
    final key = _keyOf(typed);
    _wanted = key;
    _soon = Timer(const Duration(milliseconds: 350), () async {
      try {
        final quote = await ref.read(policyActionsProvider).quote(typed);
        if (!mounted || _wanted != key) return;
        setState(() {
          _quote = quote;
          _quoteFor = key;
          _quoteError = null;
        });
      } catch (e) {
        if (!mounted || _wanted != key) return;
        setState(() {
          _quote = null;
          _quoteFor = null;
          _quoteError = 'Couldn\'t check when it would apply.';
        });
      }
    });
  }

  UnlockAct _act(SpendingPolicy? typed) {
    final now = ref.read(policyProvider).value?.now;
    final starts = _quote?.startsAtHeight;
    final clock = ref.read(chainClockProvider);
    return UnlockAct(
      title: typed == null
          ? 'Ask to turn off the limit'
          : 'Propose and approve this limit',
      facts: [
        (now == null ? 'Limit' : 'Change', changeSummary(now, typed)),
        if (starts != null && clock != null) ('Starts', clock.day(starts)),
      ],
    );
  }

  Future<void> _propose() async {
    final typed = _typed;
    if (!await confirmUnlock(
      context,
      ref,
      reason: 'Propose and approve this limit',
      action: 'Propose',
      act: _act(typed),
    )) {
      throw const ActionCancelled();
    }
    await ref.read(policyActionsProvider).propose(typed);
  }

  String get _proposeLabel {
    final label = widget.turnOff ? kAskOff : kProposeLimit;
    return ref.watch(hiddenActivityProvider) == null ? label : '$label anyway';
  }

  void _changed() {
    setState(() {});
    _quoteSoon();
  }

  void _pickPeriod(int days) {
    setState(() => _period = days);
    _quoteSoon();
  }

  void _pickDelay(int days) {
    setState(() => _delay = days);
    _quoteSoon();
  }

  Widget _choices(
    String label,
    List<int> options,
    int selected,
    int Function(int) shown,
    ValueChanged<int> onPick,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: AppTypography.labelMedium.copyWith(
          color: context.colors.text.secondary,
        ),
      ),
      const SizedBox(height: AppSpacing.xs),
      Row(
        children: [
          for (final o in options) ...[
            if (o != options.first) const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: AppButton(
                expand: true,
                size: AppButtonSize.medium,
                variant: o == selected
                    ? AppButtonVariant.primary
                    : AppButtonVariant.secondary,
                onPressed: () {
                  onPick(o);
                  _quoteSoon();
                },
                child: Text(daysText(shown(o))),
              ),
            ),
          ],
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final policy = ref.watch(policyProvider).value;
    final summary = ref.watch(vaultProvider).summary;
    final clock = ref.watch(chainClockProvider);
    if (policy == null || summary == null) {
      return isDesktopPlatform
          ? const DeskLoading()
          : const ZafeScreen(title: kLimitTitle, children: []);
    }
    final now = policy.now;
    if (!_seeded) {
      _seeded = true;
      if (now != null) {
        _limit.text = zecDecimal(now.limitZat);
        _period = now.periodDays;
        _delay = now.delayDays;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && (widget.turnOff || now == null)) _quoteSoon();
      });
    }
    final k = summary.threshold;
    final n = summary.members.length;
    final typed = _typed;
    final same = !widget.turnOff && typed != null && typed == now;
    final quote = _quoteFor == _keyOf(typed) ? _quote : null;
    final starts = quote?.startsAtHeight;
    final by = quote?.approveByHeight;
    final words = quote == null || same
        ? null
        : _quoteWords(quote, now, typed, clock, k, n);
    final strip = words == null
        ? null
        : words.waits
        ? InfoStrip(words.title, body: words.body)
        : InfoStrip(words.title, body: words.body, icon: AppIcons.checkCircle);
    final ready = quote != null && !same && (widget.turnOff || typed != null);
    if (isDesktopPlatform) {
      return _desk(
        now: now,
        typed: typed,
        words: words,
        ready: ready,
        k: k,
        n: n,
        seen: (typed, widget.turnOff, starts, by),
        share: starts == null || clock == null ? null : 0,
      );
    }
    return ZafeScreen(
      title: kLimitTitle,
      commits: true,
      bottom: ActionButton(
        label: _proposeLabel,
        variant: ref.watch(hiddenActivityProvider) == null
            ? AppButtonVariant.primary
            : AppButtonVariant.secondary,
        doneLabel: 'Proposed',
        enabled: ready && !approvingIsPaused(ref),
        afterSeen: true,
        onPressed: _propose,
        onDone: () {
          if (mounted) _leave(context);
        },
      ),
      children: [
        const ServerTrustCards(),
        if (widget.turnOff) ...[
          const SizedBox(height: AppSpacing.md),
          Text(
            '$kTurnOff?',
            textAlign: TextAlign.center,
            style: AppTypography.headlineLarge.copyWith(
              color: colors.text.accent,
            ),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            unchangedParts(now, null),
            textAlign: TextAlign.center,
            style: AppTypography.bodyMedium.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ] else ...[
          Text(
            'Limit',
            style: AppTypography.labelMedium.copyWith(
              color: colors.text.secondary,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          MobileTextField(
            controller: _limit,
            focusNode: _focus,
            hintText: '50',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              DecimalAmountInputFormatter(maxFractionDigits: 8, maxLength: 17),
            ],
            onChanged: (_) => _changed(),
            trailing: Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
              child: Text(
                kZcashDefaultCurrencyTicker,
                style: AppTypography.labelLarge.copyWith(
                  color: colors.text.secondary,
                ),
              ),
            ),
          ),
          if (now != null &&
              typed != null &&
              typed.limitZat != now.limitZat) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              limitNow(now),
              style: AppTypography.bodySmall.copyWith(
                color: colors.text.secondary,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          _choices(
            kLimitEvery,
            kPolicyPeriods,
            _period,
            (d) => d,
            (d) => setState(() => _period = d),
          ),
          const SizedBox(height: AppSpacing.md),
          _choices(
            kLimitDelay,
            kPolicyDelays,
            _delay,
            (d) => d + 1,
            (d) => setState(() => _delay = d),
          ),
          if (typed != null) ...[
            const SizedBox(height: AppSpacing.md),
            PolicyRuleCard(policy: typed, threshold: k, members: n),
          ],
        ],
        if (strip != null) ...[
          const SizedBox(height: AppSpacing.s),
          MustSee(what: (typed, widget.turnOff, starts, by), child: strip),
        ],
        if (_quoteError case final error?) ...[
          const SizedBox(height: AppSpacing.s),
          PageNote(error, warning: true),
        ],
      ],
    );
  }
}

class PolicyChangeScreen extends ConsumerWidget {
  const PolicyChangeScreen({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (isDesktopPlatform) return _DeskLimitChange(id: id);
    final colors = context.colors;
    final policy = ref.watch(policyProvider).value;
    final summary = ref.watch(vaultProvider).summary;
    rust.PolicyChangeInfo? change;
    for (final c in policy?.changes ?? const <rust.PolicyChangeInfo>[]) {
      if (c.id == id) change = c;
    }
    if (policy == null || summary == null) {
      return ZafeScreen(
        title: kChangeTitle,
        children: [
          const SizedBox(height: 120),
          Center(child: AppLoadingIcon(size: 24, color: colors.icon.muted)),
        ],
      );
    }
    if (change == null) {
      return ZafeScreen(
        title: kChangeTitle,
        children: [
          const SizedBox(height: AppSpacing.md),
          const InfoStrip(kChangeOver, icon: AppIcons.cross),
        ],
      );
    }
    final view = _ChangeView(change, policy, ref);
    final words = view.strip;
    final strip = switch (words.mark) {
      ChangeMark.waits => InfoStrip(words.title, body: words.body),
      ChangeMark.done => InfoStrip(
        words.title,
        body: words.body,
        icon: AppIcons.checkCircle,
      ),
      ChangeMark.over => InfoStrip(
        words.title,
        body: words.body,
        icon: AppIcons.cross,
      ),
    };
    return ZafeScreen(
      title: kChangeTitle,
      commits: true,
      bottom: !view.canApprove
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ActionButton(
                  label: ref.watch(hiddenActivityProvider) == null
                      ? view.approveLabel
                      : kApproveAnyway,
                  variant: ref.watch(hiddenActivityProvider) == null
                      ? AppButtonVariant.primary
                      : AppButtonVariant.secondary,
                  icon: AppIcons.check,
                  doneLabel: 'Approved',
                  enabled: !approvingIsPaused(ref),
                  afterSeen: true,
                  onPressed: () => view.approve(context, ref),
                  onDone: () {
                    if (context.mounted) _leave(context);
                  },
                ),
                if (view.canDecline || view.canWarn) ...[
                  const SizedBox(height: AppSpacing.xs),
                  SayNoButtons(
                    decline: !view.canDecline
                        ? null
                        : ActionButton(
                            label: kDecline,
                            variant: AppButtonVariant.secondary,
                            doneLabel: kDeclined,
                            onPressed: () => view.decline(ref),
                          ),
                    onWarn: view.canWarn
                        ? () => view.warnOthers(context)
                        : null,
                  ),
                ],
              ],
            ),
      children: [
        const SizedBox(height: AppSpacing.md),
        if (view.canApprove) const ServerTrustCards(),
        DeclinedCard(view.declined),
        Center(child: SignerTile(keyHex: change.author, size: 56)),
        const SizedBox(height: AppSpacing.s),
        Text(
          view.asks,
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        for (final part in view.parts)
          MustSee(
            what: part,
            child: Text(
              part,
              textAlign: TextAlign.center,
              style: AppTypography.headlineLarge.copyWith(
                color: colors.text.accent,
              ),
            ),
          ),
        if (view.below.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xxs),
          Text(
            view.below,
            textAlign: TextAlign.center,
            style: AppTypography.bodyMedium.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ],
        if (view.tag case final tag?) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            tag,
            textAlign: TextAlign.center,
            style: AppTypography.labelLarge.copyWith(
              color: view.kind == PolicyChangeKind.stricter
                  ? colors.text.brand
                  : colors.text.warning,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        MustSee(what: (view.kind, change.startsAtHeight), child: strip),
        if (view.canApprove) SayNoStrip(view.sayNo),
        const SizedBox(height: AppSpacing.md),
        ProposalTimeline(steps: _changeSteps(change, view.me, view.names)),
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }
}
