import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/security/desktop_secrets.dart'
    show isDesktopPlatform, thisDevice;
import '../../desktop/desk_home.dart';
import '../../core/config/network_config.dart';
import '../../core/feedback/app_haptics.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/layout/mobile/mobile_top_nav.dart';
import '../../core/layout/mobile/mobile_top_scroll_fade.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../../notifications/notification_primer.dart';
import '../../notifications/vault_watch.dart';
import '../../providers/app_notices_provider.dart';
import '../../services/live_vault_watch.dart';
import '../backup/backup_prompt_screen.dart' show backupStatusProvider;
import '../vaults/vault_emblem.dart';
import '../vaults/vault_switcher_sheet.dart';
import '../../providers/privacy_mode_provider.dart';
import '../../providers/vault_names_provider.dart';
import 'needs_you.dart';
import '../../notifications/vault_updates.dart' show kUnapprovedSpendText;
import '../relay_move/relay_move_screen.dart' show RelayMoveCard;
import 'sync_status_screen.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/received_provider.dart';
import '../../providers/tor_provider.dart';
import '../../providers/unapproved_spends_provider.dart';
import '../../core/errors/sync_failure.dart';
import '../../core/formatting/chain_day.dart';
import '../../core/layout/detail_pane.dart';
import '../../providers/chain_clock_provider.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/policy_provider.dart';
import '../../providers/seen_cancels_provider.dart';
import '../payments/payment_widgets.dart';
import '../../rust/api/vault_ops.dart' show PolicyInfo;
import 'home_model.dart';
import 'home_parts.dart';
import '../../core/privacy/privacy_mask.dart';
import '../proposals/activity_feed.dart';
import '../../providers/other_vaults_waiting_provider.dart';
import '../../providers/vault_provider.dart';
import '../../providers/linked_computers_provider.dart';
import '../link/link_records.dart' show clockTime, computerName, shortDay;
import '../../providers/vault_relay.dart';
import '../../providers/zec_price_provider.dart';
import '../../services/app_update.dart';
import '../../core/widgets/line_icon.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with WidgetsBindingObserver {
  Timer? _poll;

  late final LiveVaultWatch _live = LiveVaultWatch(
    onRefresh: () => ref.read(proposalsProvider.notifier).refreshSoon(),
    onPollIntervalChanged: (_) {
      if (_poll != null) _startPoll();
    },
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(_refresh);
    _startPoll();
    unawaited(_startWatch());
    Future.microtask(_startLive);
    ref.listenManual(
      vaultProvider.select((v) => v.activeId),
      (_, _) => _startLive(),
    );
    ref.listenManual(
      activeVaultRelayProvider.select((r) => (r?.url, r?.label)),
      (_, _) => _startLive(),
    );
  }

  void _startPoll() {
    _poll?.cancel();
    _poll = Timer.periodic(_live.pollInterval, (_) => _refresh());
  }

  void _startLive() {
    if (!mounted) return;
    final vault = ref.read(vaultProvider);
    final foreground =
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.hidden &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.detached;
    if (!foreground || !vault.canSign) {
      _live.stop();
      return;
    }
    _live.start(seeds: vault.identity!, material: vault.material!);
  }

  final _linkNoticesShown = <String>{};

  void _linkNotice(LinkedComputersState computers) {
    if (ref.watch(notificationsEnabledProvider).value != false) return;
    final now = DateTime.now();
    for (final r in computers.records) {
      final at = r.noticeAt;
      if (!r.linked || r.noticeShown || at == null || now.isBefore(at)) {
        continue;
      }
      if (!_linkNoticesShown.add(r.reader)) continue;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref
            .read(appNoticesProvider.notifier)
            .show(
              AppNotice(
                id: 'linked:${r.reader}',
                title: 'You linked a computer',
                body:
                    '${computerName(r.device)}, ${shortDay(r.at)} ${clockTime(r.at)}. Not you? Unlink it in Signers.',
              ),
            );
        unawaited(
          ref.read(linkedComputersProvider.notifier).markNoticeShown(r.reader),
        );
      });
    }
  }

  Future<void> _startWatch() async {
    await startWatchWithPrimer(context);
    if (mounted) ref.invalidate(notificationsEnabledProvider);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _live.stop();
      _poll?.cancel();
      _poll = null;
      unawaited(scheduleSoonCheck());
    }
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(notificationsEnabledProvider);
      if (_poll == null) _startPoll();
      if (!_live.running) _startLive();
      unawaited(_refresh(force: true));
    }
  }

  Future<void> _refresh({bool force = false}) async {
    final proposals = ref.read(proposalsProvider.notifier);
    final vault = ref.read(vaultProvider.notifier);
    await proposals.refresh();
    if (!mounted) return;
    await vault.sync(force: force);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _live.stop();
    _poll?.cancel();
    _poll = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (isDesktopPlatform) return const DeskHome();
    _linkNotice(ref.watch(linkedComputersProvider));
    return HomeView(onRefresh: () => _refresh(force: true));
  }
}

