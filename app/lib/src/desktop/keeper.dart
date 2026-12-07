import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';

import '../core/theme/app_theme.dart';
import 'desktop_kit.dart';

const kMarkTop =
    'M22 26.66Q22 22 26.66 22L71.6 22Q78 22 78 28.4L78 56.95Q78 58.25 76.7 58.25'
    'L49.77 58.25Q48.47 58.25 49.39 57.33L73.55 33.17Q74.47 32.25 73.17 32.25'
    'L23.3 32.25Q22 32.25 22 30.95Z';
const kMarkBottom =
    'M22 43.05Q22 41.75 23.3 41.75L50.23 41.75Q51.53 41.75 50.61 42.67'
    'L26.45 66.83Q25.53 67.75 26.83 67.75L76.7 67.75Q78 67.75 78 69.05'
    'L78 73.34Q78 78 73.34 78L28.4 78Q22 78 22 71.6Z';

Path markPath(String d) {
  final path = Path();
  final number = RegExp(r'-?[0-9]*\.?[0-9]+');
  for (final m in RegExp(r'([MLQZ])([^MLQZ]*)').allMatches(d)) {
    final n = [
      for (final x in number.allMatches(m.group(2)!)) double.parse(x.group(0)!),
    ];
    switch (m.group(1)) {
      case 'M':
        path.moveTo(n[0], n[1]);
      case 'L':
        path.lineTo(n[0], n[1]);
      case 'Q':
        path.quadraticBezierTo(n[0], n[1], n[2], n[3]);
      case 'Z':
        path.close();
    }
  }
  return path;
}

final _top = markPath(kMarkTop);
final _bottom = markPath(kMarkBottom);

class ZafeMark extends StatelessWidget {
  const ZafeMark({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _MarkPainter(context.desk.logo)),
  );
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.logo);
  final AppDesktopLogoColors logo;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100, size.height / 100);
    canvas.drawPath(_top, Paint()..color = logo.top);
    canvas.drawPath(_bottom, Paint()..color = logo.bottom);
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.logo != logo;
}

class ZafeLogoTile extends StatelessWidget {
  const ZafeLogoTile({
    super.key,
    required this.size,
    required this.radius,
    required this.mark,
    this.glow = false,
  });

  final double size;
  final double radius;
  final double mark;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    final logo = context.desk.logo;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: logo.tile,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: glow
            ? [
                BoxShadow(
                  color: logo.glow,
                  offset: const Offset(0, 10),
                  blurRadius: 30,
                ),
              ]
            : null,
      ),
      alignment: Alignment.center,
      child: ZafeMark(size: mark),
    );
  }
}

enum KeeperEyes { none, closed, open, wide, squint, happy, flat, yawn }

class KeeperPose {
  const KeeperPose({
    this.eyes = KeeperEyes.none,
    this.look = Offset.zero,
    this.open = 0,
  });

  final KeeperEyes eyes;
  final Offset look;
  final double open;
}

class KeeperPainter extends CustomPainter {
  KeeperPainter({
    required this.logo,
    required this.pose,
    this.breath = 0,
    this.shadeStretch = 1,
    this.rattle,
    this.lump,
  });

  final AppDesktopLogoColors logo;
  final KeeperPose pose;
  final double breath;
  final double shadeStretch;
  final double? rattle;
  final (double, double)? lump;

