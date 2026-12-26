import 'package:material_ui/material_ui.dart';

const _gradientSpan = 96.0;

void paintGradient(
  Canvas canvas,
  Rect rect,
  Gradient gradient, {
  BorderRadius borderRadius = BorderRadius.zero,
}) {
  if (rect.isEmpty) return;
  final scale = rect.longestSide / _gradientSpan;
  final box = Offset.zero & rect.size / scale;
  final paint = Paint()..shader = gradient.createShader(box);
  canvas
    ..save()
    ..translate(rect.left, rect.top)
    ..scale(scale);
  if (borderRadius == BorderRadius.zero) {
    canvas.drawRect(box, paint);
  } else {
    canvas.drawRRect((borderRadius / scale).toRRect(box), paint);
  }
  canvas.restore();
}

class GradientFill extends Decoration {
  const GradientFill(this.gradient, {this.borderRadius = BorderRadius.zero});

  final Gradient gradient;
  final BorderRadius borderRadius;

  @override
  Path getClipPath(Rect rect, TextDirection textDirection) =>
      Path()..addRRect(borderRadius.toRRect(rect));

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _GradientFillPainter(this);

  @override
  bool operator ==(Object other) =>
      other is GradientFill &&
      other.gradient == gradient &&
      other.borderRadius == borderRadius;

  @override
  int get hashCode => Object.hash(gradient, borderRadius);
}

class _GradientFillPainter extends BoxPainter {
  _GradientFillPainter(this.fill);

  final GradientFill fill;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) =>
      paintGradient(
        canvas,
        offset & configuration.size!,
        fill.gradient,
        borderRadius: fill.borderRadius,
      );
}
