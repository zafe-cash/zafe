import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../features/relay_move/move_link.dart';
import 'desk_group.dart';
import 'desk_scene.dart' show deskHasLargeText;
import 'desktop_kit.dart';

class DeskMoveLink extends StatelessWidget {
  const DeskMoveLink({super.key, required this.link, required this.note});

  final String link;
  final String note;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final shared = sharedMoveLink(link);
    final qr = DeskQrCard(
      data: shared,
      size: 200,
      semanticsLabel: 'QR code of the move link',
    );
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Move link', style: DesktopType.bodyStrong.copyWith(color: d.ink)),
        const SizedBox(height: 6),
        Text(note, style: DesktopType.body.copyWith(color: d.inkSecondary)),
        const SizedBox(height: 6),
        Text(
          'They open it, or scan it in Zafe: Settings, Server, I have a move '
          'link.',
          style: DesktopType.body.copyWith(color: d.muted),
        ),
        const SizedBox(height: 16),
        DeskCopyButton(label: 'Copy link', text: () => shared),
      ],
    );
    return DeskCard(
      padding: const EdgeInsets.all(20),
      child: deskHasLargeText(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [qr, const SizedBox(height: 18), words],
            )
          : Row(
              children: [
                qr,
                const SizedBox(width: 24),
                Expanded(child: words),
              ],
            ),
    );
  }
}

class DeskVaultMoved extends StatelessWidget {
  const DeskVaultMoved({
    super.key,
    required this.name,
    required this.host,
    required this.link,
  });

  final String name;
  final String host;
  final String link;

  @override
  Widget build(BuildContext context) => DeskColumnPage(
    title: '$name moved to $host',
    children: [
      DeskMoveLink(
        link: link,
        note: 'Send it to any signer who hasn\'t moved yet.',
      ),
      const SizedBox(height: 22),
      Align(
        alignment: Alignment.centerLeft,
        child: DeskButton(
          label: 'Done',
          kind: DeskButtonKind.secondary,
          onPressed: () =>
              context.canPop() ? context.pop() : context.go('/home'),
        ),
      ),
    ],
  );
}

class DeskMoveStop extends StatelessWidget {
  const DeskMoveStop({
    super.key,
    required this.title,
    required this.action,
    required this.onAction,
  });

  final String title;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => DeskColumnPage(
    title: 'Move link',
    sub: title,
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: DeskButton(
          label: action,
          kind: DeskButtonKind.secondary,
          onPressed: onAction,
        ),
      ),
    ],
  );
}
