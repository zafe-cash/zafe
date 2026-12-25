import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/theme/app_theme.dart';
import 'desktop_kit.dart';

const _artWidth = 1400.0;
const _artWindow = 780.0;
const _wordsHeight = 180.0;

enum DeskSendPhase { sending, sent, failed }

class DeskSendMoment extends StatelessWidget {
  const DeskSendMoment({
    super.key,
    required this.phase,
    required this.title,
    required this.body,
    this.actions = const [],
  });

  final DeskSendPhase phase;
  final String title;
  final String body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final dark = context.appTheme == AppThemeData.dark;
    return Material(
      color: d.window,
      child: Stack(
        children: [
          Positioned.fill(
            child: ExcludeSemantics(
              child: LayoutBuilder(
                builder: (context, box) {
                  final width = math.max(
                    box.maxWidth,
                    _artWidth * box.maxHeight / _artWindow,
                  );
                  final words = math.max(
                    0.3,
                    1 -
                        MediaQuery.textScalerOf(context).scale(_wordsHeight) /
                            box.maxHeight,
                  );
                  return Opacity(
                    opacity: phase == DeskSendPhase.failed ? 0.35 : 1,
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (rect) => LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0, words - 0.14, words],
                        colors: const [
                          Color(0xFF000000),
                          Color(0xFF000000),
                          Color(0x00000000),
                        ],
                      ).createShader(rect),
                      child: OverflowBox(
                        alignment: Alignment.topCenter,
                        maxWidth: width,
                        maxHeight: double.infinity,
                        child: Transform.translate(
                          offset: Offset(0, -0.12 * width),
                          child: SvgPicture.asset(
                            'assets/illustrations/sent_slot_${dark ? 'dark' : 'light'}.svg',
                            width: width,
                            fit: BoxFit.fitWidth,
                            alignment: Alignment.topCenter,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 64,
            child: Semantics(
              liveRegion: true,
              child: Column(
                children: [
                  if (phase == DeskSendPhase.sending)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: d.brandText,
                        ),
                      ),
                    ),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: DesktopType.wordsTitle.copyWith(color: d.ink),
                  ),
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Text(
                      body,
                      textAlign: TextAlign.center,
                      style: DesktopType.body.copyWith(
                        color: phase == DeskSendPhase.failed
                            ? d.destructiveText
                            : d.muted,
                      ),
                    ),
                  ),
                  if (actions.isNotEmpty) ...[
                    const SizedBox(height: 22),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 10,
                      runSpacing: 10,
                      children: actions,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
