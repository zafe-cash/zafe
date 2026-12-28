import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/lightwalletd_presets.dart';
import '../../core/formatting/chain_day.dart';
import '../../providers/server_down_provider.dart';
import '../../providers/chain_clock_provider.dart';
import '../../core/diagnostics/crash_log.dart';
import '../../core/errors/sync_failure.dart';
import '../../core/network/tor_setting.dart' show TorConnection;
import '../../core/security/unlock_gate.dart';
import '../../core/config/relay_presets.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/storage/vault_summaries.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/action_button.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_confirm.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../providers/endpoints_provider.dart';
import '../../providers/member_changes_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../providers/tor_provider.dart';
import '../../providers/unproven_spends_provider.dart';
import '../../providers/relay_move_provider.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../../providers/vault_relay.dart';
import '../relay_move/relay_move_screen.dart' show kMayHaveStarted;
import '../settings/relay_picker.dart';
import '../../rust/api/error.dart' show ReadProgress;
import 'reading_line.dart';
import 'server_trust.dart';
import '../../core/security/desktop_secrets.dart';
import '../../desktop/desk_dial.dart' show DeskTone;
import '../../desktop/desk_document.dart' show DeskNext;
import '../../desktop/desktop_frame.dart'
    show DeskLocation, SyncTone, deskFailure;
import '../../desktop/desktop_kit.dart';
import '../../desktop/desk_document.dart' show DeskFact;
import '../../desktop/desk_payment.dart' show DeskTxId;
import '../../desktop/desktop_page.dart';
import '../../desktop/desktop_status.dart' show deskVaultRelayUrl;
import '../../desktop/desk_onboarding.dart' show DeskNote;

part '../../desktop/desk_status_page.dart';

SyncFailure? currentSyncFailure(WidgetRef ref) {
  final syncError = ref.watch(vaultProvider.select((v) => v.syncError));
  final relayError = ref.watch(proposalsProvider.select((p) => p.error));
  final failure = homeSyncFailure(syncError: syncError, relayError: relayError);
  final isBusy = ref.watch(memberChangesProvider.select((c) => c.isServerBusy));
  if (failure != null && failure.kind != SyncFailureKind.serverBusy) {
    return failure;
  }
  if (failure == null && !isBusy) return null;
  final hasWorseNews =
      ref.watch(clockTroubleProvider) != null ||
      ref.watch(hiddenActivityProvider) != null ||
      ref.watch(unprovenSpendsProvider).isNotEmpty;
  return hasWorseNews
      ? null
      : const SyncFailure(kind: SyncFailureKind.serverBusy);
}

const kLinkAgainAfterMove =
    'If the signers move the vault while this server is down, link this '
    'computer again.';

const kSuggestMoveAfter = Duration(hours: 6);

Future<String?> suggestedServer(
  String current, {
  List<RelayPreset>? presets,
  Future<RelayCheckResult> Function(String url) check = checkRelayAt,
}) async {
  for (final preset in presets ?? kRelayPresets) {
    if (sameRelayUrl(preset.url, current)) continue;
    if ((await check(preset.url)).usable) return preset.url;
  }
  return null;
}

const kNotFullyChecked = 'History not fully checked';

class StatusWords {
  const StatusWords({
    required this.title,
    required this.body,
    this.trouble,
    this.hidden,
    this.second,
    this.unproven,
    this.behind = false,
    this.offersServer = false,
  });

  final String title;
  final String body;
  final ClockTrouble? trouble;
  final String? hidden;
  final LightwalletdPreset? second;
  final String? unproven;
  final bool behind;
  final bool offersServer;
}

