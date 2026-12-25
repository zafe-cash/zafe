import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/errors/sync_failure.dart';
import '../providers/link_problem_provider.dart';
import '../features/send/payment_drafts.dart';
import '../features/signers/change_model.dart' show changeHoldsPayments;
import '../providers/member_changes_provider.dart';
import '../providers/proposals_provider.dart';
import '../features/home/server_trust.dart'
    show clockTroubleProvider, hiddenActivityProvider, kBehind, kDontApproveYet;
import '../features/signers/join_change_screen.dart' show notASignerYet;
import '../providers/chain_clock_provider.dart';
import '../features/home/sync_status_screen.dart' show currentSyncFailure;
import '../core/theme/app_theme.dart';
import '../features/vaults/vault_emblem.dart';
import '../providers/device_lock_provider.dart';
import '../providers/other_vaults_waiting_provider.dart';
import '../providers/tor_provider.dart';
import '../providers/vault_names_provider.dart';
import '../providers/vault_provider.dart';
import 'desk_unlinked.dart';
import 'desk_update_line.dart';
import 'desktop_kit.dart';
import 'desktop_popover.dart';
import 'desktop_status.dart';
import 'vault_menu.dart';

const double kSidebarWidth = 232;
const double kSidebarInset = 10;
const double kContentLeft = kSidebarWidth + 2 * kSidebarInset;

class DeskPlace {
  const DeskPlace(this.path, this.label, this.icon);
  final String path;
  final String label;
  final String icon;
}

const deskPlaces = [
  DeskPlace('/home', 'Home', DeskIcons.home),
  DeskPlace('/activity', 'Activity', DeskIcons.activity),
  DeskPlace('/signers', 'Signers', DeskIcons.signers),
  DeskPlace('/settings', 'Settings', DeskIcons.settings),
];

const _withNewPayment = ['/activity', '/signers'];
const _scenes = ['/home'];

final _placeKeys = {
  LogicalKeyboardKey.digit1: deskPlaces[0],
  LogicalKeyboardKey.digit2: deskPlaces[1],
  LogicalKeyboardKey.digit3: deskPlaces[2],
  LogicalKeyboardKey.digit4: deskPlaces[3],
};

class DeskLocation extends InheritedWidget {
  const DeskLocation({
    super.key,
    required this.path,
    required this.place,
    required super.child,
  });

  final String path;
  final DeskPlace place;

  static DeskLocation? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DeskLocation>();

  @override
  bool updateShouldNotify(DeskLocation old) =>
      old.path != path || old.place != place;
}

