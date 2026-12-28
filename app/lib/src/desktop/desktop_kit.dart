import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';

import '../core/config/network_config.dart';
import '../core/errors/zafe_error_copy.dart';
import '../core/formatting/member_label.dart' show groupedAddress;
import '../core/layout/mobile/seen_gate.dart';
import '../core/widgets/action_button.dart' show ActionButton, ActionCancelled;
import '../core/widgets/scan_qr.dart' show kQrQuietZone;
import '../core/theme/app_theme.dart';

extension DesktopColorsX on BuildContext {
  AppDesktopColors get desk => colors.desktop;
}

String deskKeys(String key) =>
    defaultTargetPlatform == TargetPlatform.macOS ? '\u2318$key' : 'Ctrl $key';

bool deskCommandPressed() {
  final keys = HardwareKeyboard.instance;
  if (keys.isAltPressed || keys.isShiftPressed) return false;
  return defaultTargetPlatform == TargetPlatform.macOS
      ? keys.isMetaPressed && !keys.isControlPressed
      : keys.isControlPressed && !keys.isMetaPressed;
}

class DeskFocusRing extends StatelessWidget {
  const DeskFocusRing({
    super.key,
    required this.shown,
    required this.child,
    this.radius = 10,
    this.color,
  });

  final bool shown;
  final Widget child;
  final double radius;
  final Color? color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: shown
        ? _RingPainter(color ?? context.desk.brandText, radius)
        : null,
    child: child,
  );
}

class _RingPainter extends CustomPainter {
  const _RingPainter(this.color, this.radius);

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRRect(
    RRect.fromRectAndRadius(
      (Offset.zero & size).inflate(3),
      Radius.circular(radius + 3),
    ),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = color,
  );

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.color != color || old.radius != radius;
}

List<BoxShadow> deskCardShadow(AppDesktopColors c) => [
  BoxShadow(color: c.cardShadowNear, offset: const Offset(0, 1), blurRadius: 2),
  BoxShadow(color: c.cardShadowFar, offset: const Offset(0, 8), blurRadius: 24),
];

List<BoxShadow> deskRaisedShadow(AppDesktopColors c) => [
  BoxShadow(
    color: c.raisedShadowNear,
    offset: const Offset(0, 2),
    blurRadius: 6,
  ),
  BoxShadow(
    color: c.raisedShadowFar,
    offset: const Offset(0, 24),
    blurRadius: 64,
  ),
];