  static const _eyeX = [44.0, 57.0];
  static const _eyeY = 27.1;

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width / 100, size.height / 106);
    canvas.save();
    canvas.translate((size.width - 100 * s) / 2, (size.height - 106 * s) / 2);
    canvas.scale(s);

    canvas.save();
    canvas.translate(50, 104);
    canvas.scale(shadeStretch, 1);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: 72, height: 6.4),
      Paint()..color = logo.shade,
    );
    canvas.restore();

    canvas.save();
    canvas.translate(50, 96);
    canvas.scale(1 + 0.015 * breath, 1 - 0.015 * breath);
    canvas.translate(-50, -96);

    final tile = RRect.fromLTRBR(0, 0, 100, 100, const Radius.circular(28));
    canvas.drawRRect(tile, Paint()..color = logo.tile);
    canvas.drawRRect(
      tile,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          const Offset(0, 100),
          [const Color(0x12FFFFFF), const Color(0x00FFFFFF)],
          [0, 0.45],
        ),
    );

    final open = pose.open;
    if (open > 0.06) {
      canvas.save();
      canvas.clipRRect(
        RRect.fromLTRBR(22, 22, 78, 78, const Radius.circular(6)),
      );
      canvas.drawPath(
        Path()
          ..moveTo(86, 28)
          ..lineTo(56, 58)
          ..lineTo(16, 70)
          ..lineTo(46, 40)
          ..close(),
        Paint()..color = logo.throat,
      );
      canvas.restore();
    }
    final teeth = open > 0.25;

    final lowX = rattle ?? -open * 7.5;
    if (teeth) {
      _notches(canvas, 48.4 + lowX, 44.8, 28.6 + lowX, 64.6, 1, logo.bottom);
    }
    canvas.drawPath(
      _bottom.shift(Offset(lowX, 0)),
      Paint()..color = logo.bottom,
    );
    if (lump case (final cx, final r) when r > 0) {
      canvas.drawCircle(
        Offset(cx + lowX, 72.9),
        r,
        Paint()..color = logo.glint,
      );
    }

    final upX = rattle ?? open * 7.5;
    if (teeth) {
      _notches(canvas, 71.4 + upX, 35.3, 51.6 + upX, 55.1, -1, logo.top);
    }
    canvas.drawPath(_top.shift(Offset(upX, 0)), Paint()..color = logo.top);
    _eyes(canvas, Color.lerp(logo.tile, const Color(0xFFFFFFFF), 0.03)!, upX);
    _glints(canvas, upX);

    canvas.restore();
    canvas.restore();
  }

  void _notches(
    Canvas canvas,
    double x1,
    double y1,
    double x2,
    double y2,
    double dir,
    Color color,
  ) {
    final fill = Paint()..color = color;
    final edge = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..strokeJoin = StrokeJoin.round;
    Offset at(double t) => Offset(x1 + (x2 - x1) * t, y1 + (y2 - y1) * t);
    for (var i = 0; i < 3; i++) {
      final a = at((i + 0.2) / 3), b = at((i + 0.8) / 3), m = at((i + 0.5) / 3);
      final tooth = Path()
        ..moveTo(a.dx, a.dy)
        ..lineTo(m.dx + dir * 3.8, m.dy + dir * 3.8)
        ..lineTo(b.dx, b.dy)
        ..close();
      canvas.drawPath(tooth, fill);
      canvas.drawPath(tooth, edge);
    }
  }

  void _eyes(Canvas canvas, Color hole, double shift) {
    final cut = Paint()..color = hole;
    Paint line(double w) => Paint()
      ..color = hole
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round;
    for (final x in _eyeX) {
      final cx = x + shift + pose.look.dx, cy = _eyeY + pose.look.dy;
      void pill(double l, double t, double w, double h) => canvas.drawRRect(
        RRect.fromLTRBR(
          l,
          t,
          l + w,
          t + h,
          Radius.circular(math.min(w, h) / 2),
        ),
        cut,
      );
      switch (pose.eyes) {
        case KeeperEyes.none:
          break;
        case KeeperEyes.closed:
          canvas.drawPath(
            Path()
              ..moveTo(cx - 2.8, cy + 0.6)
              ..quadraticBezierTo(cx, cy + 1.9, cx + 2.8, cy + 0.6),
            line(1.3),
          );
        case KeeperEyes.squint:
          pill(cx - 2.8, cy - 0.9, 5.6, 2.6);
        case KeeperEyes.happy:
          canvas.drawPath(
            Path()
              ..moveTo(cx - 2.8, cy + 1.4)
              ..quadraticBezierTo(cx, cy - 2.4, cx + 2.8, cy + 1.4),
            line(1.6),
          );
        case KeeperEyes.flat:
          pill(cx - 2.8, cy - 0.2, 5.6, 2.2);
        case KeeperEyes.yawn:
          canvas.drawLine(
            Offset(cx - 2.6, cy),
            Offset(cx + 2.6, cy),
            line(1.2),
          );
        case KeeperEyes.wide:
          pill(cx - 2.9, cy - 3.6, 5.8, 7.2);
        case KeeperEyes.open:
          pill(cx - 2.6, cy - 3.1, 5.2, 6.2);
      }
    }
  }

  void _glints(Canvas canvas, double shift) {
    final big = pose.eyes == KeeperEyes.wide;
    if (!big && pose.eyes != KeeperEyes.open) return;
    final lx = pose.look.dx, ly = pose.look.dy;
    for (final x in _eyeX) {
      canvas.drawCircle(
        Offset(
          x + lx - 1 + lx * 0.25,
          _eyeY + ly - (big ? 1.7 : 1.3) + ly * 0.25,
        ),
        big ? 0.95 : 0.8,
        Paint()..color = logo.glint,
      );
    }
  }

  @override
  bool shouldRepaint(KeeperPainter old) => true;
}