class DesktopFrame extends ConsumerStatefulWidget {
  const DesktopFrame({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<DesktopFrame> createState() => _DesktopFrameState();
}

final _payingPausedProvider = Provider<bool>(
  (ref) =>
      ref.watch(vaultProvider).canSign &&
          ref.watch(clockTroubleProvider) != null ||
      ref.watch(memberChangesProvider).changes.any(changeHoldsPayments),
);

class _DesktopFrameState extends ConsumerState<DesktopFrame> {
  GoRouter? _router;
  String _path = '/home';
  DeskPlace _place = deskPlaces.first;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final router = GoRouter.of(context);
    if (router != _router) {
      _router?.routerDelegate.removeListener(_onRoute);
      _router = router..routerDelegate.addListener(_onRoute);
      _onRoute();
    }
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _router?.routerDelegate.removeListener(_onRoute);
    super.dispose();
  }

  void _onRoute() {
    final router = _router;
    if (router == null || !mounted) return;
    if (router.routerDelegate.currentConfiguration.isEmpty) return;
    final path = router.state.uri.path;
    final place = deskPlaces.where((p) => path.startsWith(p.path)).firstOrNull;
    if (path == _path && (place == null || place == _place)) return;
    scheduleMicrotask(() {
      if (!mounted) return;
      setState(() {
        _path = path;
        if (place != null) _place = place;
      });
    });
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted) return false;
    if (!deskCommandPressed()) return false;
    final key = event.logicalKey;
    final place = _placeKeys[key];
    if (place == null &&
        key != LogicalKeyboardKey.keyN &&
        key != LogicalKeyboardKey.keyL) {
      return false;
    }
    if (ref.read(appLockedProvider)) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return false;
    if (place != null) {
      context.go(place.path);
      return true;
    }
    if (key == LogicalKeyboardKey.keyN) {
      final vault = ref.read(vaultProvider);
      if (vault.isLinked &&
          ref.read(unlinkedDaysProvider).containsKey(vault.activeId)) {
        return false;
      }
      if (ref.read(_payingPausedProvider)) return false;
      if (!_path.startsWith('/send')) context.push('/send');
      return true;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    ref.read(appLockedProvider.notifier).lock();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(paymentDraftsProvider, (_, _) {});
    final d = context.desk;
    final onPlace = deskPlaces.any((p) => p.path == _path);
    final fab =
        _withNewPayment.contains(_path) && !ref.watch(_payingPausedProvider);
    final vault = ref.watch(vaultProvider);
    final canSign = vault.canSign;
    final unlinkedOn = vault.isLinked
        ? ref.watch(unlinkedDaysProvider)[vault.activeId]
        : null;
    final relayError = ref.watch(proposalsProvider.select((p) => p.error));
    if (vault.isLinked && unlinkedOn == null && isUnlinkedError(relayError)) {
      final id = vault.activeId!;
      scheduleMicrotask(
        () => unawaited(ref.read(unlinkedDaysProvider.notifier).mark(id)),
      );
    }
    final frame = FocusScope(
      autofocus: unlinkedOn == null,
      child: DeskLocation(
        path: _path,
        place: _place,
        child: Material(
          color: d.window,
          child: Stack(
            children: [
              Positioned.fill(
                left: kContentLeft,
                child: Column(
                  children: [
                    const DeskStrip(),
                    Expanded(
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: FocusTraversalGroup(child: widget.child),
                          ),
                          if (onPlace && !_scenes.contains(_path))
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              height: 110,
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      stops: const [0, 0.75],
                                      colors: [
                                        d.window.withValues(alpha: 0),
                                        d.window,
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                left: kSidebarInset,
                top: kSidebarInset,
                bottom: kSidebarInset,
                width: kSidebarWidth,
                child: FocusTraversalGroup(child: _Sidebar(place: _place)),
              ),
              if (fab)
                Positioned(
                  right: 28,
                  bottom: 26,
                  child: NewPaymentButton(
                    label: canSign ? 'New payment' : 'Draft a payment',
                    onPressed: () => context.push('/send'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (unlinkedOn == null) return frame;
    return Stack(
      children: [
        Offstage(child: TickerMode(enabled: false, child: frame)),
        Positioned.fill(
          child: DeskUnlinked(vaultId: vault.activeId!, on: unlinkedOn),
        ),
      ],
    );
  }
}

class NewPaymentButton extends StatelessWidget {
  const NewPaymentButton({
    super.key,
    required this.onPressed,
    this.label = 'New payment',
  });

  final VoidCallback onPressed;
  final String label;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return DeskHover(
      semanticsLabel: label,
      onTap: onPressed,
      radius: 18,
      builder: (context, hover) => AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 140),
        transform: Matrix4.translationValues(0, hover ? -1 : 0, 0),
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.fromLTRB(18, 0, 22, 0),
        decoration: BoxDecoration(
          color: hover ? d.primary.bgPressed : d.primary.bg,
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: d.primary.halo,
              offset: const Offset(0, 10),
              blurRadius: 28,
            ),
            BoxShadow(
              color: d.raisedShadowFar,
              offset: const Offset(0, 2),
              blurRadius: 6,
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DeskIcon(DeskIcons.plus, color: d.primary.label),
            const SizedBox(width: 10),
            Text(
              label,
              style: DesktopType.buttonLarge.copyWith(color: d.primary.label),
            ),
            const SizedBox(width: 10),
            Keycap(deskKeys('N'), onFill: true),
          ],
        ),
      ),
    );
  }
}

class _Sidebar extends ConsumerWidget {
  const _Sidebar({required this.place});

  final DeskPlace place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Navigation',
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 14, 10, 10),
        decoration: BoxDecoration(
          color: d.surface,
          borderRadius: BorderRadius.circular(16),
          boxShadow: deskCardShadow(d),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _VaultSwitcherRow(),
            Container(height: 1, color: d.line),
            const SizedBox(height: 10),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final p in deskPlaces)
                      _NavItem(place: p, selected: p == place),
                  ],
                ),
              ),
            ),
            Container(height: 1, color: d.line),
            const DeskUpdateLine(),
            const _SidebarFoot(),
          ],
        ),
      ),
    );
  }
}

