import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../core/theme/app_theme.dart';
import '../rust/api/qr.dart' as rust_qr;
import 'desktop_kit.dart';

class DeskScan extends StatefulWidget {
  const DeskScan({
    super.key,
    required this.title,
    required this.rejected,
    required this.accept,
  });

  final String title;
  final String rejected;
  final Object? Function(String raw) accept;

  @override
  State<DeskScan> createState() => _DeskScanState();
}

class _DeskScanState extends State<DeskScan> {
  String? _problem;
  bool _done = false;

  void _take(String raw, {String? rejected}) {
    if (_done) return;
    final value = widget.accept(raw.trim());
    if (value != null) {
      _done = true;
      context.pop(value);
      return;
    }
    setState(() => _problem = rejected ?? widget.rejected);
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
    if (!mounted) return;
    if (text == null || text.isEmpty) {
      setState(() => _problem = 'Nothing on the clipboard.');
      return;
    }
    _take(text);
  }

  Future<void> _choose() async {
    List<int>? bytes;
    try {
      bytes = await (await FilePicker.pickFile(
        type: FileType.image,
      ))?.readAsBytes();
    } catch (_) {
      bytes = null;
    }
    if (bytes == null || !mounted) return;
    final raw = rust_qr.decodeQrImage(bytes: bytes);
    if (raw == null) {
      setState(
        () =>
            _problem = 'No QR code found in that image. Choose a clearer one.',
      );
      return;
    }
    _take(raw);
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final c = d.camera;
    void cancel() => context.pop();
    return Focus(
      autofocus: true,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          cancel();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Material(
        color: Color.alphaBlend(d.scrim, d.window),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Container(
              width: 560,
              decoration: BoxDecoration(
                color: c.card,
                borderRadius: BorderRadius.circular(24),
                boxShadow: deskRaisedShadow(d),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    height: 300,
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(-0.2, -0.2),
                        radius: 0.9,
                        colors: [c.viewTop, c.viewBottom],
                        stops: const [0, 0.7],
                      ),
                    ),
                    child: Center(
                      child: SizedBox.square(
                        dimension: 198,
                        child: Builder(
                          builder: (context) => CustomPaint(
                            painter: _FramePainter(color: c.frame),
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(
                                  'No camera on this computer',
                                  textAlign: TextAlign.center,
                                  style: DesktopType.body.copyWith(
                                    color: c.textMuted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 20, 24, 22),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            widget.title,
                            style: DesktopType.cameraTitle.copyWith(
                              color: c.text,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Paste the link, or choose a picture of the QR code. '
                          'Zafe reads it on this computer; the picture never leaves.',
                          style: DesktopType.body.copyWith(color: c.textMuted),
                        ),
                        if (_problem != null) ...[
                          const SizedBox(height: 10),
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              _problem!,
                              style: DesktopType.body.copyWith(
                                color: d.destructive.bgPressed,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 18),
                        Row(
                          children: [
                            _CamButton(label: 'Paste link', onTap: _paste),
                            const SizedBox(width: 10),
                            _CamButton(
                              label: 'Choose an image',
                              onTap: _choose,
                            ),
                            const Spacer(),
                            _CamButton(
                              label: 'Cancel',
                              onTap: cancel,
                              ghost: true,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CamButton extends StatelessWidget {
  const _CamButton({
    required this.label,
    required this.onTap,
    this.ghost = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool ghost;

  @override
  Widget build(BuildContext context) {
    final c = context.desk.camera;
    return DeskHover(
      semanticsLabel: label,
      onTap: onTap,
      builder: (context, hover) => Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: ghost
              ? (hover ? c.button : null)
              : (hover ? c.buttonLine : c.button),
          borderRadius: BorderRadius.circular(12),
          border: ghost ? null : Border.all(color: c.buttonLine),
        ),
        child: Text(
          label,
          style: DesktopType.button.copyWith(
            color: ghost ? c.textMuted : c.text,
          ),
        ),
      ),
    );
  }
}

class _FramePainter extends CustomPainter {
  _FramePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    const arm = 30.0, r = 12.0;
    final w = size.width, h = size.height;
    void corner(Offset o, double sx, double sy) {
      final path = Path()
        ..moveTo(o.dx, o.dy + sy * arm)
        ..lineTo(o.dx, o.dy + sy * r)
        ..quadraticBezierTo(o.dx, o.dy, o.dx + sx * r, o.dy)
        ..lineTo(o.dx + sx * arm, o.dy);
      canvas.drawPath(path, p);
    }

    corner(Offset.zero, 1, 1);
    corner(Offset(w, 0), -1, 1);
    corner(Offset(0, h), 1, -1);
    corner(Offset(w, h), -1, -1);
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.color != color;
}
