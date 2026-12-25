import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide StepState;

import '../../core/layout/mobile/seen_gate.dart';
import '../../core/config/network_config.dart';
import '../../core/formatting/chain_day.dart';
import '../../core/formatting/member_label.dart';
import '../../core/formatting/zec_amount.dart';
import '../send/send_screen.dart' show zecDecimal;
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
import '../../providers/vault_provider.dart';
import '../../rust/api/payments.dart' as payments_api;
import '../../rust/api/vault.dart' show SpendingPolicy;
import '../../rust/api/vault_ops.dart' as rust;
import '../payments/payment_page_model.dart' show daysText, joinAnd;
import '../signers/join_change_screen.dart' show notASignerYet;
import '../payments/payment_widgets.dart';
import '../proposals/proposal_timeline.dart';
import 'policy_words.dart';

void _leave(BuildContext context) =>
    context.canPop() ? context.pop() : context.go('/spending-policy');

const kPolicyPeriods = [1, 7, 30];
const kPolicyDelays = [1, 3, 7];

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
          part(
            'Up to ${limitText(policy)} in ${daysText(policy.periodDays)}',
            'Goes out when $threshold of $members approve.',
          ),
          const DetailDivider(),
          part(
            'Over the limit',
            'Waits ${daysText(shownDelayDays(policy))}, and any signer can cancel. It must be approved in the first day.',
          ),
        ],
      ),
    );
  }
}