class _VaultSwitcherRow extends ConsumerStatefulWidget {
  const _VaultSwitcherRow();

  @override
  ConsumerState<_VaultSwitcherRow> createState() => _VaultSwitcherRowState();
}

class _VaultSwitcherRowState extends ConsumerState<_VaultSwitcherRow> {
  final _anchor = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final vault = ref.watch(vaultProvider);
    final summary = vault.summary;
    final id = vault.activeId;
    if (summary == null || id == null) return const SizedBox(height: 60);
    final name = ref.watch(activeVaultNameProvider) ?? summary.name;
    final waiting = ref.watch(otherVaultsWaitingProvider).value ?? false;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: DeskHover(
        key: _anchor,
        semanticsLabel: '$name, switch vault',
        onTap: () => showDeskPopover<void>(
          context,
          anchor: _anchor,
          width: 300,
          builder: (_) => const VaultMenu(),
        ),
        builder: (context, hover) => Container(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          decoration: BoxDecoration(
            color: hover ? d.window : null,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  VaultEmblem(vaultId: id, size: 38),
                  if (waiting)
                    Positioned(
                      right: -3,
                      top: -3,
                      child: Semantics(
                        label: 'Another vault needs you',
                        child: Container(
                          width: 11,
                          height: 11,
                          decoration: BoxDecoration(
                            color: d.goldGlow,
                            shape: BoxShape.circle,
                            border: Border.all(color: d.surface, width: 2),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _VaultName(name),
                    Text(
                      '${summary.threshold} of ${summary.members.length}',
                      style: DesktopType.body.copyWith(color: d.muted),
                    ),
                  ],
                ),
              ),
              DeskIcon(DeskIcons.updown, color: d.muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _VaultName extends StatelessWidget {
  const _VaultName(this.name);

  final String name;

  @override
  Widget build(BuildContext context) {
    final style = DesktopType.vaultName.copyWith(color: context.desk.ink);
    final asked = MediaQuery.textScalerOf(context);
    final size = style.fontSize!;
    return LayoutBuilder(
      builder: (context, box) {
        final words = TextPainter(
          text: TextSpan(text: name, style: style),
          textDirection: Directionality.of(context),
          textScaler: asked,
        );
        words.layout();
        final widest = words.minIntrinsicWidth;
        words.dispose();
        final scale = asked.scale(size) / size;
        final fits = widest <= box.maxWidth
            ? scale
            : math.max(
                math.min(1.0, scale),
                scale * (box.maxWidth - 1) / widest,
              );
        return Text(
          name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textScaler: TextScaler.linear(fits),
          style: style,
        );
      },
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({required this.place, required this.selected});

  final DeskPlace place;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Semantics(
        selected: selected,
        child: DeskHover(
          semanticsLabel: place.label,
          onTap: () => context.go(place.path),
          builder: (context, hover) => Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: selected || hover ? d.window : null,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: selected ? d.line : const Color(0x00000000),
              ),
            ),
            child: Row(
              children: [
                DeskIcon(
                  place.icon,
                  color: selected ? d.brandText : d.inkSecondary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    place.label,
                    style: DesktopType.bodyMedium.copyWith(
                      color: selected ? d.ink : d.inkSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarFoot extends ConsumerStatefulWidget {
  const _SidebarFoot();

  @override
  ConsumerState<_SidebarFoot> createState() => _SidebarFootState();
}

class _SidebarFootState extends ConsumerState<_SidebarFoot> {
  final _anchor = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final state = deskSyncState(ref);
    final linked = ref.watch(vaultProvider.select((v) => v.isLinked));
    final wait = deskLinkWait(ref);
    final sync = wait != null && state.tone != SyncTone.warn
        ? DeskSyncState(wait.$1, SyncTone.warn, null)
        : linked && state.tone == SyncTone.ok
        ? DeskSyncState('Linked to your phone', SyncTone.ok, state.failure)
        : state;
    final dot = switch (sync.tone) {
      SyncTone.ok => d.okText,
      SyncTone.busy => d.brandText,
      SyncTone.warn => d.goldGlow,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 0, 0),
      child: Row(
        children: [
          Expanded(
            child: DeskHover(
              key: _anchor,
              semanticsLabel: sync.label,
              onTap: () => showDeskPopover<void>(
                context,
                anchor: _anchor,
                width: 320,
                above: true,
                builder: (_) => const DeskStatusCard(),
              ),
              builder: (context, hover) => Row(
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: dot,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: dot.withValues(alpha: 0.22),
                          spreadRadius: 3,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      sync.label,
                      style: DesktopType.body.copyWith(
                        color: sync.tone == SyncTone.warn ? d.ink : d.muted,
                        decoration: hover ? TextDecoration.underline : null,
                        decorationColor: d.muted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Tooltip(
            message: 'Lock (${deskKeys('L')})',
            child: DeskHover(
              semanticsLabel: 'Lock',
              onTap: () {
                FocusManager.instance.primaryFocus?.unfocus();
                ref.read(appLockedProvider.notifier).lock();
              },
              builder: (context, hover) => Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: hover ? d.window : null,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: DeskIcon(DeskIcons.lock, color: d.inkSecondary),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum SyncTone { ok, busy, warn }

class DeskSyncState {
  const DeskSyncState(this.label, this.tone, this.failure);
  final String label;
  final SyncTone tone;
  final SyncFailure? failure;
}

(String, String)? deskLinkWait(WidgetRef ref) {
  final linked = ref.watch(vaultProvider.select((v) => v.isLinked));
  if (!linked) return null;
  return linkWait(ref.watch(linkProblemProvider));
}

SyncFailure? deskFailure(WidgetRef ref) {
  final vault = ref.watch(vaultProvider);
  if (vault.isLinked) {
    final problem = ref.watch(linkProblemProvider);
    if (problem != null) {
      final sync = vault.syncError;
      return homeSyncFailure(syncError: isLinkProblem(sync) ? null : sync);
    }
  }
  return currentSyncFailure(ref);
}

DeskSyncState deskSyncState(WidgetRef ref) {
  final vault = ref.watch(vaultProvider);
  final failure = deskFailure(ref);
  final tor = ref.watch(torProvider);
  final torLabel = tor.homeLabel;
  final failing =
      tor.failed ||
      (torLabel == null && failure != null && !failure.isTransient);
  final trouble = ref.watch(clockTroubleProvider);
  final hides = ref.watch(hiddenActivityProvider) != null;
  final behind = ref.watch(chainClockProvider)?.behind ?? false;
  var warns = failing;
  final String label;
  if (torLabel != null) {
    label = torLabel;
  } else if (failure != null) {
    label = failure.statusLabel;
  } else if (trouble != null) {
    label = trouble.label;
    warns = true;
  } else if (hides) {
    label = kDontApproveYet;
    warns = true;
  } else if (vault.syncing) {
    label = vault.firstSync ? 'First sync...' : 'Syncing...';
  } else if (behind) {
    label = kBehind;
    warns = true;
  } else if (vault.balance != null) {
    label = notASignerYet(ref) ? 'Connected' : 'Synced';
  } else {
    label = 'Connecting...';
  }
  final tone = warns
      ? SyncTone.warn
      : label == 'Synced' || label == 'Connected'
      ? SyncTone.ok
      : SyncTone.busy;
  return DeskSyncState(label, tone, failing ? failure : null);
}

String deskVaultName(WidgetRef ref) {
  final vault = ref.watch(vaultProvider);
  return ref.watch(activeVaultNameProvider) ??
      ref.watch(vaultNamesProvider)[vault.activeId] ??
      vault.summary?.name ??
      'Vault';
}
