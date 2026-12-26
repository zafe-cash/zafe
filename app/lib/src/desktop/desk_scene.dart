import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import 'desk_onboarding.dart' show DeskMutedArt, DeskRasterArt;
import 'desktop_kit.dart';
import 'desktop_page.dart' show DeskPageNote;

const kDeskColumn = 580.0;
const kDeskShort = 640.0;

bool deskIsShort(BuildContext context) =>
    MediaQuery.sizeOf(context).height < kDeskShort;

bool deskHasLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(10) > 13;

class DeskVaultScene extends StatelessWidget {
  const DeskVaultScene({super.key, required this.child, this.top, this.foot});

  final Widget child;
  final Widget? top;
  final Widget? foot;

  @override
  Widget build(BuildContext context) {
    final h = context.desk.hero;
    final short = deskIsShort(context);
    return ColoredBox(
      color: context.desk.window,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(0, 10, 10, 10),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              stops: const [0, 0.55, 1],
              colors: [h.start, h.middle, h.end],
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              const Positioned.fill(child: _VaultDoor()),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      stops: const [0.42, 0.66, 0.92],
                      colors: [
                        h.start,
                        h.start.withValues(alpha: 0.5),
                        h.start.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: LayoutBuilder(
                  builder: (context, box) => SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: box.maxHeight),
                      child: Padding(
                        padding: short
                            ? const EdgeInsets.fromLTRB(32, 16, 24, 18)
                            : const EdgeInsets.fromLTRB(48, 42, 32, 32),
                        child: FocusTraversalGroup(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: EdgeInsets.only(
                                  bottom: top == null ? 0 : (short ? 12 : 24),
                                ),
                                child: top,
                              ),
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: kDeskColumn,
                                ),
                                child: child,
                              ),
                              const SizedBox.shrink(),
                              Padding(
                                padding: EdgeInsets.only(
                                  top: foot == null ? 0 : (short ? 12 : 24),
                                ),
                                child: foot,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VaultDoor extends StatelessWidget {
  const _VaultDoor();

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: IgnorePointer(
      child: LayoutBuilder(
        builder: (context, box) {
          final door = box.maxHeight * 1.12;
          return Stack(
            children: [
              Positioned(
                right: -door * 0.34,
                top: -door * 0.1,
                width: door,
                height: door * 1.15,
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (rect) => const RadialGradient(
                    center: Alignment(0.2, 0.04),
                    radius: 0.62,
                    colors: [
                      Color(0xFF000000),
                      Color(0xFF000000),
                      Color(0x00000000),
                    ],
                    stops: [0, 0.69, 1],
                  ).createShader(rect),
                  child: const DeskRasterArt(
                    asset: 'assets/illustrations/welcome_vault_dark.svg',
                    size: Size(1080, 1240),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}

class DeskArtScene extends StatelessWidget {
  const DeskArtScene({
    super.key,
    required this.art,
    required this.child,
    this.alignment = Alignment.center,
    this.maxWidth = 720,
    this.muted = false,
    this.dense = false,
    this.crumb = true,
    this.bottom = 32,
    this.corner,
  });

  static const _overlap = 30.0;

  final String art;
  final Widget child;
  final Alignment alignment;
  final double maxWidth;
  final bool muted;
  final bool dense;
  final bool crumb;
  final double bottom;
  final Widget? corner;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final dark = context.appTheme == AppThemeData.dark;
    final large = deskHasLargeText(context);
    final picture = DeskRasterArt(
      asset: 'assets/illustrations/${art}_${dark ? 'dark' : 'light'}.svg',
      size: const Size(1080, 560),
      alignment: alignment,
    );
    return LayoutBuilder(
      builder: (context, box) {
        final artHeight =
            box.maxHeight *
            switch (deskIsShort(context)) {
              true when dense || large => 0.24,
              true => 0.3,
              false when dense || large => 0.34,
              false => 0.44,
            };
        final page = SingleChildScrollView(
          primary: true,
          child: Stack(
            children: [
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: artHeight,
                child: ExcludeSemantics(
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (rect) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0, 0.58, 1],
                      colors: [
                        Color(0xFF000000),
                        Color(0xFF000000),
                        Color(0x00000000),
                      ],
                    ).createShader(rect),
                    child: muted ? DeskMutedArt(child: picture) : picture,
                  ),
                ),
              ),
              if (crumb)
                Positioned(
                  left: 0,
                  top: 0,
                  width: 260,
                  height: 96,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(-0.6, -0.6),
                          radius: 1.5,
                          stops: const [0, 0.45, 1],
                          colors: [
                            d.window.withValues(alpha: 0.94),
                            d.window.withValues(alpha: 0.8),
                            d.window.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  40,
                  artHeight - _overlap,
                  40,
                  bottom,
                ),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxWidth),
                    child: DeskPageNote.below(context, child),
                  ),
                ),
              ),
              if (corner case final corner?)
                Positioned(top: 24, right: 30, child: corner),
            ],
          ),
        );
        return crumb
            ? _CrumbShade(from: artHeight - _overlap - 48, child: page)
            : page;
      },
    );
  }
}

class _CrumbShade extends StatefulWidget {
  const _CrumbShade({required this.from, required this.child});

  final double from;
  final Widget child;

  @override
  State<_CrumbShade> createState() => _CrumbShadeState();
}

class _CrumbShadeState extends State<_CrumbShade> {
  bool _under = false;

  bool _onScroll(ScrollMetrics metrics) {
    final under = metrics.pixels > widget.from;
    if (under != _under) setState(() => _under = under);
    return false;
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: (n) => _onScroll(n.metrics),
          child: widget.child,
        ),
      ),
      if (_under)
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: 48,
          child: IgnorePointer(child: ColoredBox(color: context.desk.window)),
        ),
    ],
  );
}