double keyframes(
  double t,
  List<(double, double)> frames, [
  Curve curve = Curves.linear,
]) {
  if (t <= frames.first.$1) return frames.first.$2;
  for (var i = 1; i < frames.length; i++) {
    final (a, va) = frames[i - 1];
    final (b, vb) = frames[i];
    if (t <= b) {
      final u = b == a ? 1.0 : (t - a) / (b - a);
      return va + (vb - va) * curve.transform(u);
    }
  }
  return frames.last.$2;
}

const _boltCurve = Cubic(0.5, 0, 0.2, 1.25);
const _bounce = Cubic(0.3, 1.6, 0.5, 1);
const _hop = Cubic(0.3, 1.4, 0.5, 1);

class Keeper extends StatefulWidget {
  const Keeper({super.key, this.size = 184, this.onPoke});

  final double size;
  final VoidCallback? onPoke;

  @override
  State<Keeper> createState() => KeeperState();
}

class KeeperState extends State<Keeper> with TickerProviderStateMixin {
  KeeperEyes _eyes = KeeperEyes.none;
  double _openFrom = 0;
  double _openTo = 0;
  Offset _gaze = Offset.zero;
  Offset _gazeTarget = Offset.zero;
  bool busy = false;
  bool hungry = false;
  DateTime _last = DateTime.now();
  DateTime _lastKey = DateTime.fromMillisecondsSinceEpoch(0);
  final _timers = <Timer>[];
  Timer? _shut;
  Timer? _reopen;
  final _rng = math.Random();