void showEnforcedSheet(
  BuildContext context, {
  required int threshold,
  required int members,
}) => showAppMobileSheet<void>(
  context: context,
  builder: (sheet) => MobileModalScaffold(
    title: 'How it\'s enforced',
    titleMaxLines: 2,
    onClose: () => Navigator.of(sheet).pop(),
    child: Column(
      children: [
        const PointRow(
          icon: AppIcons.globe,
          title: 'The network holds the wait',
          body:
              'A payment that waits can\'t be confirmed before its date, whatever app anyone uses.',
        ),
        PointRow(
          icon: AppIcons.users,
          title: 'Signers\' apps count the limit',
          body:
              'Each Zafe adds up what left and won\'t approve past the limit without the wait. $threshold signers on other software can skip it.',
        ),
        const PointRow(
          icon: AppIcons.warningCircle,
          title: 'A cancel can fail',
          body:
              'It needs the approvers\' apps to help. Zafe always does. Other software may not, and then the payment goes out.',
        ),
        PointRow(
          icon: AppIcons.user,
          title: 'A signer who cancels everything',
          body:
              'The others can remove them in Signers. That takes $threshold of $members.',
          last: true,
        ),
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
    final colors = context.colors;
    final loading = ref.watch(policyProvider);
    final policy = loading.value;
    final vault = ref.watch(vaultProvider);
    final summary = vault.summary;
    if (policy == null || summary == null) {
      return ZafeScreen(
        title: 'Spending limit',
        children: [
          const SizedBox(height: 120),
          Center(
            child: loading.hasError
                ? Text(
                    'Couldn\'t load the limit.',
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
    Widget? top;
    if (nextHeight != null) {
      final by = _scheduled(policy);
      final who = by == null
          ? ''
          : ' Approved by ${joinAnd([for (final a in by.approvals)
              if (a.author != me) memberLabel(a.author, me: me, names: names), if (by.approvals.any((a) => a.author == me)) 'you'])}.';
      top = InfoStrip(
        clock == null ? 'Changes soon' : 'Changes ${clock.day(nextHeight)}',
        body: '${changeSummary(now, policy.next)}.$who',
        ring: 0,
      );
    } else if (open != null) {
      final missing = k - open.approvals.length;
      final by = open.approveByHeight;
      final starts = open.startsAtHeight;
      final need = 'Needs $missing more approval${missing == 1 ? '' : 's'}';
      top = AppTappable(
        onTap: () => context.push('/spending-policy/change/${open.id}'),
        child: InfoStrip(
          by == null || clock == null ? need : '$need by ${clock.day(by)}',
          body: [
            '${changeSummary(now, open.policy)}.',
            if (starts != null && clock != null)
              'Starts ${clock.day(starts)}, if approved in time.'
            else
              'Starts when approved.',
          ].join(' '),
          ring: 0,
        ),
      );
    }
    final undo = nextHeight != null && open != null && open.policy == now
        ? open
        : null;
    if (undo != null && top != null) {
      final missing = k - undo.approvals.length;
      top = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          top,
          const SizedBox(height: AppSpacing.s),
          AppTappable(
            onTap: () => context.push('/spending-policy/change/${undo.id}'),
            child: InfoStrip(
              'Cancelling it needs $missing more approval${missing == 1 ? '' : 's'}',
              body: 'Until then the change stays set.',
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
        title: 'Spending limit',
        bottom: busy || !vault.canSign
            ? null
            : AppButton(
                expand: true,
                onPressed: () => context.push('/spending-policy/edit'),
                child: const Text('Set a limit'),
              ),
        children: [
          if (top != null) ...[top, const SizedBox(height: AppSpacing.md)],
          Text(
            'Every payment goes out when $k of $n approve.',
            style: AppTypography.headlineSmall.copyWith(
              color: colors.text.accent,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          const PointRow(
            icon: AppIcons.time,
            title: 'Payments past a limit wait',
            body: 'You set the limit and how long: 2, 4 or 8 days.',
          ),
          const PointRow(
            icon: AppIcons.cross,
            title: 'Any signer can cancel one that waits',
            body: 'Time to notice a payment nobody expected.',
          ),
          PointRow(
            icon: AppIcons.users,
            title: 'Setting or changing it takes $k of $n',
            body: 'Raising it or turning it off waits too.',
            last: true,
          ),
        ],
      );
    }
    return ZafeScreen(
      title: 'Spending limit',
      bottom: undo != null || !vault.canSign
          ? null
          : nextHeight != null
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ActionButton(
                  label: 'Ask to cancel the change',
                  variant: AppButtonVariant.secondary,
                  doneLabel: 'Proposed',
                  resetAfterDone: true,
                  onPressed: () async {
                    if (!await confirmUnlock(
                      context,
                      ref,
                      reason: 'Propose keeping the current limit',
                      action: 'Propose',
                    )) {
                      throw const ActionCancelled();
                    }
                    await ref.read(policyActionsProvider).propose(now);
                  },
                ),
                const SizedBox(height: AppSpacing.xs),
                PageNote(
                  clock == null
                      ? 'Stops when $k of $n agree.'
                      : 'Stops when $k of $n agree, before ${clock.day(nextHeight)}.',
                ),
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
            label: 'Counted in the last ${daysText(now.periodDays)}',
            value:
                '${ZecAmount.fromZatoshi(policy.countedZat).activity.amountText} of ${limitText(now)}',
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        const PageNote(
          'What left, and payments still open. Payments that waited don\'t count.',
        ),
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
                      'How it\'s enforced',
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

  Future<void> _propose() async {
    final typed = _typed;
    if (!await confirmUnlock(
      context,
      ref,
      reason: 'Propose and approve this limit',
      action: 'Propose',
    )) {
      throw const ActionCancelled();
    }
    await ref.read(policyActionsProvider).propose(typed);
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
      return const ZafeScreen(title: 'Spending limit', children: []);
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
    Widget? strip;
    if (quote != null && !same) {
      if (widget.turnOff) {
        strip = InfoStrip(
          starts == null || clock == null
              ? 'Turns off when $k of $n approve'
              : 'Turns off ${clock.day(starts)}',
          body: '${_until(by, clock, k, n)}$_afterOff',
        );
      } else if (starts == null) {
        strip = InfoStrip(
          'Starts when $k of $n approve',
          body: now == null
              ? null
              : 'This ${changeVerb(now, typed, PolicyChangeKind.stricter)}, so it doesn\'t wait.',
          icon: AppIcons.checkCircle,
        );
      } else {
        strip = InfoStrip(
          clock == null ? 'Starts later' : 'Starts ${clock.day(starts)}',
          body:
              '${_until(by, clock, k, n)}This ${changeVerb(now, typed, PolicyChangeKind.looser)}, so it waits.',
        );
      }
    }
    final ready = quote != null && !same && (widget.turnOff || typed != null);
    return ZafeScreen(
      title: 'Spending limit',
      commits: true,
      bottom: ActionButton(
        label: widget.turnOff ? 'Ask to turn it off' : 'Propose and approve',
        doneLabel: 'Proposed',
        enabled: ready,
        afterSeen: true,
        onPressed: _propose,
        onDone: () {
          if (mounted) _leave(context);
        },
      ),
      children: [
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
            onChanged: (_) {
              setState(() {});
              _quoteSoon();
            },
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
              'Now ${limitText(now)}',
              style: AppTypography.bodySmall.copyWith(
                color: colors.text.secondary,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          _choices(
            'Every',
            kPolicyPeriods,
            _period,
            (d) => d,
            (d) => setState(() => _period = d),
          ),
          const SizedBox(height: AppSpacing.md),
          _choices(
            'Over the limit, goes out after',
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
    final colors = context.colors;
    final policy = ref.watch(policyProvider).value;
    final vault = ref.watch(vaultProvider);
    final summary = vault.summary;
    final clock = ref.watch(chainClockProvider);
    final names = ref.watch(signerNamesProvider);
    final me = vault.myKeyHex;
    rust.PolicyChangeInfo? change;
    for (final c in policy?.changes ?? const <rust.PolicyChangeInfo>[]) {
      if (c.id == id) change = c;
    }
    if (policy == null || summary == null) {
      return ZafeScreen(
        title: 'Limit change',
        children: [
          const SizedBox(height: 120),
          Center(child: AppLoadingIcon(size: 24, color: colors.icon.muted)),
        ],
      );
    }
    if (change == null) {
      return ZafeScreen(
        title: 'Limit change',
        children: [
          const SizedBox(height: AppSpacing.md),
          const InfoStrip('This change is over', icon: AppIcons.cross),
        ],
      );
    }
    final c = change;
    final k = summary.threshold;
    final n = summary.members.length;
    final now = policy.now;
    final kind = changeKind(c.policy, waits: c.startsAtHeight != null);
    final warn = kind != PolicyChangeKind.stricter;
    final starts = c.startsAtHeight;
    final by = c.approveByHeight;
    final who = memberLabel(c.author, me: me, names: names);
    final Widget strip;
    if (c.lapsed) {
      strip = const InfoStrip(
        'Not approved in time',
        body: 'Nothing changed.',
        icon: AppIcons.cross,
      );
    } else if (c.accepted) {
      strip = InfoStrip(
        starts == null || clock == null
            ? 'Approved'
            : clock.reached(starts)
            ? 'Started ${dayOf(clock.at(starts))}'
            : 'Starts ${clock.day(starts)}',
        icon: AppIcons.checkCircle,
      );
    } else if (starts == null) {
      strip = InfoStrip(
        'Starts when $k of $n approve',
        icon: AppIcons.checkCircle,
      );
    } else {
      strip = InfoStrip(
        kind == PolicyChangeKind.off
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
      );
    }
    final keeps = policy.nextHeight != null && now != null && c.policy == now;
    final canApprove = vault.canSign && changeOpen(c) && !c.approvedByMe;
    return ZafeScreen(
      title: 'Limit change',
      commits: true,
      bottom: !canApprove
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ActionButton(
                  label: switch (kind) {
                    PolicyChangeKind.looser =>
                      changeVerb(now, c.policy, kind) == 'raises the limit'
                          ? 'Approve raising the limit'
                          : 'Approve the looser limit',
                    PolicyChangeKind.stricter => 'Approve',
                    PolicyChangeKind.off => 'Approve turning it off',
                  },
                  icon: AppIcons.check,
                  doneLabel: 'Approved',
                  afterSeen: true,
                  onPressed: () async {
                    if (!await confirmUnlock(
                      context,
                      ref,
                      reason: 'Approve this limit change. It can\'t be undone.',
                      action: 'Approve',
                    )) {
                      throw const ActionCancelled();
                    }
                    await ref.read(policyActionsProvider).approve(c.id);
                  },
                  onDone: () {
                    if (context.mounted) _leave(context);
                  },
                ),
                const SizedBox(height: AppSpacing.xs),
                AppButton(
                  expand: true,
                  variant: AppButtonVariant.ghost,
                  onPressed: () => _leave(context),
                  child: const Text('Not now'),
                ),
                const SizedBox(height: AppSpacing.xs),
                PageNote(
                  keeps
                      ? 'To say no, don\'t approve. Without $k approvals the change goes ahead.'
                      : 'To say no, don\'t approve. Without $k approvals nothing changes.${c.author == me ? '' : ' Tell $who why.'}',
                ),
              ],
            ),
      children: [
        const SizedBox(height: AppSpacing.md),
        Center(child: SignerTile(keyHex: c.author, size: 56)),
        const SizedBox(height: AppSpacing.s),
        Text(
          '${c.author == me ? 'You asked' : '$who ${changeOpen(c) ? 'asks' : 'asked'}'} to ${c.policy == null ? 'turn off the limit' : 'change the spending limit'}',
          textAlign: TextAlign.center,
          style: AppTypography.bodyMedium.copyWith(
            color: colors.text.secondary,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        for (final part
            in keeps
                ? ['Keep ${policyShort(now)}']
                : c.policy == null && changeOpen(c)
                ? ['$kTurnOff?']
                : changedParts(now, c.policy))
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
        if (keeps) ...[
          const SizedBox(height: AppSpacing.xxs),
          Text(
            'Stops the change${clock == null ? '' : ' set for ${clock.day(policy.nextHeight!)}'}: ${changeSummary(now, policy.next)}',
            textAlign: TextAlign.center,
            style: AppTypography.bodyMedium.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ] else ...[
          if (unchangedParts(now, c.policy).isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xxs),
            Text(
              unchangedParts(now, c.policy),
              textAlign: TextAlign.center,
              style: AppTypography.bodyMedium.copyWith(
                color: colors.text.secondary,
              ),
            ),
          ],
          if (c.policy != null) const SizedBox(height: AppSpacing.xs),
          if (c.policy != null)
            Text(
              changeTag(now, c.policy, kind),
              textAlign: TextAlign.center,
              style: AppTypography.labelLarge.copyWith(
                color: warn ? colors.text.warning : colors.text.brand,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
        const SizedBox(height: AppSpacing.md),
        MustSee(what: (kind, starts), child: strip),
        const SizedBox(height: AppSpacing.md),
        ProposalTimeline(
          steps: [
            TimelineStep(
              StepState.done,
              change.author == me ? 'You proposed' : 'Proposed by $who',
              c.createdAt > BigInt.zero ? momentOfSeconds(c.createdAt) : null,
            ),
            for (final a in c.approvals)
              TimelineStep(
                StepState.done,
                a.author == me
                    ? 'You approved'
                    : 'Approved by ${memberLabel(a.author, me: me, names: names)}',
                a.at > BigInt.zero ? momentOfSeconds(a.at) : null,
              ),
          ],
        ),
      ],
    );
  }
}
