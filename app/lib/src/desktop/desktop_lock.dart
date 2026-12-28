import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/security/desktop_secrets.dart' show PasswordWaits;
import '../core/storage/vault_summaries.dart';
import '../core/theme/app_theme.dart';
import '../providers/lock_hint_provider.dart';
import 'desktop_dialog.dart';
import 'desktop_kit.dart';
import 'gradient_fill.dart';
import 'keeper.dart';

const kNeedsYouNow = 'Something needs you';
const kNeededYouThen = 'Something was waiting for you';

enum UnlockResult { ok, wrong, other }

class DeskLockScreen extends StatefulWidget {
  const DeskLockScreen({
    super.key,
    this.check,
    this.onUnlock,
    this.busy = false,
    this.message,
    this.title = 'Zafe is locked',
    this.hint = kNeedsYouNow,
  });

  final Future<(UnlockResult, String?)> Function(String password)? check;
  final VoidCallback? onUnlock;
  final bool busy;
  final String? message;
  final String title;
  final String hint;

  @override
  State<DeskLockScreen> createState() => _DeskLockScreenState();
}

class _LockHint extends StatefulWidget {
  const _LockHint(this.text);

  final String text;

  @override
  State<_LockHint> createState() => _LockHintState();
}

class _LockHintState extends State<_LockHint> {
  bool _isWaiting = false;

  @override
  void initState() {
    super.initState();
    VaultSummaries.changes.addListener(_look);
    _look();
  }

  @override
  void dispose() {
    VaultSummaries.changes.removeListener(_look);
    super.dispose();
  }

  void _look() => unawaited(_read());

  Future<void> _read() async {
    try {
      final isWaiting = await shouldHintOnLock();
      if (mounted && isWaiting != _isWaiting) {
        setState(() => _isWaiting = isWaiting);
      }
    } catch (e) {
      debugPrint('lock hint not read: $e');
    }
  }

  @override
  Widget build(BuildContext context) => !_isWaiting
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            widget.text,
            textAlign: TextAlign.center,
            style: DesktopType.body.copyWith(color: context.desk.muted),
          ),
        );
}

class _Flyer {
  _Flyer(this.controller, this.from, this.path, this.spit);
  final AnimationController controller;
  final Offset from;
  final List<(double, Offset, double, double)> path;
  final bool spit;
}