abstract final class DeskIcons {
  static const home =
      '<path d="M4 11l8-7 8 7v8a1 1 0 0 1-1 1h-4v-6h-6v6H5a1 1 0 0 1-1-1z"/>';
  static const activity =
      '<path d="M3 12a9 9 0 1 0 3-6.7"/><path d="M3 4v4h4M12 7v5l3 2"/>';
  static const signers =
      '<circle cx="8" cy="9" r="3"/><circle cx="16" cy="9" r="3"/><path d="M3 19c1-3 3-4 5-4s4 1 5 4M11 19c1-3 3-4 5-4s4 1 5 4"/>';
  static const settings =
      '<circle cx="12" cy="12" r="3"/><path d="M12 2v3M12 19v3M4.2 4.2l2.1 2.1M17.7 17.7l2.1 2.1M2 12h3M19 12h3M4.2 19.8l2.1-2.1M17.7 6.3l2.1-2.1"/>';
  static const lock =
      '<rect x="5" y="11" width="14" height="9" rx="2"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/>';
  static const sent = '<path d="M7 17L17 7M9 7h8v8"/>';
  static const received = '<path d="M12 5v14M6 13l6 6 6-6"/>';
  static const clock = '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>';
  static const search =
      '<circle cx="11" cy="11" r="6"/><path d="M20 20l-4.6-4.6"/>';
  static const cross = '<path d="M6 6l12 12M18 6L6 18"/>';
  static const plus = '<path d="M12 5v14M5 12h14"/>';
  static const shield = '<path d="M12 3l7 3v6c0 4-3 7-7 9-4-2-7-5-7-9V6z"/>';
  static const shieldCheck =
      '<path d="M12 3l7 3v6c0 4-3 7-7 9-4-2-7-5-7-9V6z"/><path d="M9 12l2 2 4-4"/>';
  static const key =
      '<circle cx="8" cy="15" r="4"/><path d="M11 12l8-8M16 7l3 3"/>';
  static const relaunch =
      '<path d="M20 11a8 8 0 1 0-2.3 6.7"/><path d="M20 5v6h-6"/>';
  static const updown = '<path d="M8 10l4-4 4 4M8 14l4 4 4-4"/>';
  static const back = '<path d="M15 6l-6 6 6 6"/>';
  static const forward = '<path d="M9 6l6 6-6 6"/>';
  static const down = '<path d="M6 9l6 6 6-6"/>';
  static const check = '<path d="M5 12l4 4 10-10"/>';
  static const warn =
      '<path d="M12 8v5M12 16v.5"/><circle cx="12" cy="12" r="9"/>';
  static const trash = '<path d="M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13"/>';
  static const copy =
      '<rect x="9" y="9" width="11" height="11" rx="2"/><path d="M5 15V6a2 2 0 0 1 2-2h8"/>';
  static const eye =
      '<path d="M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/>';
  static const eyeOff =
      '<path d="M3 3l18 18M10.6 5.1A10 10 0 0 1 12 5c6 0 10 7 10 7a17 17 0 0 1-3.2 3.9M6.6 6.6C3.8 8.4 2 12 2 12s4 7 10 7c1.6 0 3-.4 4.3-1"/><path d="M9.9 9.9a3 3 0 0 0 4.2 4.2"/>';
  static const server =
      '<rect x="4" y="4" width="16" height="7" rx="2"/><rect x="4" y="13" width="16" height="7" rx="2"/><path d="M8 7.5h.01M8 16.5h.01"/>';
  static const qr =
      '<rect x="4" y="4" width="6" height="6" rx="1"/><rect x="14" y="4" width="6" height="6" rx="1"/><rect x="4" y="14" width="6" height="6" rx="1"/><path d="M14 14h2v2M20 14v6h-6M17 17h.01"/>';
}

class DeskIcon extends StatelessWidget {
  const DeskIcon(
    this.paths, {
    super.key,
    this.size = 18,
    this.color,
    this.stroke = 1.6,
  });

  final String paths;
  final double size;
  final Color? color;
  final double stroke;

  @override
  Widget build(BuildContext context) {
    final c = color ?? IconTheme.of(context).color ?? context.desk.inkSecondary;
    return SvgPicture.string(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" '
      'stroke="#000" stroke-width="$stroke" stroke-linecap="round" '
      'stroke-linejoin="round">$paths</svg>',
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(c, BlendMode.srcIn),
      excludeFromSemantics: true,
    );
  }
}

enum DeskButtonKind {
  primary,
  secondary,
  ghost,
  destructive,
  onHero,
  onHeroGhost,
}

class DeskButton extends StatefulWidget {
  const DeskButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = DeskButtonKind.primary,
    this.large = false,
    this.leading,
    this.keycap,
    this.busy = false,
    this.expand = false,
    this.focusNode,
    this.autofocus = false,
    this.height,
  });

  final String label;
  final VoidCallback? onPressed;
  final DeskButtonKind kind;
  final bool large;
  final String? leading;
  final String? keycap;
  final bool busy;
  final bool expand;
  final FocusNode? focusNode;
  final bool autofocus;
  final double? height;

  @override
  State<DeskButton> createState() => _DeskButtonState();
}

