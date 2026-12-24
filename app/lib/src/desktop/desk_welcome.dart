import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import '../core/security/desktop_secrets.dart' show thisDevice;
import '../core/theme/app_theme.dart';
import '../features/home/home_screen.dart' show AppNoticeCards;
import '../features/old_vault/old_vault_notice.dart' show kNewVaults;
import '../features/old_vault/old_vault_words.dart';
import '../features/onboarding/welcome_art.dart' show WelcomeArt;
import 'desktop_dialog.dart';
import 'desk_machine_gate.dart';
import 'desktop_kit.dart';
import 'keeper.dart';

final _doorClicks = ValueNotifier<int>(0);

class DeskWelcomeScene extends StatelessWidget {
  const DeskWelcomeScene({super.key, required this.panel, this.corner});

  final Widget panel;
  final Widget? corner;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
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
                width: 1.32 * h * 1080 / 1240,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ExcludeSemantics(
                      child: WelcomeArt(replay: _doorClicks, raster: true),
                    ),
                    Align(
                      alignment: const Alignment(0, 560 / 1240 * 2 - 1),
                      child: FractionallySizedBox(
                        widthFactor: 790 / 1080,
                        heightFactor: 790 / 1240,
                        child: ExcludeSemantics(
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onTap: () => _doorClicks.value++,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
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
                        child: panel,
                      ),
                    ),
                  ),
                ),
              ),
              if (corner case final corner?)
                Positioned(top: 14, right: 14, child: corner),
            ],
          );
        },
      ),
    );
  }
}

class DeskWelcomeTitle extends StatelessWidget {
  const DeskWelcomeTitle({super.key});

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            'A vault your\nwhole team holds.',
            style: DesktopType.welcomeTitle.copyWith(color: d.ink),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'A shielded multisig for Zcash.',
          style: DesktopType.lede.copyWith(color: d.muted),
        ),
      ],
    );
  }
}

class DeskWelcome extends StatelessWidget {
  const DeskWelcome({super.key, required this.adding, required this.onCancel});

  final bool adding;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    _warmNextArt(context);
    final d = context.desk;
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
    return DeskWelcomeScene(
      panel: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ZafeLogoTile(size: 52, radius: 15, mark: 40, glow: true),
          const SizedBox(height: 22),
          const DeskWelcomeTitle(),
          const SizedBox(height: 26),
          for (final (icon, title, body)
              in kNewVaults
                  ? facts
                  : const [(DeskIcons.warn, kNewVaultsTitle, kNewVaultsWhy)])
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
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: DesktopType.bodyStrong.copyWith(color: d.ink),
                        ),
                        Text(
                          body,
                          style: DesktopType.body.copyWith(color: d.muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 14),
          const AppNoticeCards(),
          if (kNewVaults) ...[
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
          ],
          DeskButton(
            label: 'I\'m already in a vault',
            large: !kNewVaults,
            kind: kNewVaults ? DeskButtonKind.ghost : DeskButtonKind.primary,
            onPressed: () => deskAlreadyInAVault(context),
          ),
        ],
      ),
      corner: Row(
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
                child: DeskIcon(DeskIcons.settings, color: d.inkSecondary),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

const _nextArt = [
  'create_stones',
  'join_doorway',
  'restore_key',
  'link_window',
];

void _warmNextArt(BuildContext context) {
  final theme = context.appTheme == AppThemeData.dark ? 'dark' : 'light';
  for (final art in _nextArt) {
    unawaited(
      SvgAssetLoader(
        'assets/illustrations/${art}_$theme.svg',
      ).loadBytes(context),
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
