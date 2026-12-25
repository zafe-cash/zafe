part of '../features/settings/settings_screen.dart';

class _DeskSettings extends ConsumerWidget {
  const _DeskSettings();

  Future<void> _tor(WidgetRef ref, Future<void> Function() change) async {
    await change();
    if (ref.read(torProvider).failed) return;
    await ref.read(proposalsProvider.notifier).refreshFresh();
    await ref.read(vaultProvider.notifier).sync(force: true);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final vault = ref.watch(vaultProvider);
    final summary = vault.summary;
    if (summary == null) return const SizedBox.shrink();
    final hideAmounts = ref.watch(privacyModeProvider);
    final paymentSounds = ref.watch(paymentSoundsProvider);
    final themeMode = ref.watch(themeModeProvider);
    final appLock = ref.watch(appLockDelayProvider);
    final keepRunning = ref.watch(keepRunningProvider).value ?? false;
    final endpoints = ref.watch(endpointsProvider);
    final vaultRelay = ref.watch(activeVaultRelayProvider);
    final moving = ref.watch(relayMoveProvider.select((m) => m.moving));
    final backedUp = ref.watch(backupStatusProvider).value;
    final tor = ref.watch(torProvider);
    final vaultName = ref.watch(activeVaultNameProvider) ?? summary.name;
    final canSign = vault.canSign;
    final linkedRelay = canSign ? null : deskVaultRelayUrl(ref);
    return DeskPage(
      maxWidth: 720,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              'Settings',
              style: DesktopType.pageTitle.copyWith(color: d.ink),
            ),
          ),
          _DeskGroup(
            title: 'Privacy',
            rows: [
              _DeskRow(
                label: 'Use Tor',
                value: tor.failed
                    ? 'Couldn\'t connect'
                    : tor.connecting
                    ? 'Connecting...'
                    : null,
                valueColor: tor.failed ? d.destructiveText : null,
                trailing: DeskSwitch(
                  value: tor.enabled,
                  label: 'Use Tor',
                  onChanged: (v) => _tor(
                    ref,
                    () => ref.read(torProvider.notifier).setEnabled(v),
                  ),
                ),
                below: tor.failed
                    ? DeskHover(
                        semanticsLabel: 'Try Tor again',
                        onTap: () => _tor(
                          ref,
                          () => ref.read(torProvider.notifier).retry(),
                        ),
                        builder: (context, hover) => Text(
                          'Try again',
                          style: DesktopType.bodyMedium.copyWith(
                            color: d.brandText,
                            decoration: hover ? TextDecoration.underline : null,
                            decorationColor: d.brandText,
                          ),
                        ),
                      )
                    : null,
              ),
              _DeskRow(
                label: 'Hide amounts',
                trailing: DeskSwitch(
                  value: hideAmounts,
                  label: 'Hide amounts',
                  onChanged: (_) =>
                      ref.read(privacyModeProvider.notifier).toggle(),
                ),
              ),
            ],
          ),
          _DeskGroup(
            title: 'This computer',
            rows: [
              if (usesSealedStore)
                _DeskRow(
                  label: 'Password',
                  value: 'Change',
                  onTap: () => context.push('/computer-password'),
                ),
              AppMenu(
                items: [
                  for (final delay in AppLockDelay.values)
                    if (delay != AppLockDelay.immediately)
                      AppMenuItem(
                        icon: delay == AppLockDelay.off
                            ? AppIcons.unlock
                            : AppIcons.lock,
                        label: delay.label,
                        selected: delay == appLock,
                        onTap: () => const SettingsScreen()._setAppLock(
                          context,
                          ref,
                          appLock,
                          delay,
                        ),
                      ),
                ],
                builder: (context, open) => _DeskRow(
                  label: 'Lock app',
                  value: appLock.label,
                  onTap: open,
                ),
              ),
              if (appLock != AppLockDelay.off || usesSealedStore)
                _DeskRow(
                  label: kLockHintLabel,
                  trailing: DeskSwitch(
                    value: ref.watch(lockHintProvider).value ?? true,
                    label: kLockHintLabel,
                    onChanged: (v) =>
                        ref.read(lockHintProvider.notifier).set(v),
                  ),
                ),
              if (hasDesktopTray)
                _DeskRow(
                  label: 'Keep running when closed',
                  trailing: DeskSwitch(
                    value: keepRunning,
                    label: 'Keep running when closed',
                    onChanged: (v) =>
                        ref.read(keepRunningProvider.notifier).set(v),
                  ),
                ),
              _DeskRow(
                label: 'Zcash server',
                value: endpointHost(endpoints.lightwalletdUrl),
                onTap: () => context.push('/zcash-server'),
              ),
            ],
          ),
          _DeskGroup(
            title: vaultName,
            rows: [
              if (canSign)
                _DeskRow(
                  label: 'Back up',
                  value: switch (backedUp) {
                    true => 'Saved',
                    false => 'Not yet',
                    null => null,
                  },
                  valueColor: backedUp == false ? d.goldText : null,
                  onTap: () => context.push('/export'),
                ),
              if (canSign)
                _DeskRow(
                  label: 'Spending limit',
                  value: policyShort(ref.watch(policyProvider).value?.now),
                  onTap: () => context.push('/spending-policy'),
                ),
              if (canSign)
                _DeskRow(
                  label: 'Server',
                  value: moving
                      ? 'Moving...'
                      : vaultRelay == null
                      ? null
                      : endpointHost(vaultRelay.url),
                  onTap: () => context.push('/vault-server'),
                )
              else
                _DeskRow(
                  label: 'Server',
                  value: linkedRelay == null ? null : endpointHost(linkedRelay),
                ),
              _DeskRow(
                label: 'How it\'s protected',
                onTap: () => context.push('/vault-protection'),
              ),
              if (!canSign) const _DeskUnlinkRow(),
            ],
          ),
          _DeskGroup(
            title: 'App',
            rows: [
              const DeskUpdateRow(version: _appVersion),
              _DeskRow(
                label: 'Theme',
                trailing: DeskSegmented<ThemeMode>(
                  value: themeMode,
                  options: const [
                    (ThemeMode.system, 'System'),
                    (ThemeMode.light, 'Light'),
                    (ThemeMode.dark, 'Dark'),
                  ],
                  onChanged: (m) => ref.read(themeModeProvider.notifier).set(m),
                ),
              ),
              _DeskRow(
                label: 'Payment sounds',
                trailing: DeskSwitch(
                  value: paymentSounds,
                  label: 'Payment sounds',
                  onChanged: (_) =>
                      ref.read(paymentSoundsProvider.notifier).toggle(),
                ),
              ),
              _DeskRow(
                label: 'Diagnostic report',
                value: 'Stays on this computer',
                onTap: () => context.push('/diagnostics'),
              ),
              _DeskRow(
                label: 'Open-source licenses',
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'Zafe',
                  applicationVersion: _appVersion,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DeskGroup extends StatelessWidget {
  const _DeskGroup({required this.title, required this.rows});

  final String title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: DeskCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  style: DesktopType.day.copyWith(color: d.muted),
                ),
              ),
            ),
            ...rows,
          ],
        ),
      ),
    );
  }
}