class HomeView extends ConsumerWidget {
  const HomeView({super.key, required this.onRefresh});
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final vault = ref.watch(vaultProvider);
    final summary = vault.summary;
    if (summary == null) return const SizedBox.shrink();
    final needsBackup = ref.watch(backupStatusProvider).value == false;
    final funded = (vault.balance?.totalZat ?? BigInt.zero) > BigInt.zero;
    final unapproved = ref.watch(unapprovedSpendsProvider);
    final computers = ref.watch(linkedComputersProvider);
    ref.watch(linkDraftsProvider);

    final failure = currentSyncFailure(ref);
    final clock = ref.watch(chainClockProvider);
    final proposals = ref.watch(proposalsProvider);
    final hide = ref.watch(privacyModeProvider);
    final names = ref.watch(signerNamesProvider);
    final policy = ref.watch(policyProvider).value;
    final offline = isOffline(failure);
    final syncedAt = vault.syncedAt[vault.activeId];
    final progress = inProgress(proposals.items, clock: clock, policy: policy);
    final notices = cancelNotices(
      proposals.items,
      me: vault.myKeyHex,
      names: names,
      seen: ref.watch(seenCancelsProvider),
    );
    final tor = ref.watch(torProvider);
    final torLabel = tor.homeLabel;
    final failing =
        tor.failed ||
        (torLabel == null && failure != null && !failure.isTransient);
    final String syncLabel;
    if (torLabel != null) {
      syncLabel = torLabel;
    } else if (failure != null) {
      syncLabel = failure.statusLabel;
    } else if (vault.syncing) {
      syncLabel = vault.firstSync ? 'First sync...' : 'Syncing...';
    } else if (clock != null && clock.behind) {
      syncLabel = 'Server behind';
    } else if (vault.balance != null) {
      syncLabel = 'Synced';
    } else {
      syncLabel = 'Connecting...';
    }

