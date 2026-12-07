import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/theme/app_theme.dart';
import 'desktop_frame.dart';
import 'desktop_kit.dart';

class DeskStrip extends ConsumerWidget {
  const DeskStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final failure = deskSyncState(ref).failure;
    if (failure == null) return const SizedBox.shrink();
    return DeskNotice(
      title: failure.title,
      body: failure.explanation,
      action: 'Details',
      onAction: () => context.push('/status'),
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
  });

  final String title;
  final String body;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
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
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            DeskIcon(DeskIcons.warn, color: d.ink),
            const SizedBox(width: 10),
            Flexible(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '$title. ',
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
            if (action != null) ...[
              const SizedBox(width: 12),
              DeskHover(
                semanticsLabel: action,
                onTap: onAction,
                builder: (context, hover) => Text(
                  action!,
                  style: DesktopType.bodyStrong.copyWith(
                    color: d.brandText,
                    decoration: hover ? TextDecoration.underline : null,
                    decorationColor: d.brandText,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