StatusWords statusWords(
  WidgetRef ref,
  SyncFailure? failure, {
  required bool syncing,
  required bool firstSync,
}) {
  if (failure != null) {
    final vault = ref.watch(vaultProvider);
    final isMoving = ref.watch(relayMoveProvider.select((m) => m.moving));
    return StatusWords(
      title: failure.title,
      body: failure.isVaultServerAway && isMoving
          ? SyncFailure.duringMove
          : isTheServerDown(ref, failure, vault.summary?.vaultId)
          ? failure.askAnotherSigner(canMove: vault.canSign)
          : failure.explanation,
    );
  }
  final trouble = ref.watch(clockTroubleProvider);
  if (trouble != null) {
    final second = trouble.canCheck
        ? ref.watch(serverToCheckWithProvider)
        : null;
    return StatusWords(
      title: trouble.title,
      body: trouble.bodyWith(second),
      trouble: trouble,
      second: second,
    );
  }
  final hidden = ref.watch(hiddenActivityProvider);
  if (hidden != null) {
    return StatusWords(title: kMayHide, body: hidden, hidden: hidden);
  }
  final differs = disagreementWords(
    ref.watch(proposalsProvider.select((p) => p.items)),
  );
  if (differs != null) {
    return StatusWords(
      title: differs.title,
      body: differs.body,
      offersServer: true,
    );
  }
  if (ref.watch(earlierUnreadProvider)) {
    return const StatusWords(title: kEarlierUnread, body: kEarlierUnreadWhy);
  }
  final unproven = unprovenWords(ref.watch(unprovenSpendsProvider));
  if (unproven != null) {
    return StatusWords(
      title: unproven.title,
      body: unproven.body,
      unproven: unproven.txId,
      offersServer: true,
    );
  }
  final clock = ref.watch(chainClockProvider);
  if (firstSync) {
    return const StatusWords(
      title: 'First sync',
      body:
          'The first sync of a new vault can take a few minutes. It keeps '
          'going if you leave this screen.',
    );
  }
  if (syncing) {
    return const StatusWords(
      title: 'Syncing',
      body: 'Checking for new activity...',
    );
  }
  if (clock != null && clock.behind) {
    return StatusWords(
      title: kBehind,
      body: behindBody(momentOf(clock.tip)),
      behind: true,
    );
  }
  final reading = ref.watch(stillReadingProvider);
  if (reading != null) {
    final words = SyncFailure(
      kind: SyncFailureKind.stillReading,
      reading: ReadProgress(
        readToHeight: reading.readTo,
        serverHeight: reading.height,
      ),
    );
    return StatusWords(
      title: words.title,
      body: words.explanation,
      offersServer: true,
    );
  }
  final checked = ref.watch(lastFullCheckProvider);
  if (checked != null) {
    return StatusWords(
      title: kNotFullyChecked,
      body:
          'The vault\'s history was last checked in full ${momentOf(checked)}. '
          'If this stays, pick another Zcash server.',
      offersServer: true,
    );
  }
  return const StatusWords(
    title: 'Vault in sync',
    body: 'Everything is up to date.',
  );
}

class SyncStatusScreen extends ConsumerStatefulWidget {
  const SyncStatusScreen({super.key, this.retry});

  final Future<void> Function()? retry;

  @override
  ConsumerState<SyncStatusScreen> createState() => _SyncStatusScreenState();
}

class _SyncStatusScreenState extends ConsumerState<SyncStatusScreen> {
  bool _retrying = false;

  DateTime? _savedSyncedAt;

  String? _suggested;
  bool _asked = false;
  bool _askedSecond = false;

  void _secondAsked() {
    if (mounted) setState(() => _askedSecond = true);
  }

  @override
  void initState() {
    super.initState();
    final id = ref.read(vaultProvider).activeId;
    if (id != null) {
      VaultSummaries.read(id).then((s) {
        if (mounted) setState(() => _savedSyncedAt = s.syncedAt);
      });
    }
  }

  String? _repaired;

  Future<void> _restore() async {
    if (!await confirmUnlock(
      context,
      ref,
      reason: 'Restore the vault on the server',
      action: 'Restore',
    )) {
      throw const ActionCancelled();
    }
    final entries = await ref.read(proposalsProvider.notifier).restoreRelay();
    if (!mounted) return;
    setState(
      () => _repaired = entries == 0
          ? 'The server already has everything $thisDevice has.'
          : 'Restored $entries entries on the server.',
    );
  }

  bool _otherHistory = false;

