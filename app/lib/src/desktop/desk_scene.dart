import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import 'desk_onboarding.dart' show DeskRasterArt;
import 'desktop_kit.dart';

const kDeskColumn = 580.0;
const kDeskShort = 640.0;

bool deskIsShort(BuildContext context) =>
    MediaQuery.sizeOf(context).height < kDeskShort;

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
    this.artSize = const Size(1080, 560),
    this.artShare = 0.5,
    this.alignment = Alignment.center,
    this.maxWidth = 720,
  });

  final String art;
  final Widget child;
  final Size artSize;
  final double artShare;
  final Alignment alignment;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final dark = context.appTheme == AppThemeData.dark;
    return LayoutBuilder(
      builder: (context, box) {
        final artHeight = box.maxHeight * artShare;
        return Stack(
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
                    stops: [0, 0.6, 1],
                    colors: [
                      Color(0xFF000000),
                      Color(0xFF000000),
                      Color(0x00000000),
                    ],
                  ).createShader(rect),
                  child: DeskRasterArt(
                    asset:
                        'assets/illustrations/${art}_${dark ? 'dark' : 'light'}.svg',
                    size: artSize,
                    alignment: alignment,
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(40, artHeight, 40, 28),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: maxWidth),
                        child: child,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
