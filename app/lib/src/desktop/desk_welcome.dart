import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import '../core/security/desktop_secrets.dart' show thisDevice;
import '../core/theme/app_theme.dart';
import '../features/home/home_screen.dart' show AppNoticeCards;
import 'desktop_dialog.dart';
import 'desk_machine_gate.dart';
import 'desktop_kit.dart';
import 'keeper.dart';

class DeskWelcome extends StatelessWidget {
  const DeskWelcome({super.key, required this.adding, required this.onCancel});

  final bool adding;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final dark = context.appTheme == AppThemeData.dark;
    final facts = [
      (
        DeskIcons.shieldCheck,
        'Private by default',
        'Balances, payments and memos stay shielded.',
      ),
      (
        DeskIcons.signers,
        'Shared control',
        'Payments go out only when enough members sign.',
      ),
      (
        DeskIcons.key,
        'No single key',
        'Each member holds one share. The full key never exists.',
      ),
    ];
    return Material(
      color: d.window,
      child: LayoutBuilder(
        builder: (context, box) {
          final h = box.maxHeight;
          final narrow = box.maxWidth < 1100;
          return Stack(
            children: [
              Positioned(
                left: narrow ? -300 : -170,
                top: -0.147 * h,
                height: 1.32 * h,
                child: ExcludeSemantics(
                  child: SvgPicture.asset(
                    'assets/illustrations/welcome_vault_${dark ? 'dark' : 'light'}.svg',
                    fit: BoxFit.fitHeight,
                  ),
                ),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      stops: narrow
                          ? const [0.2, 0.38, 0.45]
                          : const [0.36, 0.51, 0.58],
                      colors: [
                        d.window.withValues(alpha: 0),
                        d.window.withValues(alpha: 0.9),
                        d.window,
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                right: narrow ? 40 : 70,
                top: 0,
                bottom: 0,
                width: 420,
                child: SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: h),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const ZafeLogoTile(
                              size: 52,
                              radius: 15,
                              mark: 40,
                              glow: true,
                            ),
                            const SizedBox(height: 22),
                            Semantics(
                              header: true,
                              child: Text(
                                'A vault your\nwhole team holds.',
                                style: DesktopType.welcomeTitle.copyWith(
                                  color: d.ink,
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              'A shielded multisig for Zcash.',
                              style: DesktopType.lede.copyWith(color: d.muted),
                            ),
                            const SizedBox(height: 26),
                            for (final (icon, title, body) in facts)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 16),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      width: 34,
                                      height: 34,
                                      decoration: BoxDecoration(
                                        color: d.surface,
                                        borderRadius: BorderRadius.circular(10),
                                        boxShadow: deskCardShadow(d),
                                      ),
                                      alignment: Alignment.center,
                                      child: DeskIcon(icon, color: d.brandText),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            title,
                                            style: DesktopType.bodyStrong
                                                .copyWith(color: d.ink),
                                          ),
                                          Text(
                                            body,
                                            style: DesktopType.body.copyWith(
                                              color: d.muted,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            const SizedBox(height: 14),
                            const AppNoticeCards(),
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                DeskButton(
                                  label: 'Create a vault',
                                  large: true,
                                  onPressed: () => _gated(context, '/create'),
                                ),
                                DeskButton(
                                  label: 'Join with an invite',
                                  large: true,
                                  kind: DeskButtonKind.secondary,
                                  onPressed: () => _gated(context, '/join'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            DeskButton(
                              label: 'I\'m already in a vault',
                              kind: DeskButtonKind.ghost,
                              onPressed: () => deskAlreadyInAVault(context),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 14,
                right: 14,
                child: Row(
                  children: [
                    if (adding) ...[
                      DeskButton(
                        label: 'Cancel adding a vault',
                        kind: DeskButtonKind.ghost,
                        onPressed: onCancel,
                      ),
                      const SizedBox(width: 6),
                    ],
                    Tooltip(
                      message: 'Zcash server',
                      child: DeskHover(
                        semanticsLabel: 'Zcash server',
                        onTap: () => context.push('/zcash-server'),
                        builder: (context, hover) => Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: hover ? d.surface : null,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          alignment: Alignment.center,
                          child: DeskIcon(
                            DeskIcons.settings,
                            color: d.inkSecondary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

Future<void> _gated(BuildContext context, String route) async {
  if (await seatAllowedHere(context) && context.mounted) {
    unawaited(context.push(route));
  }
}

Future<void> deskAlreadyInAVault(BuildContext context) async {
  if (!await seatAllowedHere(context) || !context.mounted) return;
  final dark = context.appTheme == AppThemeData.dark;
  final route = await showDeskDialog<String>(
    context,
    builder: (dialog) {
      void go(String r) => Navigator.of(dialog).pop(r);
      return DeskDialog(
        title: 'Do you have your backup?',
        body:
            'Restore it here with its 12 words. Without one, your co-signers can '
            'move your seat to $thisDevice.',
        art: SvgPicture.asset(
          'assets/illustrations/restore_key_${dark ? 'dark' : 'light'}.svg',
          fit: BoxFit.cover,
          alignment: const Alignment(0, 0.12),
        ),
        onEscape: () => Navigator.of(dialog).pop(),
        onEnter: () => go('/restore'),
        actions: [
          DeskButton(
            label: 'Link to my phone',
            kind: DeskButtonKind.ghost,
            onPressed: () => go('/link'),
          ),
          DeskButton(
            label: 'No, ask my co-signers',
            kind: DeskButtonKind.secondary,
            onPressed: () => go('/recover'),
          ),
          DeskButton(
            label: 'Yes, restore it',
            keycap: 'Enter',
            onPressed: () => go('/restore'),
          ),
        ],
      );
    },
  );
  if (route != null && context.mounted) context.push(route);
}
