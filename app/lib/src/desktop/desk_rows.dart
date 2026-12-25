import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../core/widgets/mobile/zafe_detail.dart' show SignerTile;
import 'desk_dial.dart';
import 'desk_scene.dart' show deskIsShort;
import 'desktop_kit.dart';

class DeskNextCard extends StatelessWidget {
  const DeskNextCard({
    super.key,
    required this.title,
    this.amount,
    this.lines = const [],
    this.tileKey,
    this.icon = DeskIcons.clock,
    this.tone = DeskTone.calm,
    this.share,
    this.asks = false,
    this.onOpen,
    this.actions = const [],
    this.error,
  });

  final String title;
  final String? amount;
  final List<String> lines;
  final String? tileKey;
  final String icon;
  final DeskTone tone;
  final double? share;
  final bool asks;
  final VoidCallback? onOpen;
  final List<Widget> actions;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final short = deskIsShort(context);
    final share = this.share;
    final amount = this.amount;
    final leadsWithAmount = asks && amount != null;
    final zec = amount == null
        ? null
        : FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Zec(
              amount: amount,
              style: leadsWithAmount
                  ? DesktopType.askAmount
                  : DesktopType.rowAmount,
              tickerStyle: leadsWithAmount
                  ? DesktopType.askTicker
                  : DesktopType.rowTicker,
            ),
          );
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: leadsWithAmount
                ? DesktopType.bodyMedium.copyWith(color: d.inkSecondary)
                : DesktopType.dialogTitle.copyWith(color: d.ink),
          ),
        ),
        if (zec != null) ...[
          SizedBox(height: leadsWithAmount ? (short ? 6 : 10) : 4),
          zec,
          if (leadsWithAmount) SizedBox(height: short ? 2 : 6),
        ],
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              line,
              style: DesktopType.body.copyWith(color: d.inkSecondary),
            ),
          ),
        if (error case final problem?)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Semantics(
              liveRegion: true,
              child: Text(
                problem,
                style: DesktopType.body.copyWith(color: d.destructiveText),
              ),
            ),
          ),
      ],
    );
    final lead = share != null
        ? DeskDial(size: short ? 72 : 84, share: share)
        : tileKey != null
        ? SignerTile(keyHex: tileKey!, size: 40)
        : DeskIconSeat(icon, tone: tone);
    final open = onOpen;
    final beside =
        actions.length == 1 && MediaQuery.textScalerOf(context).scale(10) <= 13;
    return DeskHover(
      semanticsLabel: open == null
          ? null
          : [title, ?amount, ...lines].join('. '),
      onTap: open,
      focusable: actions.isEmpty || !asks,
      radius: 22,
      builder: (context, hover) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          color: d.surface,
          borderRadius: BorderRadius.circular(22),
          boxShadow: hover ? deskRaisedShadow(d) : deskCardShadow(d),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                24,
                short ? 16 : 22,
                20,
                short ? 16 : 20,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment:
                        share == null && !beside && actions.isNotEmpty
                        ? CrossAxisAlignment.start
                        : CrossAxisAlignment.center,
                    children: [
                      lead,
                      const SizedBox(width: 16),
                      Expanded(child: words),
                      if (beside) ...[
                        const SizedBox(width: 16),
                        actions.single,
                      ] else if (open != null) ...[
                        const SizedBox(width: 12),
                        DeskIcon(
                          DeskIcons.forward,
                          color: hover ? d.ink : d.muted,
                        ),
                      ],
                    ],
                  ),
                  if (actions.isNotEmpty && !beside) ...[
                    SizedBox(height: short ? 10 : 16),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 10,
                        runSpacing: 8,
                        children: actions,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (asks)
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
  }
}

class DeskNextRow extends StatelessWidget {
  const DeskNextRow({
    super.key,
    required this.title,
    this.amount,
    this.detail,
    this.icon,
    this.asks = false,
    this.onOpen,
    this.action,
    this.onAction,
  });

  final String title;
  final String? amount;
  final String? detail;
  final String? icon;
  final bool asks;
  final VoidCallback? onOpen;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final h = context.desk.hero;
    final icon = this.icon;
    final short = deskIsShort(context);
    return Padding(
      padding: EdgeInsets.only(top: short ? 4 : 6),
      child: DeskHover(
        semanticsLabel: [title, ?amount, ?detail].join(', '),
        onTap: onOpen,
        radius: 12,
        ring: h.text,
        builder: (context, hover) => Container(
          constraints: BoxConstraints(minHeight: short ? 40 : 42),
          padding: EdgeInsets.fromLTRB(14, short ? 4 : 6, 12, short ? 4 : 6),
          decoration: BoxDecoration(
            color: Color.alphaBlend(
              hover && onOpen != null ? h.chipLine : h.chip,
              h.start.withValues(alpha: 0.86),
            ),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              if (asks)
                Container(
                  width: 8,
                  height: 8,
                  margin: const EdgeInsets.fromLTRB(4, 0, 15, 0),
                  decoration: BoxDecoration(
                    color: h.ticker,
                    shape: BoxShape.circle,
                  ),
                )
              else if (icon != null) ...[
                DeskIcon(icon, size: 16, color: h.signersText),
                const SizedBox(width: 11),
              ],
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: title,
                        style: DesktopType.bodyMedium.copyWith(color: h.text),
                      ),
                      if (amount != null)
                        TextSpan(
                          text: ' · $amount',
                          style: DesktopType.bodyMedium.copyWith(color: h.text),
                        ),
                      if (detail != null)
                        TextSpan(
                          text: ' · $detail',
                          style: DesktopType.body.copyWith(
                            color: h.signersText,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (action != null) ...[
                const SizedBox(width: 10),
                DeskTextAction(
                  label: action!,
                  semanticsLabel: '$action, $title',
                  color: h.text,
                  ring: h.text,
                  onTap: onAction,
                ),
              ],
              if (onOpen != null) ...[
                const SizedBox(width: 10),
                DeskIcon(DeskIcons.forward, size: 16, color: h.signersText),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class DeskTextAction extends StatelessWidget {
  const DeskTextAction({
    super.key,
    required this.label,
    required this.onTap,
    this.semanticsLabel,
    this.color,
    this.ring,
  });

  final String label;
  final VoidCallback? onTap;
  final String? semanticsLabel;
  final Color? color;
  final Color? ring;

  @override
  Widget build(BuildContext context) {
    final ink = color ?? context.desk.brandText;
    return DeskHover(
      semanticsLabel: semanticsLabel ?? label,
      onTap: onTap,
      ring: ring,
      radius: 6,
      builder: (context, hover) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Text(
          label,
          style: DesktopType.bodyMedium.copyWith(
            color: ink,
            decoration: hover ? TextDecoration.none : TextDecoration.underline,
            decorationColor: ink.withValues(alpha: 0.5),
          ),
        ),
      ),
    );
  }
}