    return Scaffold(
      backgroundColor: colors.background.window,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            MobileTopNav.account(
              accountName: ref.watch(activeVaultNameProvider) ?? summary.name,
              syncLabel: syncLabel,
              syncLabelColor: failing || syncLabel == 'Server behind'
                  ? colors.sync.textError
                  : tor.enabled
                  ? colors.sync.torText
                  : colors.sync.text,
              syncIndicatorColor: failing
                  ? colors.sync.glowError
                  : tor.enabled
                  ? colors.sync.torGlow
                  : null,
              syncAnimated:
                  tor.connecting ||
                  (vault.syncing && (failure?.isTransient ?? true)),
              onSyncTap: () => context.push('/status'),
              onAccountTap: () => showVaultSwitcher(context),
              avatar: Stack(
                clipBehavior: Clip.none,
                children: [
                  VaultEmblem(vaultId: vault.activeId!),
                  if (ref.watch(otherVaultsWaitingProvider).value ?? false)
                    Positioned(
                      right: -2,
                      top: -2,
                      child: Semantics(
                        label: 'Another vault needs you',
                        child: Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: colors.background.brandStrong,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: colors.background.window,
                              width: 2,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: MobileTopScrollFade(
                child: RefreshIndicator(
                  color: colors.text.brand,
                  backgroundColor: colors.background.base,
                  onRefresh: onRefresh,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 64 + 48),
                    children: [
                      CountUp(
                        value: vault.balance?.totalZat,
                        builder: (shown) => HomeBalanceCard(
                          totalZat: shown,
                          fiatText: vault.balance == null
                              ? null
                              : fiatText(
                                  vault.balance!.totalZat,
                                  ref.watch(zecPriceProvider),
                                ),
                          heldText: heldLine(
                            vault.balance,
                            proposals.items,
                            clock: clock,
                            me: vault.myKeyHex,
                          ),
                          hidden: ref.watch(privacyModeProvider),
                          threshold: summary.threshold,
                          members: summary.members.length,
                          onToggle: () {
                            AppHaptics.privacyToggle();
                            ref.read(privacyModeProvider.notifier).toggle();
                          },
                        ),
                      ),
                      const SizedBox(height: AppSpacing.s),
                      if (vault.balance?.totalZat == BigInt.zero)
                        AppButton(
                          expand: true,
                          onPressed: () => context.push('/receive'),
                          leading: const AppIcon(AppIcons.addNew, size: 20),
                          child: const Text(
                            'Receive your first $kZcashDefaultCurrencyTicker',
                          ),
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: AppButton(
                                expand: true,
                                onPressed: offline
                                    ? null
                                    : () => context.push('/send'),
                                leading: const AppIcon(
                                  AppIcons.plane,
                                  size: 20,
                                ),
                                child: const Text('New payment'),
                              ),
                            ),
                            const SizedBox(width: AppSpacing.xs),
                            Expanded(
                              child: AppButton(
                                expand: true,
                                variant: AppButtonVariant.secondary,
                                onPressed: () => context.push('/receive'),
                                leading: const AppIcon(
                                  AppIcons.arrowDownCircle,
                                  size: 20,
                                ),
                                child: const Text('Receive'),
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(height: AppSpacing.md),
                      if (offline) ...[
                        AlertCard(
                          'No connection',
                          body: [
                            if (syncedAt != null)
                              'Shown as of ${momentOf(syncedAt)}.',
                            'Nothing can be approved or cancelled.',
                          ].join(' '),
                        ),
                        const SizedBox(height: AppSpacing.md),
                      ],
                      for (final notice in notices) ...[
                        AlertCard(
                          notice.title,
                          body: hide ? null : notice.body,
                          onTap: () {
                            unawaited(
                              ref
                                  .read(seenCancelsProvider.notifier)
                                  .markSeen(notice.proposalId),
                            );
                            openProposal(context, notice.proposalId);
                          },
                        ),
                        const SizedBox(height: AppSpacing.md),
                      ],
                      if (unapproved.isNotEmpty) ...[
                        NoticeCard(
                          title: 'Money left without approval',
                          body: kUnapprovedSpendText,
                          onTap: () => context.go('/activity'),
                        ),
                        const SizedBox(height: AppSpacing.md),
                      ],
                      if (computers.hasUnknown) ...[
                        NoticeCard(
                          title: 'A computer you didn’t link',
                          body:
                              'It can see ${ref.watch(activeVaultNameProvider) ?? summary.name}’s balance and payments. If you restored this phone, it may be your own computer.',
                          onTap: () => context.push('/linked-computers'),
                        ),
                        const SizedBox(height: AppSpacing.md),
                      ],
                      NeedsYou(height: vault.balance?.height),
                      AnimatedSize(
                        duration: const Duration(milliseconds: 250),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.topCenter,
                        child: progress.isEmpty
                            ? const SizedBox(width: double.infinity)
                            : Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  AppSpacing.xs,
                                  0,
                                  AppSpacing.xs,
                                  AppSpacing.md,
                                ),
                                child: InProgressCard(
                                  items: progress,
                                  hide: hide,
                                ),
                              ),
                      ),
                      const RelayMoveCard(),
                      const AppNoticeCards(gap: AppSpacing.md),
                      if (needsBackup && funded) ...[
                        NoticeCard(
                          title: 'Back up this vault',
                          body:
                              'It holds money, and your key lives only on '
                              '$thisDevice',
                          onTap: () => context.push('/export'),
                        ),
                        const SizedBox(height: AppSpacing.md),
                      ],
                      if (ref.watch(
                            proposalsProvider.select(
                              (p) => p.newerVersionEntries,
                            ),
                          ) >
                          0) ...[
                        const NoticeCard(
                          title: 'Update Zafe',
                          body:
                              'Other signers use a newer version. Some vault activity '
                              'only shows after you update.',
                        ),
                        const SizedBox(height: AppSpacing.md),
                      ],
                      if (ref.watch(appUpdateProvider) ==
                          AppUpdateState.ready) ...[
                        if (ref
                            .watch(proposalsProvider)
                            .sends
                            .values
                            .any((s) => s.running))
                          const NoticeCard(
                            title: 'Update ready',
                            body: 'Restarts after the payment is sent',
                            warning: false,
                          )
                        else
                          NoticeCard(
                            title: 'Update ready',
                            body: 'Restart Zafe to finish updating',
                            warning: false,
                            onTap: () => unawaited(
                              ref.read(appUpdateProvider.notifier).restart(),
                            ),
                          ),
                        const SizedBox(height: AppSpacing.md),
                      ],
                      if (ref.watch(notificationsEnabledProvider).value ==
                          false) ...[
                        NoticeCard(
                          title: 'Notifications are off',
                          body:
                              'You won\'t hear when a payment needs your approval',
                          onTap: () => enableNotifications(ref),
                        ),
                        const SizedBox(height: AppSpacing.md),
                      ],
                      _Payments(
                        proposals: proposals,
                        received: ref.watch(receivedProvider),
                        hideAmounts: hide,
                        clock: clock,
                        policy: policy,
                        funded: funded,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class CountUp extends StatefulWidget {
  const CountUp({super.key, required this.value, required this.builder});
  final BigInt? value;
  final Widget Function(BigInt? shown) builder;

  @override
  State<CountUp> createState() => _CountUpState();
}

class _CountUpState extends State<CountUp> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  BigInt? _from;

  @override
  void didUpdateWidget(CountUp old) {
    super.didUpdateWidget(old);
    final before = old.value, now = widget.value;
    if (before != null &&
        now != null &&
        now > before &&
        !MediaQuery.disableAnimationsOf(context)) {
      _from = _shown(old.value);
      _c.forward(from: 0);
    }
  }

  BigInt? _shown(BigInt? target) {
    final from = _from;
    if (target == null || from == null || !_c.isAnimating) return target;
    final t = Curves.easeOutCubic.transform(_c.value);
    final delta = (target - from).toDouble() * t;
    return from + BigInt.from(delta.round());
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, _) => widget.builder(_shown(widget.value)),
  );
}

class BalanceCard extends StatelessWidget {
  const BalanceCard({
    super.key,
    required this.totalZat,
    required this.fiatText,
    this.heldText,
    required this.hidden,
    required this.onToggle,
    required this.threshold,
    required this.members,
  });

  final String? fiatText;

  final String? heldText;
  final BigInt? totalZat;
  final bool hidden;
  final VoidCallback onToggle;
  final int threshold;
  final int members;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final total = totalZat;
    final amount = total == null
        ? '—'
        : ZecAmount.fromZatoshi(total).compactBalance.amountText;
    final card = colors.vaultCard;

    final grow = (MediaQuery.textScalerOf(context).scale(16) - 16).clamp(0, 40);
    return Container(
      height: 216 + grow * 4,
      decoration: BoxDecoration(
        color: card.background,
        borderRadius: BorderRadius.circular(AppRadii.large),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 16, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    AppIcon(
                      AppIcons.zcashCurrency,
                      size: 18,
                      color: card.textSecondary,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: Text(
                        'Vault balance',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.labelMedium.copyWith(
                          color: card.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    AppTappable(
                      onTap: onToggle,
                      semanticsLabel: hidden ? 'Show balance' : 'Hide balance',
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: card.chip,
                          borderRadius: BorderRadius.circular(AppRadii.xSmall),
                        ),
                        alignment: Alignment.center,
                        child: AppIcon(
                          hidden ? AppIcons.eyeClosed : AppIcons.eye,
                          size: 16,
                          color: card.text,
                        ),
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: hidden ? fixedPrivacyMask() : amount,
                          style: AppTypography.hero.copyWith(color: card.text),
                        ),
                        TextSpan(
                          text: ' $kZcashDefaultCurrencyTicker',
                          style: AppTypography.heroTicker.copyWith(
                            color: card.ticker,
                          ),
                        ),
                      ],
                    ),
                    maxLines: 1,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                if (fiatText case final fiat?)
                  Text(
                    hidden ? '\$${fixedPrivacyMask()}' : fiat,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.bodyMedium.copyWith(
                      color: card.textSecondary,
                    ),
                  ),
                if (heldText case final confirming?)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      confirming,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.bodySmall.copyWith(
                        color: card.textSecondary,
                      ),
                    ),
                  ),
                const SizedBox(height: AppSpacing.sm),
                _ThresholdStrip(threshold: threshold, members: members),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ThresholdStrip extends StatelessWidget {
  const _ThresholdStrip({required this.threshold, required this.members});
  final int threshold;
  final int members;

  @override
  Widget build(BuildContext context) {
    final card = context.colors.vaultCard;
    return Row(
      children: [
        for (var i = 0; i < members; i++)
          Container(
            width: 10,
            height: 10,
            margin: const EdgeInsets.only(right: 6),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: i < threshold ? card.accent : null,
              border: Border.all(
                color: i < threshold ? card.accent : card.emptyDot,
                width: 1.5,
              ),
            ),
          ),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            '$threshold of $members signers to send',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.labelSmall.copyWith(color: card.textSecondary),
          ),
        ),
      ],
    );
  }
}

const kRecentActivityLimit = 4;

class _Payments extends StatelessWidget {
  const _Payments({
    required this.proposals,
    required this.received,
    required this.hideAmounts,
    this.clock,
    this.policy,
    this.funded = false,
  });
  final PolicyInfo? policy;
  final ProposalsState proposals;
  final ReceivedState received;
  final bool hideAmounts;
  final ChainClock? clock;

  final bool funded;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final items = withLapsed(
      mergeActivity([
        for (final p in proposals.items)
          if (inRecent(p, clock)) p,
      ], received.items),
      policy,
    ).take(kRecentActivityLimit).toList();
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.s,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 24),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Recent activity',
                    style: AppTypography.labelLarge.copyWith(
                      color: colors.text.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (items.isNotEmpty)
                  AppTappable(
                    onTap: () => context.go('/activity'),
                    semanticsLabel: 'See all activity',
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'See all',
                          style: AppTypography.labelLarge.copyWith(
                            color: colors.button.ghost.label,
                          ),
                        ),
                        AppIcon(
                          AppIcons.chevronForward,
                          size: 16,
                          color: colors.button.ghost.label,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
              child: Center(
                child: Column(
                  children: [
                    Text(
                      proposals.loaded
                          ? 'No activity yet'
                          : 'Loading activity...',
                      style: AppTypography.headlineSmall.copyWith(
                        color: colors.text.accent,
                      ),
                    ),
                    if (proposals.loaded) ...[
                      const SizedBox(height: AppSpacing.xxs),
                      Text(
                        funded
                            ? 'How about proposing\nyour first payment?'
                            : 'Receive funds first: share the\nvault address with the payer.',
                        textAlign: TextAlign.center,
                        style: AppTypography.bodyMedium.copyWith(
                          color: colors.text.secondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpacing.s),
            ActivityRow(item: items[i], hideAmount: hideAmounts),
          ],
        ],
      ),
    );
  }
}

class AppNoticeCards extends ConsumerWidget {
  const AppNoticeCards({super.key, this.gap = AppSpacing.s});
  final double gap;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final n in ref.watch(appNoticesProvider)) ...[
        NoticeCard(
          title: n.title,
          body: n.body,
          warning: false,
          onTap: () => ref.read(appNoticesProvider.notifier).dismiss(n.id),
        ),
        SizedBox(height: gap),
      ],
    ],
  );
}

class NoticeCard extends StatelessWidget {
  const NoticeCard({
    super.key,
    required this.title,
    required this.body,
    this.onTap,
    this.warning = true,
  });
  final String title;
  final String body;
  final VoidCallback? onTap;

  final bool warning;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AppTappable(
      onTap: onTap,
      semanticsLabel: title,
      child: Container(
        constraints: const BoxConstraints(minHeight: 77),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.s,
        ),
        decoration: BoxDecoration(
          color: colors.background.ground,
          borderRadius: BorderRadius.circular(AppRadii.large),
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadii.large),
          border: Border.all(color: colors.border.subtleOpacity, width: 1.5),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xxs),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LineIcon(
                size: 20,
                line: AppTypography.labelLarge,
                icon: warning
                    ? AppIcon(
                        AppIcons.warning,
                        size: 20,
                        color: colors.icon.warning,
                        patina: colors.icon.warning,
                      )
                    : AppIcon(
                        AppIcons.renew,
                        size: 20,
                        color: colors.icon.accent,
                      ),
              ),
              const SizedBox(width: AppSpacing.s),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.labelLarge.copyWith(
                              color: colors.text.accent,
                            ),
                          ),
                        ),
                        if (onTap != null)
                          AppIcon(
                            AppIcons.chevronForward,
                            size: 20,
                            color: colors.icon.accent,
                          ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      body,
                      maxLines: 3,
                      style: AppTypography.bodyMedium.copyWith(
                        color: colors.text.secondary,
                        height: 17 / 16,
                        letterSpacing: -0.04,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

bool isOffline(SyncFailure? failure) => switch (failure?.kind) {
  SyncFailureKind.offline ||
  SyncFailureKind.lightwalletdUnreachable ||
  SyncFailureKind.relayUnreachable ||
  SyncFailureKind.timeout => true,
  _ => false,
};
