import 'reading_line.dart';
import '../../rust/api/members.dart' as rust_members;
import '../../providers/member_changes_provider.dart';
import '../signers/change_model.dart';
import '../signers/change_screens.dart'
    show ChangeWatch, LeftCard, MovedCard, SwitchedCard, changeInputOf;
import '../signers/join_change_screen.dart'
    show JoinBackupCard, JoinWaitingCard, notASignerYet;
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/formatting/member_label.dart';
import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../desktop/desk_home.dart';
import '../../core/feedback/app_haptics.dart';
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
import 'server_trust.dart';
import '../vaults/waiting_vaults.dart';
import 'needs_you.dart';
import '../relay_move/relay_move_screen.dart' show RelayMoveCard;
import 'sync_status_screen.dart';
import 'unapproved_spend.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/received_provider.dart';
import '../../providers/sent_before_provider.dart';
import '../../providers/tor_provider.dart';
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
      vaultProvider.select((v) => v.vaultKey),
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
    final computers = ref.watch(linkedComputersProvider);
    ref.watch(linkDraftsProvider);

    final failure = currentSyncFailure(ref);
    final historyError = ref.watch(proposalsProvider.select((p) => p.error));
    final clock = ref.watch(chainClockProvider);
    final proposals = ref.watch(proposalsProvider);
    final hide = ref.watch(privacyModeProvider);
    final names = ref.watch(signerNamesProvider);
    final policy = ref.watch(policyProvider).value;
    final offline = isOffline(failure);
    final syncedAt = vault.syncedAt[vault.activeId];
    final changes = ref.watch(memberChangesProvider);
    final moving = changes.changes.any(changeHoldsPayments);
    rust_members.MemberChangeInfo? held;
    for (final c in changes.changes) {
      if (changeHoldsPayments(c) &&
          (held == null || c.stage == rust_members.MemberChangeStage.done)) {
        held = c;
      }
    }
    final over = held?.stage == rust_members.MemberChangeStage.done;
    final left = held != null && hasLeft(held, vault.myKeyHex) ? held : null;
    final moved = over && left == null ? held : null;
    final money = left == null ? movedMoney(held, vault.balance) : null;
    final progress = [
      ...inProgress(
        proposals.items,
        clock: clock,
        policy: policy,
        me: vault.myKeyHex,
        isMoving: moving,
      ),
      for (final c in changes.changes)
        if (changeCard(changeInputOf(ref, c)) case final card?
            when !asksNow(card) &&
                c.stage != rust_members.MemberChangeStage.done)
          ProgressItem(
            key: 'change:${card.id}',
            title: card.title,
            detail: [card.detail, ?card.fewer].join('\n'),
            icon: AppIcons.users,
            route: '/signers/change/${card.id}',
          ),
    ];
    final notices = cancelNotices(
      proposals.items,
      me: vault.myKeyHex,
      names: names,
      seen: ref.watch(seenCancelsProvider),
    );
    final trouble = ref.watch(clockTroubleProvider);
    final hidden = ref.watch(hiddenActivityProvider);
    final unproven = serverMayBeWrong(ref);
    final notYet = notASignerYet(ref);
    final large = MediaQuery.textScalerOf(context).scale(10) > 13;
    final tor = ref.watch(torProvider);
    final torLabel = tor.homeLabel;
    final failing =
        tor.failed ||
        (torLabel == null && failure != null && !failure.isTransient) ||
        (torLabel == null &&
            failure == null &&
            (trouble != null || hidden != null || unproven));
    final String syncLabel;
    if (torLabel != null) {
      syncLabel = torLabel;
    } else if (failure != null) {
      syncLabel = failure.statusLabel;
    } else if (trouble != null) {
      syncLabel = trouble.label;
    } else if (hidden != null) {
      syncLabel = kDontApproveYet;
    } else if (unproven) {
      syncLabel = kCheckServer;
    } else if (vault.syncing) {
      syncLabel = vault.firstSync ? 'First sync...' : 'Syncing...';
    } else if (clock != null && clock.behind) {
      syncLabel = kBehind;
    } else if (ref.watch(stillReadingProvider) != null) {
      syncLabel = kReadingHistory;
    } else if (vault.balance != null) {
      syncLabel = notYet ? 'Connected' : 'Synced';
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
              syncLabelColor: failing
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
                      const UnapprovedAlert(),
                      if (!offline && hidden != null) const ServerTrustCards(),
                      if (ref.watch(vaultProvider).waitingElsewhere.isNotEmpty)
                        const WaitingVaults(),
                      if (large)
                        NeedsYou(
                          height: vault.balance?.height,
                          isQuiet: offline,
                        ),
                      if (left case final change?)
                        LeftCard(change: change)
                      else if (notYet)
                        const JoinWaitingCard()
                      else ...[
                        if (moved case final change?) ...[
                          MovedCard(change: change),
                          const SizedBox(height: AppSpacing.md),
                        ],
                        CountUp(
                          value: money?.zat ?? vault.balance?.totalZat,
                          builder: (shown) => HomeBalanceCard(
                            totalZat: shown,
                            label: money?.label ?? kVaultBalance,
                            fiatText: vault.balance == null
                                ? null
                                : fiatText(
                                    money?.zat ?? vault.balance!.totalZat,
                                    ref.watch(zecPriceProvider),
                                  ),
                            heldText: heldLine(
                              vault.balance,
                              proposals.items,
                              isMoving: moving,
                            ),
                            hidden: ref.watch(privacyModeProvider),
                            threshold: money?.threshold ?? summary.threshold,
                            members: money?.members ?? summary.members.length,
                            onToggle: () {
                              AppHaptics.privacyToggle();
                              ref.read(privacyModeProvider.notifier).toggle();
                            },
                          ),
                        ),
                        const SizedBox(height: AppSpacing.s),
                        if (vault.balance?.totalZat == BigInt.zero &&
                            held == null)
                          AppButton(
                            expand: true,
                            onPressed: () => context.push('/receive'),
                            leading: const AppIcon(AppIcons.addNew, size: 20),
                            child: Text(receiveLabel(ref)),
                          )
                        else
                          Builder(
                            builder: (context) {
                              final pay = AppButton(
                                expand: true,
                                variant: hidden == null
                                    ? AppButtonVariant.primary
                                    : AppButtonVariant.secondary,
                                onPressed: offline || moving || trouble != null
                                    ? null
                                    : () => context.push('/send'),
                                leading: const AppIcon(
                                  AppIcons.plane,
                                  size: 20,
                                ),
                                child: const Text('New payment'),
                              );
                              final receive = AppButton(
                                expand: true,
                                variant: AppButtonVariant.secondary,
                                onPressed: () => context.push('/receive'),
                                leading: const AppIcon(
                                  AppIcons.arrowDownCircle,
                                  size: 20,
                                ),
                                child: const Text('Receive'),
                              );
                              if (large) {
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    pay,
                                    const SizedBox(height: AppSpacing.xs),
                                    receive,
                                  ],
                                );
                              }
                              return Row(
                                children: [
                                  Expanded(child: pay),
                                  const SizedBox(width: AppSpacing.xs),
                                  Expanded(child: receive),
                                ],
                              );
                            },
                          ),
                      ],
                      const SizedBox(height: AppSpacing.md),
                      if (failure != null &&
                          (offline || failure.needsAnotherZcashServer)) ...[
                        AlertCard(
                          failure.isNamed ? failure.title : kNoConnection,
                          body: offline
                              ? offlineWords(ref, failure, syncedAt)
                              : failure.explanation,
                          below: failure.needsAnotherZcashServer
                              ? const PickZcashServer()
                              : null,
                          onTap: failure.isVaultServerAway
                              ? () => context.push('/status')
                              : null,
                        ),
                        const SizedBox(height: AppSpacing.md),
                        if (failure.isVaultServerAway) const RelayMoveCard(),
                      ],
                      if (!offline && hidden == null) const ServerTrustCards(),
                      if (!offline) const ReadingLine(),
                      const ChangeWatch(),
                      const SwitchedCard(),
                      const JoinBackupCard(),
                      if (held case final change? when !over) ...[
                        AppTappable(
                          onTap: () =>
                              context.push('/signers/change/${change.id}'),
                          child: const InfoStrip(
                            kNoNewPayments,
                            icon: AppIcons.users,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                      ],
                      for (final late in lateWithoutMove(
                        changes.lateHere,
                        proposals.items,
                      ))
                        if (late.isStuck) ...[
                          AlertCard(lateTitle(late), body: lateBody(late)),
                          const SizedBox(height: AppSpacing.md),
                        ] else if (!late.canSign &&
                            late.movePayment == null) ...[
                          InfoStrip(
                            lateTitle(late),
                            body: lateBody(late),
                            icon: AppIcons.time,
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
                      if (computers.hasUnknown) ...[
                        NoticeCard(
                          title: 'A computer you didn’t link',
                          body:
                              'It can see ${ref.watch(activeVaultNameProvider) ?? summary.name}’s balance and payments. If you restored this phone, it may be your own computer.',
                          onTap: () => context.push('/linked-computers'),
                        ),
                        const SizedBox(height: AppSpacing.md),
                      ],
                      if (!large)
                        NeedsYou(
                          height: vault.balance?.height,
                          isQuiet: offline,
                        ),
                      AnimatedSize(
                        duration: const Duration(milliseconds: 250),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.topCenter,
                        child: progress.isEmpty
                            ? const SizedBox(width: double.infinity)
                            : Padding(
                                padding: const EdgeInsets.only(
                                  bottom: AppSpacing.md,
                                ),
                                child: InProgressCard(
                                  items: progress,
                                  hide: hide,
                                ),
                              ),
                      ),
                      if (!offline) const QuietSignersStrip(),
                      if (!(failure?.isVaultServerAway ?? false))
                        const RelayMoveCard(),
                      const AppNoticeCards(gap: AppSpacing.md),
                      if (needsBackup && funded) ...[
                        NoticeCard(
                          title: kBackUpTitle,
                          body: backUpBody(historyError),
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
                          title: kUpdateZafe,
                          body: kUpdateZafeBody,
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
                      if (!notYet)
                        _Payments(
                          proposals: proposals,
                          received: ref.watch(receivedProvider),
                          before: ref.watch(sentBeforeProvider),
                          hideAmounts: hide,
                          clock: clock,
                          policy: policy,
                          funded: funded,
                          changes: changes.changes,
                          quiet: held != null,
                          past:
                              ref.watch(pastChangesProvider).value ?? const [],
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

const kRecentActivityLimit = 4;

class _Payments extends ConsumerWidget {
  const _Payments({
    required this.proposals,
    required this.received,
    required this.before,
    required this.hideAmounts,
    this.clock,
    this.policy,
    this.funded = false,
    this.changes = const [],
    this.quiet = false,
    this.past = const [],
  });
  final List<PastChange> past;
  final bool quiet;
  final List<rust_members.MemberChangeInfo> changes;
  final PolicyInfo? policy;
  final ProposalsState proposals;
  final ReceivedState received;
  final SentBeforeState before;
  final bool hideAmounts;
  final ChainClock? clock;

  final bool funded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final items = oneRowPerMove(
      withChanges(
        clock: clock,
        past: past,
        withLapsed(
          mergeActivity(
            [
              for (final p in proposals.items)
                if (inRecent(p, clock)) p,
            ],
            received.items,
            before: activityBefore(before, proposals.items, clock: clock),
          ),
          policy,
        ),
        changes,
      ),
    ).take(kRecentActivityLimit).toList();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.s),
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
                    if (noActivityLine(ref, funded: funded) case final line?
                        when proposals.loaded && !quiet) ...[
                      const SizedBox(height: AppSpacing.xxs),
                      Text(
                        line,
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
                            maxLines: 2,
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

String offlineWords(WidgetRef ref, SyncFailure? failure, DateTime? syncedAt) {
  final vault = ref.watch(vaultProvider);
  final me = vault.myKeyHex;
  final names = ref.watch(signerNamesProvider);
  return offlineBody(
    syncedAt,
    waitsForZcashServer: failure?.needsAnotherZcashServer ?? false,
    canCancel: vault.canSign && (failure?.isVaultServerAway ?? false),
    stillGoesOut: stillGoesOut(
      ref.watch(proposalsProvider).items,
      clock: ref.watch(chainClockProvider),
      others: [
        for (final m in vault.summary?.members ?? const <String>[])
          if (m != me) memberLabel(m, me: me, names: names),
      ],
      hide: ref.watch(privacyModeProvider),
    ),
  );
}

bool isOffline(SyncFailure? failure) => switch (failure?.kind) {
  SyncFailureKind.offline ||
  SyncFailureKind.lightwalletdUnreachable ||
  SyncFailureKind.relayUnreachable ||
  SyncFailureKind.timeout => true,
  _ => false,
};
