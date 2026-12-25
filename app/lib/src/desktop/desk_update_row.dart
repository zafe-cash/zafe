import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_typography.dart';
import '../services/desktop_update.dart';
import 'desk_update_line.dart';
import 'desktop_kit.dart';

class DeskUpdateRow extends ConsumerWidget {
  const DeskUpdateRow({super.key, required this.version});

  final String version;

  void _act(BuildContext context, WidgetRef ref, UpdateAct act) {
    final updates = ref.read(desktopUpdateProvider.notifier);
    unawaited(switch (act) {
      UpdateAct.check => updates.check(byHand: true),
      UpdateAct.relaunch => relaunchToUpdate(context, ref),
      UpdateAct.download => updates.openDownload(),
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = ref.watch(desktopUpdateProvider);
    final shows = update.checksUpdates || update.isReady;
    return RelaunchWaitBuilder(
      builder: (context, wait) {
        final words = shows ? updateWords(update) : null;
        final waits = words?.act == UpdateAct.relaunch ? wait : null;
        final status = [
          ?words?.status,
          ?waits?.words,
          if (update.isReady && waits == null) ?update.relaunchError,
        ].join('. ');
        final label = update.isRelaunching ? 'Relaunching...' : words?.label;
        return _Row(
          version: version,
          status: status.isEmpty ? null : status,
          action: label,
          onAction: words == null || waits != null || update.isRelaunching
              ? null
              : () => _act(context, ref, words.act),
        );
      },
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.version,
    required this.status,
    required this.action,
    required this.onAction,
  });

  final String version;
  final String? status;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final act = action;
    return Container(
      constraints: const BoxConstraints(minHeight: 44),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Zafe $version',
                  style: DesktopType.body.copyWith(color: d.ink),
                ),
                if (status != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      status!,
                      style: DesktopType.body.copyWith(color: d.muted),
                    ),
                  ),
              ],
            ),
          ),
          if (act != null) ...[
            const SizedBox(width: 16),
            DeskHover(
              onTap: onAction,
              builder: (context, hover) => Text(
                act,
                style: DesktopType.bodyMedium.copyWith(
                  color: onAction == null ? d.muted : d.brandText,
                  decoration: hover && onAction != null
                      ? TextDecoration.underline
                      : null,
                  decorationColor: d.brandText,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
