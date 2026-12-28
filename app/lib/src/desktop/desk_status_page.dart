part of '../features/home/sync_status_screen.dart';

const kMoveVaultServer = 'Move the vault to another server';

extension _DeskStatus on _SyncStatusScreenState {
  Widget _desk() {
    final d = context.desk;
    final failure = deskFailure(ref);
    final vault = ref.watch(vaultProvider);
    final endpoints = ref.watch(endpointsProvider);
    final canSign = vault.canSign;
    final relay = deskVaultRelayUrl(ref) ?? endpoints.relayUrl;
    final moving = ref.watch(relayMoveProvider.select((m) => m.moving));
    final tor = ref.watch(torProvider);
    final refreshedAt =
        ref.watch(proposalsProvider.select((p) => p.refreshedAt)) ??
        relayLastReached(vault.summary?.vaultId);
    final syncedAt =
        (vault.activeId == null ? null : vault.syncedAt[vault.activeId]) ??
        _savedSyncedAt;
    final relayDown =
        failure != null &&
        (failure.endpoint == SyncEndpoint.relay ||
            failure.kind == SyncFailureKind.serverBusy ||
            failure.kind == SyncFailureKind.offline);
    final chainDown =
        failure != null &&
        (failure.endpoint == SyncEndpoint.lightwalletd ||
            failure.kind == SyncFailureKind.offline ||
            failure.kind == SyncFailureKind.wrongNetwork ||
            failure.kind == SyncFailureKind.serverBehind);
    final syncing = failure == null && (vault.syncing || _retrying);
    final said = statusWords(
      ref,
      failure,
      syncing: syncing,
      firstSync: syncing && vault.firstSync,
    );
    final StatusWords(:trouble, :hidden, :second) = said;
    final downSince = (failure?.isVaultServerAway ?? false) && vault.hasVault
        ? relayUnreachableSince(vault.summary!.vaultId)
        : null;
    final isServerDown = isTheServerDown(ref, failure, vault.summary?.vaultId);
    final longOutage =
        canSign &&
        isServerDown &&
        downSince != null &&
        DateTime.now().difference(downSince) >= kSuggestMoveAfter &&
        !moving;
    final vaultRelay = ref.watch(activeVaultRelayProvider)?.url;
    if (longOutage && vaultRelay != null) _suggest(vaultRelay);
    final suggested = longOutage ? _suggested : null;
    final name = ref.watch(activeVaultNameProvider) ?? 'this vault';
    final endpoint = failure?.endpoint;
    final picks =
        (failure?.suggestsSettings ?? false) &&
        endpoint != SyncEndpoint.relay &&
        failure?.kind != SyncFailureKind.relayUnreachable &&
        failure?.kind != SyncFailureKind.relayMembership;
    final tries =
        failure != null &&
        failure.kind != SyncFailureKind.wrongNetwork &&
        !failure.canRestoreRelay &&
        !failure.canFollowRelay;
    String last(DateTime? at) => formatLastSuccess(at);
    Widget card({
      required String icon,
      required String title,
      required String detail,
      required String state,
      required SyncTone? tone,
    }) {
      final dot = switch (tone) {
        SyncTone.ok => d.okText,
        SyncTone.busy => d.brandText,
        SyncTone.warn => d.goldGlow,
        null => null,
      };
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: DeskCard(
          padding: const EdgeInsets.fromLTRB(18, 16, 20, 16),
          child: LayoutBuilder(
            builder: (context, box) {
              final under =
                  box.maxWidth < MediaQuery.textScalerOf(context).scale(480);
              final says = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (dot != null) ...[
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: dot,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      state,
                      style: DesktopType.body.copyWith(color: d.ink),
                    ),
                  ),
                ],
              );
              return Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: d.surfaceSunk,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: DeskIcon(icon, color: d.brandText),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: DesktopType.bodyStrong.copyWith(color: d.ink),
                        ),
                        Text(
                          detail,
                          style: DesktopType.body.copyWith(color: d.muted),
                        ),
                        if (under) ...[const SizedBox(height: 4), says],
                      ],
                    ),
                  ),
                  if (!under) ...[
                    const SizedBox(width: 20),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: box.maxWidth * 0.4),
                      child: says,
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      );
    }

    return DeskPushedPage(
      title: DeskLocation.of(context)?.place?.label ?? 'Settings',
      child: DeskPage(
        maxWidth: 720,
        padding: const EdgeInsets.fromLTRB(40, 70, 40, 60),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                'Status',
                style: DesktopType.pageTitle.copyWith(color: d.ink),
              ),
            ),
            if (failure != null ||
                trouble != null ||
                hidden != null ||
                said.behind ||
                said.offersServer) ...[
              const SizedBox(height: 14),
              DeskNext(
                said.title,
                body: said.body,
                icon: DeskIcons.warn,
                tone: DeskTone.warn,
                lifted: true,
              ),
              if (said.unproven case final txid?)
                DeskFact('Tx ID', txid, child: DeskTxId(txid: txid)),
            ],
            const SizedBox(height: 8),
            card(
              icon: DeskIcons.shield,
              title: tor.connection == TorConnection.connected
                  ? 'Connected through Tor'
                  : 'Use Tor',
              detail: !tor.enabled
                  ? 'Servers see this computer\'s address'
                  : tor.connection == TorConnection.connected
                  ? 'Servers see a Tor exit, not your address'
                  : 'Nothing is sent until Tor connects',
              state: tor.enabled ? tor.statusLabel : 'Off',
              tone: tor.failed
                  ? SyncTone.warn
                  : tor.connecting
                  ? SyncTone.busy
                  : tor.enabled
                  ? SyncTone.ok
                  : null,
            ),
            card(
              icon: DeskIcons.server,
              title: 'Vault server · ${_host(relay)}',
              detail: 'Last reached: ${last(refreshedAt)}',
              state: relayDown
                  ? failure.statusLabel
                  : moving
                  ? 'Moving...'
                  : 'Answering',
              tone: relayDown ? SyncTone.warn : SyncTone.ok,
            ),
            card(
              icon: DeskIcons.activity,
              title: 'Zcash server · ${_host(endpoints.lightwalletdUrl)}',
              detail: 'Last synced: ${last(syncedAt)}',
              state: chainDown
                  ? failure.statusLabel
                  : trouble != null
                  ? trouble.label
                  : said.behind
                  ? said.title
                  : ref.watch(stillReadingProvider) != null
                  ? kReadingHistory
                  : vault.syncing
                  ? 'Syncing...'
                  : 'Synced',
              tone: chainDown || trouble != null || said.behind
                  ? SyncTone.warn
                  : vault.syncing || ref.watch(stillReadingProvider) != null
                  ? SyncTone.busy
                  : SyncTone.ok,
            ),
            if (suggested != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: DeskCard(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Move $name to ${relayHost(suggested)}?',
                        style: DesktopType.bodyStrong.copyWith(color: d.ink),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Still down after ${kSuggestMoveAfter.inHours} hours. Your funds are '
                        'safe, and payments go on once enough signers move. '
                        '$kMayHaveStarted',
                        style: DesktopType.body.copyWith(color: d.muted),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          DeskActionButton(
                            alignStart: true,
                            label: 'Move',
                            errorFallback:
                                'Couldn\'t start the move. Try again.',
                            onPressed: () => _moveTo(suggested),
                          ),
                          DeskButton(
                            label: kMoveVaultServer,
                            kind: DeskButtonKind.secondary,
                            onPressed: () => context.push('/vault-server'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            if (_repaired != null) DeskNote(_repaired!),
            if (!canSign && _otherHistory) const DeskNote(relinkForHistory),
            if (!canSign && (failure?.isVaultServerAway ?? false))
              const DeskNote(kLinkAgainAfterMove),
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                if (second != null)
                  DeskActionButton(
                    alignStart: true,
                    label: 'Ask a second server',
                    busyLabel: 'Checking...',
                    errorFallback: 'Couldn\'t reach ${second.operator}.',
                    onPressed: () async {
                      try {
                        await ref
                            .read(proposalsProvider.notifier)
                            .checkHeightWith(second.url);
                      } finally {
                        _secondAsked();
                      }
                    },
                  ),
                if (trouble != null && (second == null || _askedSecond))
                  DeskButton(
                    label: kPickZcashServer,
                    kind: second == null
                        ? DeskButtonKind.primary
                        : DeskButtonKind.secondary,
                    onPressed: () => context.push('/zcash-server'),
                  ),
                if (said.offersServer) const PickZcashServer(),
                if (tries)
                  DeskButton(
                    label: _retrying ? 'Trying...' : 'Try again',
                    kind: DeskButtonKind.secondary,
                    busy: _retrying,
                    onPressed: _retrying ? null : () => unawaited(_retry()),
                  ),
                if (!canSign && (failure?.isVaultServerAway ?? false))
                  DeskButton(
                    label: 'Link again',
                    kind: DeskButtonKind.secondary,
                    onPressed: () => context.push('/link'),
                  ),
                if (canSign && (failure?.canRestoreRelay ?? false))
                  DeskActionButton(
                    alignStart: true,
                    label: 'Restore vault on the server',
                    busyLabel: 'Restoring...',
                    errorFallback: 'Couldn\'t restore the vault on the server.',
                    onPressed: _restore,
                  ),
                if (failure?.canReloadHistory ?? false)
                  DeskActionButton(
                    alignStart: true,
                    label: reloadHistoryLabel,
                    busyLabel: 'Getting history...',
                    errorFallback: 'Couldn\'t get the history.',
                    onPressed: _reload,
                  ),
                if (canSign && _canFollow(failure))
                  DeskActionButton(
                    alignStart: true,
                    label: 'Follow the server instead',
                    busyLabel: 'Following...',
                    kind: DeskButtonKind.secondary,
                    errorFallback: 'Couldn\'t follow the server.',
                    onPressed: _follow,
                  ),
                if (canSign &&
                    suggested == null &&
                    (moving ||
                        hidden != null ||
                        isServerDown ||
                        (failure?.canMoveRelay ?? false)))
                  DeskButton(
                    label: moving ? 'See the move' : kMoveVaultServer,
                    kind: DeskButtonKind.secondary,
                    onPressed: () => context.push('/vault-server'),
                  ),
                if (failure?.kind == SyncFailureKind.torFailed)
                  DeskButton(
                    label: 'Tor settings',
                    kind: DeskButtonKind.secondary,
                    onPressed: () => context.go('/settings'),
                  )
                else if (picks)
                  DeskButton(
                    label: kPickZcashServer,
                    kind: DeskButtonKind.secondary,
                    onPressed: () => context.push('/zcash-server'),
                  ),
                DeskButton(
                  label: 'Diagnostic report',
                  kind: DeskButtonKind.secondary,
                  onPressed: () => context.push('/diagnostics'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
