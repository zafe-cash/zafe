import 'dart:async';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../core/security/desktop_secrets.dart' show isDesktopOs;
import '../core/theme/app_theme.dart';
import '../rust/api/qr.dart' as rust_qr;
import 'desktop_kit.dart';
import 'gradient_fill.dart';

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
        dialogTitle: 'Choose an image',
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
                  SizedBox(
                    height: 340,
                    child: _CameraView(onCode: (raw) => _take(raw)),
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
                          'Hold the QR code inside the frame, paste the link, or choose '
                          'a picture of the code. Zafe reads it on this computer; the '
                          'picture never leaves.',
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
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          runSpacing: 10,
                          children: [
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                _CamButton(label: 'Paste link', onTap: _paste),
                                _CamButton(
                                  label: 'Choose an image',
                                  onTap: _choose,
                                ),
                              ],
                            ),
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
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: ghost
              ? (hover ? c.button : null)
              : (hover ? c.buttonLine : c.button),
          borderRadius: BorderRadius.circular(12),
          border: ghost ? null : Border.all(color: c.buttonLine),
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            label,
            style: DesktopType.button.copyWith(
              color: ghost ? c.textMuted : c.text,
            ),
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

class _CameraView extends StatefulWidget {
  const _CameraView({required this.onCode});

  final void Function(String raw) onCode;

  @override
  State<_CameraView> createState() => _CameraViewState();
}

class _CameraViewState extends State<_CameraView> {
  List<CameraDescription> _cameras = const [];
  int _index = 0;
  int? _id;
  String? _problem;
  bool _starting = true;
  bool _reading = false;
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);
  StreamSubscription<CameraImageData>? _frames;
  final _picker = GlobalKey();

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  @override
  void dispose() {
    unawaited(_close());
    super.dispose();
  }

  Future<void> _close() async {
    await _frames?.cancel();
    _frames = null;
    final id = _id;
    _id = null;
    if (id != null) {
      try {
        await CameraPlatform.instance.dispose(id);
      } catch (_) {}
    }
  }

  Future<void> _open() async {
    if (!isDesktopOs) {
      setState(() {
        _starting = false;
        _problem = 'No camera on this computer';
      });
      return;
    }
    try {
      if (_cameras.isEmpty) {
        _cameras = await CameraPlatform.instance.availableCameras();
      }
      if (_cameras.isEmpty) throw StateError('none');
      final camera = _cameras[_index.clamp(0, _cameras.length - 1)];
      final id = await CameraPlatform.instance.createCameraWithSettings(
        camera,
        const MediaSettings(resolutionPreset: ResolutionPreset.medium),
      );
      await CameraPlatform.instance.initializeCamera(id);
      if (!mounted) {
        await CameraPlatform.instance.dispose(id);
        return;
      }
      _frames = CameraPlatform.instance
          .onStreamedFrameAvailable(id)
          .listen(_frame);
      setState(() {
        _id = id;
        _starting = false;
        _problem = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _problem = _cameras.isEmpty
            ? 'No camera on this computer'
            : 'Couldn\'t start the camera';
      });
    }
  }

  Future<void> _switch(int index) async {
    await _close();
    if (!mounted) return;
    setState(() {
      _index = index;
      _starting = true;
    });
    await _open();
  }

  void _frame(CameraImageData image) {
    final now = DateTime.now();
    if (_reading || now.difference(_last).inMilliseconds < 250) return;
    if (image.planes.isEmpty) return;
    _reading = true;
    _last = now;
    final plane = image.planes.first;
    unawaited(
      rust_qr
          .decodeQrFrame(
            bgra: plane.bytes,
            width: image.width,
            height: image.height,
            stride: plane.bytesPerRow,
          )
          .then((raw) {
            _reading = false;
            if (raw != null && mounted) widget.onCode(raw);
          }, onError: (Object _) => _reading = false),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.desk.camera;
    final id = _id;
    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: GradientFill(
            RadialGradient(
              center: const Alignment(-0.2, -0.2),
              radius: 0.9,
              colors: [c.viewTop, c.viewBottom],
              stops: const [0, 0.7],
            ),
          ),
        ),
        if (id != null)
          ClipRect(
            child: FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: 640,
                height: 480,
                child: CameraPlatform.instance.buildPreview(id),
              ),
            ),
          ),
        Center(
          child: SizedBox.square(
            dimension: 198,
            child: CustomPaint(
              painter: _FramePainter(color: c.frame),
              child: id != null
                  ? null
                  : Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: _starting
                            ? SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: c.frame,
                                ),
                              )
                            : Text(
                                _problem ?? '',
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
        if (_cameras.length > 1)
          Positioned(
            right: 14,
            top: 12,
            child: DeskHover(
              key: _picker,
              semanticsLabel: 'Camera',
              onTap: () => unawaited(_switch((_index + 1) % _cameras.length)),
              builder: (context, hover) => Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: hover ? c.buttonLine : c.button,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _cameras[_index].name,
                      style: DesktopType.body.copyWith(color: c.textMuted),
                    ),
                    const SizedBox(width: 6),
                    DeskIcon(DeskIcons.down, size: 14, color: c.textMuted),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
