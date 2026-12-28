import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/widgets/app_icon.dart';
import 'desktop_kit.dart';

class DeskDial extends StatelessWidget {
  const DeskDial({
    super.key,
    required this.size,
    required this.share,
    this.over = false,
  });

  final double size;
  final double share;
  final bool over;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size.square(size),
        painter: _DialPainter(
          share: share.clamp(0.0, 1.0),
          lit: over ? d.muted : d.brandText,
          track: d.line,
          bead: over ? d.muted : d.goldGlow,
          face: d.surface,
        ),
      ),
    );
  }
}

class _DialPainter extends CustomPainter {
  const _DialPainter({
    required this.share,
    required this.lit,
    required this.track,
    required this.bead,
    required this.face,
  });

  final double share;
  final Color lit;
  final Color track;
  final Color bead;
  final Color face;

  static const _ticks = 60;
  static const _top = -math.pi / 2;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width;
    final stroke = width * 0.055;
    final centre = size.center(Offset.zero);
    final radius = width * 0.36;
    final ring = Rect.fromCircle(center: centre, radius: radius);
    Offset at(double angle, double r) =>
        centre + Offset(math.cos(angle), math.sin(angle)) * r;
    for (var i = 0; i < _ticks; i++) {
      final angle = _top + i * math.pi * 2 / _ticks;
      final long = i % 5 == 0;
      canvas.drawLine(
        at(angle, radius + stroke * 1.4),
        at(angle, radius + stroke * 1.4 + width * (long ? 0.05 : 0.03)),
        Paint()
          ..strokeCap = StrokeCap.round
          ..strokeWidth = long ? 1.6 : 1
          ..color = i / _ticks <= share ? lit.withValues(alpha: 0.7) : track,
      );
    }
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = stroke;
    canvas
      ..drawArc(ring, 0, math.pi * 2, false, line..color = track)
      ..drawArc(ring, _top, math.pi * 2 * share, false, line..color = lit);
    final head = at(_top + math.pi * 2 * share, radius);
    canvas
      ..drawCircle(head, stroke * 1.45, Paint()..color = face)
      ..drawCircle(head, stroke * 0.95, Paint()..color = bead);
  }

  @override
  bool shouldRepaint(_DialPainter old) =>
      old.share != share ||
      old.lit != lit ||
      old.track != track ||
      old.bead != bead ||
      old.face != face;
}

const kDeskTurn = '<path d="M20 12a8 8 0 1 1-2.4-5.7"/><path d="M20 3v5h-5"/>';
const kDeskLimit =
    '<path d="M4 17a8 8 0 1 1 16 0"/><path d="M12 17l4-5"/><path d="M4 20h16"/>';

String deskIconFor(String icon) => switch (icon) {
  AppIcons.check || AppIcons.checkCircle => DeskIcons.check,
  AppIcons.cross || AppIcons.cancel => DeskIcons.cross,
  AppIcons.user || AppIcons.users => DeskIcons.signers,
  AppIcons.lock => DeskIcons.lock,
  AppIcons.plane => DeskIcons.sent,
  AppIcons.arrowDownCircle => DeskIcons.received,
  AppIcons.renew => kDeskTurn,
  AppIcons.warning || AppIcons.warningCircle => DeskIcons.warn,
  AppIcons.shieldKeyhole || AppIcons.wallet => DeskIcons.shieldCheck,
  AppIcons.globe => DeskIcons.server,
  _ => DeskIcons.clock,
};

enum DeskTone { calm, warn, danger }

class DeskIconSeat extends StatelessWidget {
  const DeskIconSeat(
    this.icon, {
    super.key,
    this.size = 40,
    this.tone = DeskTone.calm,
  });

  final String icon;
  final double size;
  final DeskTone tone;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final ink = switch (tone) {
      DeskTone.calm => d.brandText,
      DeskTone.warn => d.goldText,
      DeskTone.danger => d.destructiveText,
    };
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Color.lerp(d.surface, ink, 0.12),
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      alignment: Alignment.center,
      child: DeskIcon(icon, color: ink, size: size * 0.46),
    );
  }
}
