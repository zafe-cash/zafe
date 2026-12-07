import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/theme/app_theme.dart';
import 'desktop_kit.dart';

enum DeskSendPhase { sending, sent, failed }

class DeskSendMoment extends StatelessWidget {
  const DeskSendMoment({
    super.key,
    required this.phase,
    required this.title,
    required this.body,
    this.amount,
    this.actions = const [],
  });

  final DeskSendPhase phase;
  final String title;
  final String body;
  final String? amount;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final dark = context.appTheme == AppThemeData.dark;
    final titleColor = switch (phase) {
      DeskSendPhase.sent => d.okText,
      DeskSendPhase.failed => d.destructiveText,
      DeskSendPhase.sending => d.muted,
    };
    return Material(
      color: d.window,
      child: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0, -0.2),
                  radius: 0.75,
                  colors: [Color.lerp(d.window, d.goldGlow, 0.26)!, d.window],
                  stops: const [0, 0.72],
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: ExcludeSemantics(
              child: LayoutBuilder(
                builder: (context, box) => ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (rect) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0, 0.55, 0.8],
                    colors: [
                      Color(0xFF000000),
                      Color(0xFF000000),
                      Color(0x00000000),
                    ],
                  ).createShader(rect),
                  child: OverflowBox(
                    alignment: Alignment.topCenter,
                    maxWidth: 1400,
                    maxHeight: double.infinity,
                    child: Transform.translate(
                      offset: const Offset(0, -150),
                      child: SvgPicture.asset(
                        'assets/illustrations/sent_slot_${dark ? 'dark' : 'light'}.svg',
                        width: 1400,
                        fit: BoxFit.fitWidth,
                        alignment: Alignment.topCenter,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 90,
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
                    style: DesktopType.bodyStrong.copyWith(color: titleColor),
                  ),
                  if (amount != null) ...[
                    const SizedBox(height: 10),
                    Zec(
                      amount: amount!,
                      style: DesktopType.sentAmount,
                      tickerStyle: DesktopType.sentTicker,
                    ),
                  ],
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