  Future<void> _reload() async {
    try {
      await ref.read(proposalsProvider.notifier).reloadHistory();
    } catch (e) {
      if (mounted) setState(() => _otherHistory = showsOtherHistory(e));
      rethrow;
    }
    if (!mounted) return;
    setState(() {
      _otherHistory = false;
      _repaired = reloadHistoryDone;
    });
  }

  bool _canFollow(SyncFailure? failure) =>
      failure != null &&
      (failure.canFollowRelay || (failure.canReloadHistory && _otherHistory));

  Future<void> _follow() async {
    if (!await showAppConfirm(
      context,
      title: followRelayTitle,
      body: followRelayWarning,
      confirmLabel: 'Follow the server',
    )) {
      throw const ActionCancelled();
    }
    if (!mounted) throw const ActionCancelled();
    if (!await confirmUnlock(
      context,
      ref,
      reason: 'Follow the server\'s history',
      action: 'Follow',
    )) {
      throw const ActionCancelled();
    }
    final dropped = await ref.read(proposalsProvider.notifier).followRelay();
    if (mounted) setState(() => _repaired = followRelayDone(dropped));
  }

  Future<void> _retry() async {
    setState(() => _retrying = true);
    try {
      final tor = ref.read(torProvider);
      if (tor.failed) await ref.read(torProvider.notifier).retry();
      final retry = widget.retry;
      if (retry != null) {
        await retry();
      } else {
        await ref.read(proposalsProvider.notifier).refreshFresh();
        await ref.read(vaultProvider.notifier).sync(force: true);
      }
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  Future<void> _moveTo(String url) async {
    final name =
        ref.read(activeVaultNameProvider) ??
        ref.read(vaultProvider).summary?.name ??
        'the vault';
    if (!await confirmUnlock(
      context,
      ref,
      reason: 'Move $name to ${relayHost(url)}',
      action: 'Move',
    )) {
      throw const ActionCancelled();
    }
    await ref.read(relayMoveProvider.notifier).start(url);
    if (mounted) unawaited(context.push('/vault-server'));
  }

  void _suggest(String current) {
    if (_asked) return;
    _asked = true;
    suggestedServer(current).then((url) {
      if (mounted) setState(() => _suggested = url);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (isDesktopPlatform) return _desk();
    final colors = context.colors;
    final failure = currentSyncFailure(ref);
    final vault = ref.watch(vaultProvider);
    final endpoints = ref.watch(endpointsProvider);
    final vaultRelay = ref.watch(activeVaultRelayProvider)?.url;
    final moving = ref.watch(relayMoveProvider.select((m) => m.moving));
    final name =
        ref.watch(activeVaultNameProvider) ?? vault.summary?.name ?? '';
    final refreshedAt =
        ref.watch(proposalsProvider.select((p) => p.refreshedAt)) ??
        relayLastReached(vault.summary?.vaultId);
    final syncedAt =
        (vault.activeId == null ? null : vault.syncedAt[vault.activeId]) ??
        _savedSyncedAt;

    final syncing = failure == null && (vault.syncing || _retrying);
    final firstSync = syncing && vault.firstSync;
    final downSince = (failure?.isVaultServerAway ?? false) && vault.hasVault
        ? relayUnreachableSince(vault.summary!.vaultId)
        : null;
    final isServerDown = isTheServerDown(ref, failure, vault.summary?.vaultId);
    final longOutage =
        isServerDown &&
        downSince != null &&
        DateTime.now().difference(downSince) >= kSuggestMoveAfter &&
        !moving;
    if (longOutage && vaultRelay != null) _suggest(vaultRelay);
    final suggested = longOutage ? _suggested : null;

    final said = statusWords(
      ref,
      failure,
      syncing: syncing,
      firstSync: firstSync,
    );
    final StatusWords(:trouble, :hidden, :second) = said;
    final body = <Widget>[];
    body.add(
      Text(
        said.title,
        style: AppTypography.headlineSmall.copyWith(color: colors.text.accent),
      ),
    );
    body.add(const SizedBox(height: AppSpacing.xs));
    body.add(
      Text(
        said.body,
        style: AppTypography.bodyMedium.copyWith(color: colors.text.secondary),
      ),
    );
    body.add(const SizedBox(height: AppSpacing.sm));
    final endpoint = failure?.endpoint;
    final details = <Widget>[
      if (trouble != null)
        DetailRow(
          label: 'Zcash server',
          value: _host(endpoints.lightwalletdUrl),
        ),
      if (trouble?.canCheck ?? false)
        if (ref.watch(proposalsProvider.select((p) => p.serverClock))
            case final heights?) ...[
          DetailRow(
            label: 'Its newest block',
            value: '${heights.serverHeight}',
          ),
          DetailRow(label: 'Expected', value: '${heights.height} at most'),
        ],
      if (hidden != null)
        DetailRow(
          label: 'Server',
          value: _host(vaultRelay ?? endpoints.relayUrl),
        ),
      if (said.unproven case final txid?) TxIdRow(txid: txid),
      if (endpoint != null)
        DetailRow(
          label: endpoint == SyncEndpoint.relay ? 'Server' : 'Zcash server',
          value: _host(
            endpoint == SyncEndpoint.relay
                ? vaultRelay ?? endpoints.relayUrl
                : endpoints.lightwalletdUrl,
          ),
        ),
      if (downSince != null)
        DetailRow(label: 'Down since', value: formatSince(downSince)),
      if (ref.watch(torProvider).enabled)
        DetailRow(label: 'Tor', value: ref.watch(torProvider).statusLabel),
      DetailRow(label: 'Last synced', value: formatLastSuccess(syncedAt)),
      if (vault.balance?.height case final height?)
        DetailRow(label: 'Block height', value: '$height'),
      if (endpoint == SyncEndpoint.relay ||
          failure?.kind == SyncFailureKind.offline)
        DetailRow(
          label: 'Server last reached',
          value: formatLastSuccess(refreshedAt),
        ),
    ];
    body.add(
      MobileSurfaceCard(
        cornerRadius: AppRadii.large,
        child: Column(children: details),
      ),
    );
    if (failure != null) _logDetail(failure);
    if (suggested != null) {
      body.addAll([
        const SizedBox(height: AppSpacing.md),
        MoveSuggestion(
          vaultName: name,
          host: relayHost(suggested),
          onMove: () => _moveTo(suggested),
          onPickAnother: () => context.push('/vault-server'),
        ),
      ]);
    }
    if (_repaired != null) {
      body.addAll([
        const SizedBox(height: AppSpacing.sm),
        Text(
          _repaired!,
          style: AppTypography.bodySmall.copyWith(color: colors.text.secondary),
        ),
      ]);
    }

    final actions = <Widget>[
      if (second != null) ...[
        ActionButton(
          label: 'Ask a second server',
          busyLabel: 'Checking...',
          errorFallback: 'Couldn\'t reach ${second.operator}.',
          onPressed: () =>
              ref.read(proposalsProvider.notifier).checkHeightWith(second.url),
        ),
        const SizedBox(height: AppSpacing.xs),
      ],
      if (trouble != null) ...[
        AppButton(
          expand: true,
          variant: second == null
              ? AppButtonVariant.primary
              : AppButtonVariant.secondary,
          onPressed: () => context.push('/zcash-server'),
          child: const Text('Pick another server'),
        ),
        const SizedBox(height: AppSpacing.xs),
      ],
      if (said.offersServer) ...[
        const PickZcashServer(),
        const SizedBox(height: AppSpacing.xs),
      ],
      if (hidden != null) ...[
        AppButton(
          expand: true,
          variant: AppButtonVariant.secondary,
          onPressed: () => context.push('/vault-server'),
          child: Text(moving ? 'See the move' : 'Move to another server'),
        ),
        const SizedBox(height: AppSpacing.xs),
      ],
      AppButton(
        expand: true,
        variant: suggested == null && failure != null
            ? AppButtonVariant.primary
            : trouble != null
            ? AppButtonVariant.ghost
            : AppButtonVariant.secondary,
        onPressed: _retrying ? null : _retry,
        child: Text(
          failure == null
              ? (_retrying ? 'Checking...' : 'Check now')
              : _retrying
              ? 'Trying...'
              : 'Try again',
        ),
      ),
      if (failure?.canRestoreRelay ?? false) ...[
        const SizedBox(height: AppSpacing.xs),
        ActionButton(
          label: 'Restore vault on the server',
          busyLabel: 'Restoring...',
          variant: AppButtonVariant.secondary,
          errorFallback: 'Couldn\'t restore the vault on the server.',
          onPressed: _restore,
        ),
      ],
      if (failure?.canReloadHistory ?? false) ...[
        const SizedBox(height: AppSpacing.xs),
        ActionButton(
          label: reloadHistoryLabel,
          busyLabel: 'Getting history...',
          variant: AppButtonVariant.secondary,
          errorFallback: 'Couldn\'t get the history.',
          onPressed: _reload,
        ),
      ],
      if (_canFollow(failure)) ...[
        const SizedBox(height: AppSpacing.xs),
        ActionButton(
          label: 'Follow the server instead',
          busyLabel: 'Following...',
          variant: AppButtonVariant.secondary,
          errorFallback: 'Couldn\'t follow the server.',
          onPressed: _follow,
        ),
      ],
      if (suggested == null &&
          ((failure?.canMoveRelay ?? false) ||
              isServerDown ||
              moving && (failure?.isVaultServerAway ?? false))) ...[
        const SizedBox(height: AppSpacing.xs),
        AppButton(
          expand: true,
          variant: AppButtonVariant.secondary,
          onPressed: () => context.push('/vault-server'),
          child: Text(moving ? 'See the move' : 'Move to another server'),
        ),
      ],
      if ((failure?.suggestsSettings ?? false) &&
          endpoint != SyncEndpoint.relay) ...[
        const SizedBox(height: AppSpacing.xs),
        AppButton(
          expand: true,
          variant: AppButtonVariant.ghost,
          onPressed: () => failure!.kind == SyncFailureKind.torFailed
              ? context.go('/settings')
              : context.push('/zcash-server'),
          child: Text(
            failure?.kind == SyncFailureKind.torFailed
                ? 'Tor settings'
                : 'Zcash server',
          ),
        ),
      ],
    ];

    return ZafeScreen(
      title: 'Status',
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: actions,
      ),
      children: body,
    );
  }
}

class MoveSuggestion extends StatelessWidget {
  const MoveSuggestion({
    super.key,
    required this.vaultName,
    required this.host,
    this.onMove,
    this.onPickAnother,
  });

  final String vaultName;
  final String host;
  final Future<void> Function()? onMove;
  final VoidCallback? onPickAnother;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return MobileSurfaceCard(
      cornerRadius: AppRadii.large,
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Move $vaultName to $host?',
            style: AppTypography.bodyLarge.copyWith(
              fontWeight: FontWeight.w600,
              color: colors.text.accent,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Still down after ${kSuggestMoveAfter.inHours} hours. Your funds are '
            'safe, and payments go on once enough signers move. '
            '$kMayHaveStarted',
            style: AppTypography.bodyMedium.copyWith(
              color: colors.text.secondary,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          ActionButton(
            label: 'Move',
            errorFallback: 'Couldn\'t start the move. Try again.',
            onPressed: onMove ?? () async {},
          ),
          const SizedBox(height: AppSpacing.xs),
          AppButton(
            expand: true,
            variant: AppButtonVariant.ghost,
            onPressed: onPickAnother,
            child: const Text('Pick another server'),
          ),
        ],
      ),
    );
  }
}

String _host(String url) => Uri.tryParse(url)?.authority ?? url;

final _loggedDetails = <String>{};

void _logDetail(SyncFailure failure) {
  if (failure.detail.isEmpty) return;
  final key = '${failure.kind.name}: ${failure.detail}';
  if (!_loggedDetails.add(key)) return;
  unawaited(
    CrashLog.instance?.record('sync-status', key) ?? Future<void>.value(),
  );
}