class _DeskButtonState extends State<DeskButton> {
  bool _hover = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final enabled = widget.onPressed != null && !widget.busy;
    final (Color bg, Color fg, Color? line) = switch (widget.kind) {
      DeskButtonKind.primary => (
        _pressed ? d.primary.bgPressed : d.primary.bg,
        d.primary.label,
        null,
      ),
      DeskButtonKind.destructive => (
        _pressed ? d.destructive.bgPressed : d.destructive.bg,
        d.destructive.label,
        null,
      ),
      DeskButtonKind.secondary => (
        _hover ? d.window : d.surface,
        d.ink,
        d.line,
      ),
      DeskButtonKind.ghost => (
        _hover ? d.surfaceSunk : const Color(0x00000000),
        d.inkSecondary,
        null,
      ),
      DeskButtonKind.onHero => (d.hero.text, d.hero.start, null),
      DeskButtonKind.onHeroGhost => (
        _hover ? d.hero.chipLine : d.hero.chip,
        d.hero.text,
        d.hero.chipLine,
      ),
    };
    final onHero =
        widget.kind == DeskButtonKind.onHero ||
        widget.kind == DeskButtonKind.onHeroGhost;
    final onFill =
        widget.kind == DeskButtonKind.primary ||
        widget.kind == DeskButtonKind.destructive;
    final height = widget.height ?? (widget.large ? 48.0 : 40.0);
    final radius = widget.large ? 14.0 : 12.0;
    final text = (widget.large ? DesktopType.buttonLarge : DesktopType.button)
        .copyWith(color: fg);
    final content = Row(
      mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (widget.busy) ...[
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2, color: fg),
          ),
          const SizedBox(width: 8),
        ] else if (widget.leading != null) ...[
          DeskIcon(widget.leading!, color: fg),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: Text(widget.label, style: text, textAlign: TextAlign.center),
        ),
        if (widget.keycap != null) ...[
          const SizedBox(width: 8),
          Keycap(widget.keycap!, onFill: onFill, ink: onHero ? fg : null),
        ],
      ],
    );
    final hoverLift = onFill && _hover && enabled;
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      focused: enabled ? _focused : null,
      onTap: enabled ? widget.onPressed : null,
      excludeSemantics: true,
      child: FocusableActionDetector(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        enabled: enabled,
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onPressed?.call();
              return null;
            },
          ),
        },
        child: GestureDetector(
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: () => setState(() => _pressed = false),
          onTap: enabled ? widget.onPressed : null,
          child: DeskFocusRing(
            shown: _focused,
            radius: radius,
            color: onHero ? d.hero.text : null,
            child: AnimatedOpacity(
              opacity: enabled || widget.busy ? 1 : 0.45,
              duration: const Duration(milliseconds: 120),
              child: Container(
                constraints: BoxConstraints(minHeight: height),
                width: widget.expand ? double.infinity : null,
                padding: EdgeInsets.symmetric(
                  horizontal: widget.large ? 24 : 18,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(radius),
                  border: line == null ? null : Border.all(color: line),
                  boxShadow: [
                    if (hoverLift)
                      BoxShadow(
                        color: d.primary.halo,
                        offset: const Offset(0, 4),
                        blurRadius: 12,
                        spreadRadius: -4,
                      ),
                  ],
                ),
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class Keycap extends StatelessWidget {
  const Keycap(this.keys, {super.key, this.onFill = false, this.ink});

  final String keys;
  final bool onFill;
  final Color? ink;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final fg = ink ?? (onFill ? d.primary.labelSoft : d.muted);
    return ExcludeSemantics(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: onFill || ink != null ? fg.withValues(alpha: 0.35) : d.line,
          ),
        ),
        child: Text(
          keys,
          style: DesktopType.keycap.copyWith(color: fg, height: 1.3),
        ),
      ),
    );
  }
}

class DeskCard extends StatelessWidget {
  const DeskCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(6),
    this.radius = 20,
    this.raised = false,
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool raised;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? d.surface,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: raised ? deskRaisedShadow(d) : deskCardShadow(d),
      ),
      child: child,
    );
  }
}

class DeskHover extends StatefulWidget {
  const DeskHover({
    super.key,
    required this.builder,
    this.onTap,
    this.semanticsLabel,
    this.focusable = true,
    this.radius = 10,
    this.ring,
  });

  final Widget Function(BuildContext context, bool hover) builder;
  final VoidCallback? onTap;
  final String? semanticsLabel;
  final bool focusable;
  final double radius;
  final Color? ring;

  @override
  State<DeskHover> createState() => _DeskHoverState();
}

class _DeskHoverState extends State<DeskHover> {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final tap = widget.onTap;
    if (tap != null && !widget.focusable) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: tap,
          child: widget.builder(context, _hover),
        ),
      );
    }
    return Semantics(
      button: tap != null,
      label: widget.semanticsLabel,
      child: FocusableActionDetector(
        enabled: tap != null,
        mouseCursor: tap != null
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              tap?.call();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: tap,
          child: DeskFocusRing(
            shown: _focus,
            radius: widget.radius,
            color: widget.ring,
            child: widget.builder(context, _hover || _focus),
          ),
        ),
      ),
    );
  }
}

