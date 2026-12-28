import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../core/widgets/mobile/zafe_detail.dart' show SignerTile;
import '../features/home/home_parts.dart' show noActivityLine;
import 'desktop_kit.dart';

class DeskEmpty extends ConsumerWidget {
  const DeskEmpty({
    super.key,
    required this.loading,
    required this.failed,
    required this.funded,
  });

  final bool loading;
  final bool failed;
  final bool funded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = context.desk;
    final dark = context.appTheme == AppThemeData.dark;
    if (loading) {
      return DeskCard(
        padding: const EdgeInsets.all(28),
        child: Center(
          child: Text(
            failed
                ? 'Couldn\'t load activity. Try again in a moment.'
                : 'Loading activity...',
            style: DesktopType.body.copyWith(
              color: failed ? d.destructiveText : d.muted,
            ),
          ),
        ),
      );
    }
    return DeskCard(
      padding: const EdgeInsets.all(28),
      child: Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
              height: 170,
              child: AspectRatio(
                aspectRatio: 1080 / 440,
                child: SvgPicture.asset(
                  'assets/illustrations/empty_ledger_${dark ? 'dark' : 'light'}.svg',
                  fit: BoxFit.cover,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'No activity yet',
            style: DesktopType.section.copyWith(color: d.ink),
          ),
          if (noActivityLine(ref, funded: funded) case final line?) ...[
            const SizedBox(height: 4),
            Text(
              line,
              textAlign: TextAlign.center,
              style: DesktopType.body.copyWith(color: d.muted),
            ),
          ],
          if (!funded) ...[
            const SizedBox(height: 16),
            DeskButton(
              label: 'Receive',
              kind: DeskButtonKind.secondary,
              onPressed: () => context.push('/receive'),
            ),
          ],
        ],
      ),
    );
  }
}

class DeskAsk extends StatelessWidget {
  const DeskAsk({
    super.key,
    this.tileKey,
    required this.who,
    this.amount,
    this.memo,
    this.meta,
    this.progress,
    this.action,
    this.onAction,
    this.secondary,
    this.onSecondary,
    this.onTap,
    this.error,
    this.busy = false,
    this.blocked,
    this.asyncAction,
    this.aside,
  });

  final String? aside;

  final (String, Future<void> Function())? asyncAction;

  final String? tileKey;
  final String who;
  final String? amount;
  final String? memo;
  final String? meta;
  final Widget? progress;
  final String? action;
  final VoidCallback? onAction;
  final String? secondary;
  final VoidCallback? onSecondary;
  final VoidCallback? onTap;
  final String? error;
  final bool busy;
  final String? blocked;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final problem = error ?? blocked;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (tileKey != null) ...[
              SignerTile(keyHex: tileKey!, size: 28),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Text(
                who,
                style: DesktopType.body.copyWith(
                  color: amount == null ? d.ink : d.muted,
                ),
              ),
            ),
          ],
        ),
        if (amount != null) ...[
          const SizedBox(height: 10),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Zec(
              amount: amount!,
              style: DesktopType.askAmount,
              tickerStyle: DesktopType.askTicker,
            ),
          ),
          const SizedBox(height: 6),
        ],
        if (memo != null && memo!.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: amount == null ? 8 : 0),
            child: Text(
              memo!,
              style: DesktopType.body.copyWith(color: d.inkSecondary),
            ),
          ),
        if (meta != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              meta!,
              style: DesktopType.body.copyWith(color: d.muted),
            ),
          ),
      ],
    );
    final side = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        ?progress,
        if (progress != null) const SizedBox(height: 10),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: 10,
          children: [
            if (secondary != null)
              DeskButton(
                label: secondary!,
                kind: DeskButtonKind.ghost,
                onPressed: onSecondary,
              ),
            if (action != null)
              DeskButton(
                label: action!,
                busy: busy,
                onPressed: blocked != null ? null : onAction,
              ),
            if (asyncAction case (final label, final run))
              DeskActionButton(label: label, onPressed: run),
            if (aside != null)
              Text(
                aside!,
                textAlign: TextAlign.end,
                style: DesktopType.bodyMedium.copyWith(color: d.muted),
              ),
          ],
        ),
        if (problem != null) ...[
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DeskIcon(DeskIcons.warn, size: 14, color: d.destructiveText),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    problem,
                    style: DesktopType.body.copyWith(color: d.destructiveText),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: LayoutBuilder(
        builder: (context, box) {
          final roomy =
              box.maxWidth >= 560 * MediaQuery.textScalerOf(context).scale(1);
          return DeskHover(
            semanticsLabel: [who, ?amount, ?memo].join(', '),
            onTap: onTap,
            builder: (context, hover) => AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              decoration: BoxDecoration(
                color: d.surface,
                borderRadius: BorderRadius.circular(20),
                boxShadow: hover ? deskRaisedShadow(d) : deskCardShadow(d),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 22, 24, 22),
                    child: roomy
                        ? Row(
                            children: [
                              Expanded(child: text),
                              const SizedBox(width: 20),
                              side,
                            ],
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              text,
                              const SizedBox(height: 16),
                              Align(
                                alignment: Alignment.centerRight,
                                child: side,
                              ),
                            ],
                          ),
                  ),
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: 4,
                    child: ColoredBox(color: d.goldGlow),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