class _DeskLockScreenState extends State<DeskLockScreen>
    with TickerProviderStateMixin {
  final _keeper = GlobalKey<KeeperState>();
  final _field = GlobalKey();
  final _stack = GlobalKey();
  final _password = TextEditingController();
  final _focus = FocusNode();
  final _waits = PasswordWaits();
  final _flyers = <_Flyer>[];
  final _rng = math.Random();
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
  );
  String _last = '';
  bool _busy = false;
  String? _problem;
  Timer? _tick;

  bool get _still => MediaQuery.disableAnimationsOf(context);

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => _keeper.currentState?.focus(_focus.hasFocus));
    if (widget.check != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    for (final f in _flyers) {
      f.controller.dispose();
    }
    _tick?.cancel();
    _shake.dispose();
    _password.dispose();
    _focus.dispose();
    super.dispose();
  }

  Offset _local(Offset global) {
    final box = _stack.currentContext?.findRenderObject() as RenderBox?;
    return box == null ? global : box.globalToLocal(global);
  }

  void _fly({
    required Offset from,
    required List<(double, Offset, double, double)> path,
    required int ms,
    required Curve curve,
    bool spit = false,
    VoidCallback? onDone,
  }) {
    final c = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: ms),
    );
    final flyer = _Flyer(c, _local(from), [
      for (final (t, o, s, a) in path) (t, o, s, a),
    ], spit);
    c.addStatusListener((s) {
      if (s != AnimationStatus.completed) return;
      setState(() => _flyers.remove(flyer));
      c.dispose();
      onDone?.call();
    });
    setState(() => _flyers.add(flyer));
    c.animateTo(1, curve: curve);
  }

  void _onChanged(String text) {
    final added = text.length > _last.length;
    _last = text;
    setState(() {});
    if (!added) return;
    final keeper = _keeper.currentState;
    if (keeper == null) return;
    final fast = keeper.typed();
    if (_still) return;
    final box = _field.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final f = box.localToGlobal(Offset.zero);
    final x0 =
        f.dx + 18 + math.min((text.length - 1) * 15.0, box.size.width - 50);
    final from = Offset(x0, f.dy + 21);
    final to = keeper.mouthGlobal();
    final t = to - from;
    _fly(
      from: from,
      ms: 330,
      curve: const Cubic(0.35, 0.6, 0.4, 1),
      path: [
        (0, Offset.zero, 1, 1),
        (0.5, Offset(t.dx * 0.45, t.dy * 0.45 - 54), 1.15, 1),
        (1, t, 0.3, 0.35),
      ],
      onDone: () => _keeper.currentState?.swallowed(fast),
    );
  }

  void _spit(int n) {
    final keeper = _keeper.currentState;
    if (keeper == null || _still) return;
    final from = keeper.mouthGlobal();
    for (var i = 0; i < n; i++) {
      final spread = i - n / 2;
      _fly(
        from: from,
        ms: 680 + i * 40,
        curve: const Cubic(0.2, 0.6, 0.6, 1),
        spit: true,
        path: [
          (0, Offset.zero, 1, 1),
          (0.5, Offset(spread * 24, -34 - _rng.nextDouble() * 24), 1, 1),
          (1, Offset(spread * 30, 170), 1, 0),
        ],
      );
    }
  }

  Future<void> _submit() async {
    final check = widget.check;
    if (check == null) {
      widget.onUnlock?.call();
      return;
    }
    if (_busy) return;
    if (_password.text.isEmpty) {
      _focus.requestFocus();
      return;
    }
    final wait = _waits.remaining();
    if (wait > Duration.zero) {
      _startCountdown();
      return;
    }
    final typed = _password.text.length;
    setState(() {
      _busy = true;
      _problem = null;
    });
    _keeper.currentState?.tasting();
    final (result, message) = await check(_password.text);
    if (!mounted) return;
    if (result == UnlockResult.ok) {
      _keeper.currentState?.accepted();
      if (!_still) {
        await Future<void>.delayed(const Duration(milliseconds: 650));
      }
      if (!mounted) return;
      widget.onUnlock?.call();
      return;
    }
    if (result == UnlockResult.wrong) _waits.failed();
    _spit(math.min(typed == 0 ? 3 : typed, 8));
    _keeper.currentState?.rejected();
    Future<void>.delayed(const Duration(milliseconds: 240), () {
      if (mounted && !_still) _shake.forward(from: 0);
    });
    _password.clear();
    _last = '';
    setState(() {
      _busy = false;
      _problem = message ?? 'Wrong password';
    });
    if (_waits.remaining() > Duration.zero) _startCountdown();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  void _startCountdown() {
    _tick?.cancel();
    void show() {
      final left = _waits.remaining();
      if (!mounted) return;
      if (left <= Duration.zero) {
        _tick?.cancel();
        setState(() => _problem = null);
        _focus.requestFocus();
        return;
      }
      setState(
        () => _problem = 'Wait ${left.inSeconds + 1} s, then try again.',
      );
    }

    show();
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) => show());
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final waiting = _waits.remaining() > Duration.zero;
    final problem = _problem ?? widget.message;
    final withPassword = widget.check != null;
    return Overlay.wrap(
      child: Material(
        color: d.window,
        child: MouseRegion(
          onHover: (e) => _keeper.currentState?.pointer(e.position),
          child: Stack(
            key: _stack,
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: GradientFill(
                    RadialGradient(
                      center: const Alignment(0, -0.16),
                      radius: 0.85,
                      colors: [
                        Color.lerp(d.window, d.brandText, 0.10)!,
                        d.window,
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
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 32),
                          child: SizedBox(
                            width: 360,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Keeper(key: _keeper),
                                const SizedBox(height: 30),
                                Semantics(
                                  header: true,
                                  child: Text(
                                    widget.title,
                                    textAlign: TextAlign.center,
                                    style: DesktopType.lockTitle.copyWith(
                                      color: d.ink,
                                    ),
                                  ),
                                ),
                                _LockHint(widget.hint),
                                const SizedBox(height: 22),
                                if (withPassword) ...[
                                  AnimatedBuilder(
                                    animation: _shake,
                                    builder: (context, child) =>
                                        Transform.translate(
                                          offset: Offset(
                                            _shake.isAnimating
                                                ? keyframes(
                                                    _shake.value,
                                                    const [
                                                      (0, 0),
                                                      (0.2, -7),
                                                      (0.4, 6),
                                                      (0.6, -4),
                                                      (0.8, 2),
                                                      (1, 0),
                                                    ],
                                                  )
                                                : 0,
                                            0,
                                          ),
                                          child: child,
                                        ),
                                    child: DeskPasswordField(
                                      key: _field,
                                      controller: _password,
                                      focusNode: _focus,
                                      autofocus: true,
                                      enabled: !_busy && !waiting,
                                      onChanged: _onChanged,
                                      onSubmitted: (_) => unawaited(_submit()),
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                ],
                                DeskButton(
                                  label: 'Unlock',
                                  large: true,
                                  expand: true,
                                  busy: _busy || widget.busy,
                                  onPressed: (withPassword && waiting)
                                      ? null
                                      : () => unawaited(_submit()),
                                ),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minHeight: 46,
                                  ),
                                  child: problem == null
                                      ? null
                                      : Padding(
                                          padding: const EdgeInsets.only(
                                            top: 18,
                                          ),
                                          child: Semantics(
                                            liveRegion: true,
                                            child: Text(
                                              problem,
                                              textAlign: TextAlign.center,
                                              style: DesktopType.body.copyWith(
                                                color: d.destructiveText,
                                              ),
                                            ),
                                          ),
                                        ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              for (final f in _flyers)
                AnimatedBuilder(
                  animation: f.controller,
                  builder: (context, _) {
                    final t = f.controller.value;
                    double at(int i) => keyframes(t, [
                      for (final p in f.path)
                        (
                          p.$1,
                          i == 0
                              ? p.$2.dx
                              : i == 1
                              ? p.$2.dy
                              : i == 2
                              ? p.$3
                              : p.$4,
                        ),
                    ]);
                    final size = 7 * at(2);
                    return Positioned(
                      left: f.from.dx + at(0) - size / 2,
                      top: f.from.dy + at(1) - size / 2,
                      child: IgnorePointer(
                        child: Opacity(
                          opacity: at(3).clamp(0, 1),
                          child: Container(
                            width: size,
                            height: size,
                            decoration: BoxDecoration(
                              color: d.flyingDot,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}