  late final Ticker _ticker;
  late final AnimationController _bolt = _controller(220);
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 4200),
  );
  late final AnimationController _jolt = _controller(260);
  late final AnimationController _nope = _controller(500);
  late final AnimationController _giggle = _controller(540);
  late final AnimationController _lift = _controller(700);
  late final AnimationController _lump = _controller(520);

  AnimationController _controller(int ms) => AnimationController(
    vsync: this,
    duration: Duration(milliseconds: ms),
  );

  bool get _still => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  double get _open {
    if (_still || !_bolt.isAnimating) return _openTo;
    return _openFrom +
        (_openTo - _openFrom) * _boltCurve.transform(_bolt.value);
  }

  Offset mouthGlobal() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return Offset.zero;
    final size = box.size;
    return box.localToGlobal(Offset(size.width * 0.5, size.height * 0.47));
  }

  Offset eyeGlobal() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return Offset.zero;
    final size = box.size;
    return box.localToGlobal(Offset(size.width * 0.52, size.height * 0.27));
  }

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
    _later(2200, () {
      if (_eyes == KeeperEyes.none) _put(eyes: KeeperEyes.closed);
    });
    _scheduleBlink();
    _timers.add(
      Timer.periodic(const Duration(milliseconds: 900), (_) => _idle()),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_still) {
      _breath.stop();
      _breath.value = 0;
    } else if (!_breath.isAnimating) {
      _breath.repeat();
    }
  }

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    _shut?.cancel();
    _reopen?.cancel();
    _ticker.dispose();
    for (final c in [_bolt, _breath, _jolt, _nope, _giggle, _lift, _lump]) {
      c.dispose();
    }
    super.dispose();
  }

  void _tick(Duration _) {
    final d = _gazeTarget - _gaze;
    if (d.dx.abs() + d.dy.abs() > 0.01) {
      setState(() => _gaze = _still ? _gazeTarget : _gaze + d * 0.18);
    }
  }

  void _later(int ms, VoidCallback f) {
    late final Timer t;
    t = Timer(Duration(milliseconds: ms), () {
      _timers.remove(t);
      if (mounted) f();
    });
    _timers.add(t);
  }

  void _put({KeeperEyes? eyes, double? open}) {
    if (!mounted) return;
    setState(() {
      if (eyes != null) _eyes = eyes;
      if (open != null && open != _openTo) {
        _openFrom = _open;
        _openTo = open;
        if (!_still) _bolt.forward(from: 0);
      }
    });
  }

  void _again(AnimationController c) {
    if (_still) return;
    c.forward(from: 0);
  }

  bool get _awake => _eyes == KeeperEyes.open || _eyes == KeeperEyes.wide;

  void _scheduleBlink() {
    _later(2600 + _rng.nextInt(3600), () {
      _blink();
      _scheduleBlink();
    });
  }

  void _blink() {
    if (busy || !_awake) return;
    final keep = _eyes;
    _put(eyes: KeeperEyes.closed);
    _later(110, () {
      if (_eyes == KeeperEyes.closed && !busy) _put(eyes: keep);
    });
    if (_rng.nextDouble() < 0.25) {
      _later(260, () {
        if (_eyes == keep && !busy) {
          _put(eyes: KeeperEyes.closed);
          _later(100, () {
            if (!busy) _put(eyes: keep);
          });
        }
      });
    }
  }

  void _wake() {
    if (_eyes != KeeperEyes.closed && _eyes != KeeperEyes.none) return;
    _put(eyes: KeeperEyes.squint);
    _later(90, () {
      _put(eyes: KeeperEyes.wide);
      _later(380, () {
        if (!busy && !hungry && _eyes == KeeperEyes.wide) {
          _put(eyes: KeeperEyes.open);
        }
      });
    });
  }

  void _yawn() {
    busy = true;
    _put(eyes: KeeperEyes.yawn, open: 0.55);
    _later(900, () {
      _put(open: 0, eyes: KeeperEyes.closed);
      busy = false;
    });
  }

  void _idle() {
    if (busy || hungry) return;
    final idle = DateTime.now().difference(_last).inMilliseconds;
    if (_eyes == KeeperEyes.open &&
        idle > 4500 &&
        idle < 9000 &&
        _rng.nextDouble() < 0.35) {
      _gazeTarget = Offset(
        (_rng.nextBool() ? -1 : 1) * 1.8,
        (_rng.nextDouble() - 0.5) * 0.8,
      );
      _later(700, () => _gazeTarget = Offset.zero);
    }
    if (_eyes == KeeperEyes.open && idle > 9000) {
      _yawn();
    } else if (_eyes == KeeperEyes.closed && idle > 32000) {
      _put(eyes: KeeperEyes.none);
    }
  }

  void pointer(Offset global) {
    if (busy) return;
    final eye = eyeGlobal();
    final dx = global.dx - eye.dx, dy = global.dy - eye.dy;
    final d = math.sqrt(dx * dx + dy * dy);
    if (d < 420) {
      _last = DateTime.now();
      _wake();
    }
    if (_awake) {
      final k = math.min(1.0, d / 240);
      final n = d == 0 ? 1.0 : d;
      _gazeTarget = Offset(dx / n * 1.8 * k, dy / n * k);
    }
  }

  void poke() {
    if (busy) return;
    busy = true;
    _last = DateTime.now();
    _put(eyes: KeeperEyes.happy, open: 0.18);
    _again(_giggle);
    _later(720, () {
      busy = false;
      _put(
        eyes: hungry ? KeeperEyes.wide : KeeperEyes.open,
        open: hungry ? 0.45 : 0,
      );
    });
  }

  void focus(bool on) {
    _last = DateTime.now();
    if (on) {
      hungry = true;
      _gazeTarget = const Offset(-0.6, 1.4);
      _put(eyes: KeeperEyes.squint, open: 0.1);
      _later(110, () => _put(eyes: KeeperEyes.wide, open: 0.45));
    } else {
      hungry = false;
      _gazeTarget = Offset.zero;
      _put(eyes: KeeperEyes.open, open: 0);
    }
  }

  bool typed() {
    final now = DateTime.now();
    final fast = now.difference(_lastKey).inMilliseconds < 170;
    _lastKey = now;
    _last = now;
    _gazeTarget = const Offset(-0.4, 1.6);
    _put(open: fast ? 0.9 : 0.8, eyes: KeeperEyes.wide);
    if (_still) {
      _later(120, () {
        _put(open: 0, eyes: KeeperEyes.closed);
        _later(150, () {
          if (hungry) _put(open: 0.45, eyes: KeeperEyes.wide);
        });
      });
    }
    return fast;
  }

  void swallowed(bool fast) {
    _shut?.cancel();
    _shut = Timer(Duration(milliseconds: fast ? 140 : 0), () {
      if (!mounted) return;
      if (DateTime.now().difference(_lastKey).inMilliseconds < 140 && hungry) {
        return;
      }
      _put(open: 0, eyes: KeeperEyes.closed);
      _again(_jolt);
      _again(_lump);
      _reopen?.cancel();
      _reopen = Timer(const Duration(milliseconds: 230), () {
        if (mounted && hungry) _put(open: 0.45, eyes: KeeperEyes.wide);
      });
    });
  }

  void tasting() {
    busy = true;
    hungry = false;
    _put(eyes: KeeperEyes.squint, open: 0.1);
  }

  void accepted() {
    busy = true;
    _put(eyes: KeeperEyes.squint, open: 0.1);
    _later(120, () {
      _put(eyes: KeeperEyes.happy, open: 1.35);
      _again(_lift);
    });
    _later(1600, () {
      busy = false;
      _put(eyes: KeeperEyes.open, open: 0);
    });
  }

  void rejected() {
    busy = true;
    hungry = false;
    _put(open: 0.75, eyes: KeeperEyes.squint);
    _later(240, () {
      _put(open: 0, eyes: KeeperEyes.flat);
      _again(_nope);
    });
    _later(1800, () {
      busy = false;
      _put(eyes: KeeperEyes.open);
    });
  }

  @override
  Widget build(BuildContext context) {
    final logo = context.desk.logo;
    return AnimatedBuilder(
      animation: Listenable.merge([
        _bolt,
        _breath,
        _jolt,
        _nope,
        _giggle,
        _lift,
        _lump,
      ]),
      builder: (context, _) {
        final still = _still;
        final open = _open;
        final jolt = _jolt.isAnimating ? _jolt.value : 0.0;
        final joltY = keyframes(jolt, const [
          (0, 0),
          (0.4, 3),
          (1, 0),
        ], _bounce);
        final joltS = keyframes(jolt, const [
          (0, 0),
          (0.4, 0.03),
          (1, 0),
        ], _bounce);
        final nope = _nope.isAnimating
            ? keyframes(_nope.value, const [
                (0, 0),
                (0.2, -7),
                (0.4, 6),
                (0.6, -4),
                (0.8, 2),
                (1, 0),
              ])
            : 0.0;
        final lift = _lift.isAnimating ? _lift.value : 0.0;
        final liftY = keyframes(lift, const [
          (0, 0),
          (0.4, -16),
          (0.75, 0),
          (1, 0),
        ], _hop);
        final liftS = keyframes(lift, const [
          (0, 0),
          (0.4, 0),
          (0.75, 0.05),
          (1, 0),
        ], _hop);
        final breath = still
            ? 0.0
            : keyframes(_breath.value, const [
                (0, 0),
                (0.5, 1),
                (1, 0),
              ], Curves.easeInOut);
        double? rattle;
        if (_giggle.isAnimating) {
          final phase = (_giggle.value * 6) % 2;
          final tri = phase < 1 ? phase : 2 - phase;
          rattle = 1.2 * tri;
        }
        (double, double)? lump;
        if (_lump.isAnimating) {
          final t = Curves.easeIn.transform(_lump.value);
          lump = (
            keyframes(t, const [(0, 30), (0.25, 38), (0.8, 66), (1, 74)]),
            keyframes(t, const [(0, 0), (0.25, 1.6), (0.8, 1.4), (1, 0)]),
          );
        }
        final sx = 1 + joltS + liftS, sy = 1 - joltS - liftS;
        return Semantics(
          label: 'Zafe',
          image: true,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () {
                poke();
                widget.onPoke?.call();
              },
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.translationValues(nope, joltY + liftY, 0)
                  ..scaleByDouble(sx, sy, 1, 1),
                child: SizedBox.square(
                  dimension: widget.size,
                  child: Stack(
                    children: [
                      Positioned(
                        left: widget.size * 0.03,
                        right: widget.size * 0.03,
                        top: 0,
                        height: widget.size * 0.94,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(
                              widget.size * 0.27,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: logo.glow,
                                offset: const Offset(0, 22),
                                blurRadius: 34,
                              ),
                            ],
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: CustomPaint(
                          painter: KeeperPainter(
                            logo: logo,
                            pose: KeeperPose(
                              eyes: _eyes,
                              look: _gaze,
                              open: open,
                            ),
                            breath: breath,
                            shadeStretch:
                                1 +
                                keyframes(jolt, const [
                                  (0, 0),
                                  (0.4, 0.08),
                                  (1, 0),
                                ]),
                            rattle: rattle,
                            lump: lump,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