class Zec extends StatelessWidget {
  const Zec({
    super.key,
    required this.amount,
    required this.style,
    required this.tickerStyle,
    this.color,
    this.tickerColor,
    this.strike = false,
    this.align = TextAlign.start,
  });

  final String amount;
  final TextStyle style;
  final TextStyle tickerStyle;
  final Color? color;
  final Color? tickerColor;
  final bool strike;
  final TextAlign align;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final deco = strike ? TextDecoration.lineThrough : null;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: amount,
            style: style.copyWith(color: color ?? d.ink, decoration: deco),
          ),
          const TextSpan(text: ' '),
          TextSpan(
            text: kZcashDefaultCurrencyTicker,
            style: tickerStyle.copyWith(
              color: tickerColor ?? d.goldText,
              decoration: deco,
            ),
          ),
        ],
      ),
      textAlign: align,
    );
  }
}

List<String> addressGroups(String address) =>
    groupedAddress(address).split(' ');

class GroupedAddress extends StatelessWidget {
  const GroupedAddress({
    super.key,
    required this.address,
    this.align = TextAlign.start,
    this.color,
  });

  final String address;
  final TextAlign align;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final groups = addressGroups(address);
    return Semantics(
      label: groups.join(' '),
      child: ExcludeSemantics(
        child: Text.rich(
          TextSpan(
            children: [
              for (var i = 0; i < groups.length; i++)
                TextSpan(
                  text: i == groups.length - 1 ? groups[i] : '${groups[i]} ',
                  style: (i == 0 || i == groups.length - 1)
                      ? DesktopType.monoStrong.copyWith(color: d.ink)
                      : DesktopType.mono.copyWith(
                          color: color ?? d.inkSecondary,
                        ),
                ),
            ],
          ),
          textAlign: align,
        ),
      ),
    );
  }
}

String shortAddress(String address) => address.length <= 16
    ? address
    : '${address.substring(0, 7)}…${address.substring(address.length - 7)}';

class CopyLink extends StatefulWidget {
  const CopyLink({super.key, required this.text, this.label = 'Copy'});

  final String text;
  final String label;

  @override
  State<CopyLink> createState() => _CopyLinkState();
}

class _CopyLinkState extends State<CopyLink> {
  bool _copied = false;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return DeskHover(
      semanticsLabel: widget.label,
      onTap: () async {
        await Clipboard.setData(ClipboardData(text: widget.text));
        if (!mounted) return;
        setState(() => _copied = true);
        _reset?.cancel();
        _reset = Timer(const Duration(seconds: 2), () {
          if (mounted) setState(() => _copied = false);
        });
      },
      builder: (context, hover) => Text(
        _copied ? 'Copied' : widget.label,
        style: DesktopType.bodyMedium.copyWith(
          color: d.brandText,
          decoration: hover ? TextDecoration.underline : null,
          decorationColor: d.brandText,
        ),
      ),
    );
  }
}

class DeskCopyButton extends StatelessWidget {
  const DeskCopyButton({super.key, required this.label, required this.text});

  final String label;
  final String Function() text;

  @override
  Widget build(BuildContext context) => DeskActionButton(
    label: label,
    kind: DeskButtonKind.secondary,
    leading: DeskIcons.copy,
    doneLabel: 'Copied',
    resetAfterDone: true,
    onPressed: () => Clipboard.setData(ClipboardData(text: text())),
  );
}

class DeskActionButton extends StatefulWidget {
  const DeskActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = DeskButtonKind.primary,
    this.large = false,
    this.doneLabel,
    this.busyLabel,
    this.onDone,
    this.enabled = true,
    this.errorFallback,
    this.alignStart = false,
    this.afterSeen = false,
    this.resetAfterDone = false,
    this.leading,
    this.ask,
  });

  final Future<bool> Function()? ask;
  final bool resetAfterDone;

  final String label;
  final Future<void> Function() onPressed;
  final DeskButtonKind kind;
  final bool large;
  final String? doneLabel;
  final String? busyLabel;
  final VoidCallback? onDone;
  final bool enabled;
  final String? errorFallback;
  final bool alignStart;
  final bool afterSeen;
  final String? leading;

  @override
  State<DeskActionButton> createState() => DeskActionButtonState();
}

