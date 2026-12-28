import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/errors/sync_failure.dart';
import '../core/theme/app_theme.dart';
import '../features/home/home_model.dart' show kNoConnection;
import '../features/home/home_screen.dart' show isOffline, offlineWords;
import '../features/home/reading_line.dart' show kPickZcashServer;
import '../features/home/sync_status_screen.dart' show statusWords;
import '../features/settings/zcash_server_screen.dart' show endpointHost;
import '../providers/endpoints_provider.dart';
import '../providers/link_problem_provider.dart';
import '../providers/proposals_provider.dart';
import '../providers/tor_provider.dart';
import '../providers/vault_address_provider.dart';
import '../providers/vault_provider.dart';
import '../providers/vault_relay.dart';
import '../rust/api/linked.dart' as linked_api;
import 'desk_unlinked.dart'
    show canFollow, followErrorProvider, followLabel, followLinkedMove;
import 'desktop_frame.dart';
import 'desktop_kit.dart';

class DeskStrip extends ConsumerWidget {
  const DeskStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final failure = deskSyncState(ref).failure;
    final wait = deskLinkWait(ref);
    final moved = canFollow(ref.watch(linkProblemProvider));
    if (wait != null &&
        DeskLocation.of(context)?.path == '/receive' &&
        ref.watch(vaultAddressProvider.select((a) => a.hasError))) {
      return const SizedBox.shrink();
    }
    if (wait != null && (moved || failure == null)) {
      final followError = moved ? ref.watch(followErrorProvider) : null;
      return DeskNotice(
        title: wait.$1,
        body: followError ?? wait.$2,
        action: moved ? followLabel(ref.watch(linkProblemProvider)) : null,
        onAction: moved ? () => unawaited(followLinkedMove(ref)) : null,
        other: followError == null ? null : 'Link again',
        onOther: followError == null ? null : () => context.push('/link'),
      );
    }
    if (failure == null || DeskLocation.of(context)?.path == '/status') {
      return const SizedBox.shrink();
    }
    if (isOffline(failure)) {
      final synced = ref.watch(vaultProvider.select((v) => v.syncedAt));
      final id = ref.watch(vaultProvider.select((v) => v.activeId));
      return DeskNotice(
        title: failure.isNamed ? failure.title : kNoConnection,
        body: offlineWords(ref, failure, id == null ? null : synced[id]),
        action: 'Details',
        onAction: () => context.push('/status'),
        other: failure.needsAnotherZcashServer ? kPickZcashServer : null,
        onOther: () => context.push('/zcash-server'),
      );
    }
    return DeskNotice(
      title: failure.title,
      body: failure.explanation,
      action: 'Details',
      onAction: () => context.push('/status'),
      other: failure.needsAnotherZcashServer ? kPickZcashServer : null,
      onOther: () => context.push('/zcash-server'),
    );
  }
}

class DeskNotice extends StatelessWidget {
  const DeskNotice({
    super.key,
    required this.title,
    required this.body,
    this.action,
    this.onAction,
    this.other,
    this.onOther,
  });

  final String title;
  final String body;
  final String? action;
  final VoidCallback? onAction;
  final String? other;
  final VoidCallback? onOther;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final under = MediaQuery.textScalerOf(context).scale(10) > 14;
    final said = [
      DeskIcon(DeskIcons.warn, color: d.ink),
      const SizedBox(width: 10),
      Flexible(
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: body.isEmpty ? '$title.' : '$title. ',
                style: DesktopType.bodyStrong.copyWith(color: d.ink),
              ),
              TextSpan(
                text: body,
                style: DesktopType.body.copyWith(color: d.ink),
              ),
            ],
          ),
        ),
      ),
    ];
    final links = [
      for (final (label, tap) in [
        if (other != null) (other!, onOther),
        if (action != null) (action!, onAction),
      ])
        DeskHover(
          semanticsLabel: label,
          onTap: tap,
          builder: (context, hover) => Text(
            label,
            style: DesktopType.bodyStrong.copyWith(
              color: d.brandText,
              decoration: hover ? TextDecoration.underline : null,
              decorationColor: d.brandText,
            ),
          ),
        ),
    ];
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: 46),
        padding: const EdgeInsets.fromLTRB(24, 10, 24, 10),
        decoration: BoxDecoration(
          color: Color.lerp(d.window, d.goldGlow, 0.16),
          border: Border(
            bottom: BorderSide(color: d.goldGlow.withValues(alpha: 0.35)),
          ),
        ),
        child: under
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: said,
                  ),
                  if (links.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(spacing: 24, runSpacing: 8, children: links),
                  ],
                ],
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ...said,
                  for (final link in links) ...[
                    const SizedBox(width: 12),
                    link,
                  ],
                ],
              ),
      ),
    );
  }
}

class DeskStatusCard extends ConsumerStatefulWidget {
  const DeskStatusCard({super.key});

  @override
  ConsumerState<DeskStatusCard> createState() => _DeskStatusCardState();
}

class _DeskStatusCardState extends ConsumerState<DeskStatusCard> {
  bool _checking = false;

  Future<void> _check() async {
    setState(() => _checking = true);
    try {
      await ref.read(proposalsProvider.notifier).refresh();
      await ref.read(vaultProvider.notifier).sync(force: true);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final vault = ref.watch(vaultProvider);
    final failure = deskSyncState(ref).failure;
    final endpoints = ref.watch(endpointsProvider);
    final relay = deskVaultRelayUrl(ref) ?? endpoints.relayUrl;
    final syncing = failure == null && (vault.syncing || _checking);
    final said = statusWords(
      ref,
      failure,
      syncing: syncing,
      firstSync: syncing && vault.firstSync,
    );
    final synced = vault.activeId == null
        ? null
        : vault.syncedAt[vault.activeId];
    final tor = ref.watch(torProvider);
    final rows = <(String, String)>[
      ('Last synced', formatLastSuccess(synced)),
      ('Zcash server', endpointHost(endpoints.lightwalletdUrl)),
      ('Server', endpointHost(relay)),
      if (tor.enabled) ('Tor', tor.statusLabel),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    said.title,
                    style: DesktopType.section.copyWith(color: d.ink),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    said.body,
                    style: DesktopType.body.copyWith(color: d.inkSecondary),
                  ),
                  const SizedBox(height: 12),
                  for (final (label, value) in rows)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              label,
                              style: DesktopType.body.copyWith(color: d.muted),
                            ),
                          ),
                          Text(
                            value,
                            style: DesktopType.body.copyWith(color: d.ink),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              DeskButton(
                label: 'Details',
                kind: DeskButtonKind.ghost,
                height: 36,
                onPressed: () {
                  Navigator.of(context).pop();
                  context.push('/status');
                },
              ),
              DeskButton(
                label: failure == null ? 'Check now' : 'Try again',
                kind: DeskButtonKind.secondary,
                height: 36,
                busy: _checking,
                onPressed: _check,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String? deskVaultRelayUrl(WidgetRef ref) {
  final view = ref.watch(vaultProvider.select((v) => v.view));
  if (view != null) {
    try {
      return linked_api.linkedVaultInfo(view: view).relayUrl;
    } catch (_) {
      return null;
    }
  }
  return ref.watch(activeVaultRelayProvider)?.url;
}