class _DeskRow extends StatelessWidget {
  const _DeskRow({
    required this.label,
    this.value,
    this.valueColor,
    this.trailing,
    this.onTap,
    this.below,
  });

  final String label;
  final String? value;
  final Color? valueColor;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return DeskHover(
      semanticsLabel: [label, ?value].join(', '),
      onTap: onTap,
      builder: (context, hover) => Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: hover && onTap != null ? d.window : null,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: DesktopType.body.copyWith(color: d.ink),
                  ),
                ),
                if (value != null)
                  Text(
                    value!,
                    style: DesktopType.body.copyWith(
                      color: valueColor ?? d.muted,
                    ),
                  ),
                if (trailing != null) ...[const SizedBox(width: 12), trailing!],
              ],
            ),
            if (below != null) ...[const SizedBox(height: 6), below!],
          ],
        ),
      ),
    );
  }
}

class DeskSwitch extends StatelessWidget {
  const DeskSwitch({
    super.key,
    required this.value,
    required this.label,
    required this.onChanged,
  });

  final bool value;
  final String label;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Semantics(
      toggled: value,
      label: label,
      child: DeskHover(
        onTap: () => onChanged(!value),
        builder: (context, hover) => AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 140),
          width: 38,
          height: 22,
          padding: const EdgeInsets.all(3),
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          decoration: BoxDecoration(
            color: value ? d.primary.bg : d.surfaceSunk,
            borderRadius: BorderRadius.circular(11),
            border: value ? null : Border.all(color: d.line),
          ),
          child: Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              color: d.paper,
              shape: BoxShape.circle,
              boxShadow: [BoxShadow(color: d.cardShadowFar, blurRadius: 3)],
            ),
          ),
        ),
      ),
    );
  }
}

class _DeskUnlinkRow extends ConsumerStatefulWidget {
  const _DeskUnlinkRow();

  @override
  ConsumerState<_DeskUnlinkRow> createState() => _DeskUnlinkRowState();
}

class _DeskUnlinkRowState extends ConsumerState<_DeskUnlinkRow> {
  bool _busy = false;
  String? _error;

  Future<void> _unlink() async {
    if (_busy) return;
    final ok = await showDeskConfirm(
      context,
      title: 'Unlink this computer?',
      body: 'It stops getting new payments. What it already saw stays on it.',
      confirmLabel: 'Unlink',
      cancelLabel: 'Keep it',
    );
    if (!ok || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await deskUnlink(ref);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Couldn\'t unlink. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return _DeskRow(
      label: 'Unlink this computer',
      value: _busy ? 'Unlinking...' : null,
      onTap: _busy ? null : _unlink,
      below: _error == null
          ? null
          : Text(
              _error!,
              style: DesktopType.body.copyWith(color: d.destructiveText),
            ),
    );
  }
}