class DeskActionButtonState extends State<DeskActionButton> {
  bool _busy = false;
  bool _done = false;
  bool _asking = false;
  String? _error;

  Future<void> run() async {
    if (_busy || _done || _asking || !widget.enabled) return;
    final gate = widget.afterSeen ? SeenGate.read(context) : null;
    if (gate != null && !gate.readyToCommit()) return gate.showRest();
    if (widget.ask case final ask?) {
      _asking = true;
      try {
        if (!await ask() || !mounted) return;
      } finally {
        _asking = false;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onPressed();
    } on ActionCancelled {
      if (mounted) setState(() => _busy = false);
      return;
    } catch (e) {
      if (!mounted) return;
      final fallback = widget.errorFallback;
      setState(() {
        _busy = false;
        _error = fallback == null
            ? zafeErrorMessage(e)
            : zafeErrorMessage(e, fallback: fallback);
      });
      return;
    }
    if (!mounted) return;
    if (widget.doneLabel == null) {
      setState(() => _busy = false);
      widget.onDone?.call();
      return;
    }
    setState(() {
      _busy = false;
      _done = true;
    });
    await Future<void>.delayed(ActionButton.doneHold);
    if (!mounted) return;
    if (widget.resetAfterDone) setState(() => _done = false);
    widget.onDone?.call();
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final gate = widget.afterSeen ? SeenGate.watch(context) : null;
    final rest =
        gate != null && !gate.allSeen && widget.enabled && !_busy && !_done;
    final label = rest
        ? ActionButton.seeRest
        : _done
        ? widget.doneLabel!
        : _busy
        ? widget.busyLabel ?? widget.label
        : widget.label;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: widget.alignStart
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.end,
      children: [
        DeskButton(
          label: label,
          kind: widget.kind,
          large: widget.large,
          busy: _busy,
          leading: _done
              ? DeskIcons.check
              : rest
              ? (gate.restIsAbove ? null : DeskIcons.received)
              : widget.leading,
          onPressed: !widget.enabled || _done ? null : run,
        ),
        if (_error != null)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  textAlign: widget.alignStart
                      ? TextAlign.start
                      : TextAlign.end,
                  style: DesktopType.body.copyWith(color: d.destructiveText),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class DeskWordCard extends StatelessWidget {
  const DeskWordCard({
    super.key,
    required this.index,
    required this.word,
    this.isTight = false,
  });

  final int index;
  final String word;
  final bool isTight;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final text = MediaQuery.textScalerOf(context);
    return Container(
      width: text.scale(180),
      padding: EdgeInsets.symmetric(vertical: text.scale(isTight ? 16 : 22)),
      decoration: BoxDecoration(
        color: d.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: deskRaisedShadow(d),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 14,
            top: -text.scale(12),
            child: Text(
              '$index',
              style: DesktopType.body.copyWith(color: d.muted),
            ),
          ),
          Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(word, style: DesktopType.word.copyWith(color: d.ink)),
            ),
          ),
        ],
      ),
    );
  }
}

class DeskPulse extends StatefulWidget {
  const DeskPulse({super.key});

  @override
  State<DeskPulse> createState() => _DeskPulseState();
}

class _DeskPulseState extends State<DeskPulse>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, _) => Opacity(
      opacity: 1 - 0.75 * (1 - (2 * _c.value - 1).abs()),
      child: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color: context.desk.goldGlow,
          shape: BoxShape.circle,
        ),
      ),
    ),
  );
}

class DeskQrCard extends StatelessWidget {
  const DeskQrCard({
    super.key,
    required this.data,
    required this.semanticsLabel,
    this.size = 236,
  });

  final String data;
  final String semanticsLabel;
  final double size;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: d.paper,
        borderRadius: BorderRadius.circular(22),
        boxShadow: deskRaisedShadow(d),
      ),
      child: Semantics(
        label: semanticsLabel,
        image: true,
        child: ExcludeSemantics(
          child: PrettyQrView.data(
            data: data,
            errorCorrectLevel: QrErrorCorrectLevel.M,
            decoration: PrettyQrDecoration(
              shape: PrettyQrSmoothSymbol(color: d.paperInk, roundFactor: 0.3),
              quietZone: kQrQuietZone,
            ),
          ),
        ),
      ),
    );
  }
}
