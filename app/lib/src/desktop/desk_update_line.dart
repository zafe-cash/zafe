import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_typography.dart';
import '../providers/device_lock_provider.dart';
import '../services/desktop_update.dart';
import '../services/relaunch_guard.dart';
import 'desktop_dialog.dart';
import 'desktop_kit.dart';

class RelaunchWaitBuilder extends ConsumerWidget {
  const RelaunchWaitBuilder({super.key, required this.builder});

  final Widget Function(BuildContext context, RelaunchWait? wait) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = GoRouter.maybeOf(context);
    if (router == null) return builder(context, null);
    return ListenableBuilder(
      listenable: Listenable.merge([
        router.routerDelegate,
        ref.watch(relaunchGuardProvider),
      ]),
      builder: (context, _) =>
          builder(context, relaunchWaitNow(ref.watch, router)),
    );
  }
}

Future<void> relaunchToUpdate(BuildContext context, WidgetRef ref) async {
  final router = GoRouter.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  final navigator = Navigator.of(context, rootNavigator: true);
  RelaunchWait? waits() => relaunchWaitNow(container.read, router);
  if (waits() != null) return;
  final cover = RawDialogRoute<void>(
    barrierDismissible: false,
    barrierColor: const Color(0x00000000),
    transitionDuration: Duration.zero,
    pageBuilder: (_, _, _) =>
        const PopScope(canPop: false, child: SizedBox.expand()),
  );
  unawaited(navigator.push(cover));
  try {
    await container.read(desktopUpdateProvider.notifier).relaunch(waits);
  } finally {
    if (cover.isActive) navigator.removeRoute(cover);
  }
}

class DeskUpdateLine extends ConsumerStatefulWidget {
  const DeskUpdateLine({super.key});

  @override
  ConsumerState<DeskUpdateLine> createState() => _DeskUpdateLineState();
}

class _DeskUpdateLineState extends ConsumerState<DeskUpdateLine> {
  String? _asked;

  void _askIfRequired(DesktopUpdate update, RelaunchWait? wait) {
    final version = update.offer?.version ?? update.ready?.version;
    final words = updateWords(update);
    final needsHand =
        update.isReady ||
        update.phase == DesktopUpdatePhase.available &&
            updateNeedsHand(update.offer);
    if (!update.mandatory ||
        version == null ||
        version == _asked ||
        !needsHand ||
        update.isRelaunching ||
        wait != null ||
        ref.watch(appLockedProvider) ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    _asked = version;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_ask(version, update, words));
    });
  }

  Future<void> _ask(
    String version,
    DesktopUpdate update,
    UpdateWords words,
  ) async {
    final why = update.relayRequires
        ? 'Your vault\'s server needs a newer Zafe.'
        : 'This update is required.';
    final ok = await showDeskConfirm(
      context,
      title: 'Update Zafe to $version',
      body: update.isReady ? why : '$why ${words.status}',
      confirmLabel: words.act == UpdateAct.check
          ? 'Open Settings'
          : words.label!,
      cancelLabel: 'Later',
      destructive: false,
    );
    if (!ok || !mounted) return;
    switch (words.act) {
      case UpdateAct.relaunch:
        await relaunchToUpdate(context, ref);
      case UpdateAct.download:
        await ref.read(desktopUpdateProvider.notifier).openDownload();
      case UpdateAct.check:
        context.go('/settings');
    }
  }

  @override
  Widget build(BuildContext context) {
    final update = ref.watch(desktopUpdateProvider);
    return RelaunchWaitBuilder(
      builder: (context, wait) {
        _askIfRequired(update, wait);
        if (!update.isReady) return const SizedBox.shrink();
        return _Line(
          wait: wait,
          isRelaunching: update.isRelaunching,
          error: update.relaunchError,
          onTap: wait != null || update.isRelaunching
              ? null
              : () => unawaited(relaunchToUpdate(context, ref)),
        );
      },
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({
    required this.wait,
    required this.isRelaunching,
    required this.error,
    required this.onTap,
  });

  final RelaunchWait? wait;
  final bool isRelaunching;
  final String? error;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final label = isRelaunching ? 'Relaunching...' : kRelaunchToUpdate;
    final below = isRelaunching ? null : wait?.words ?? error;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: DeskHover(
        onTap: onTap,
        builder: (context, hover) => Container(
          padding: const EdgeInsets.fromLTRB(5, 6, 8, 6),
          decoration: BoxDecoration(
            color: hover && onTap != null ? d.window : null,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: MediaQuery.textScalerOf(context).scale(20),
                child: Center(
                  child: DeskIcon(
                    DeskIcons.relaunch,
                    size: 14,
                    color: onTap == null ? d.muted : d.brandText,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: DesktopType.bodyMedium.copyWith(
                        color: onTap == null ? d.muted : d.brandText,
                      ),
                    ),
                    if (below != null)
                      Text(
                        below,
                        style: DesktopType.body.copyWith(
                          color: wait == null ? d.destructiveText : d.muted,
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
