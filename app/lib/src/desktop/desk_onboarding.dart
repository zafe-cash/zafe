import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:vector_graphics/vector_graphics_compat.dart'
    show RenderingStrategy;

import '../core/theme/app_theme.dart';
import '../core/widgets/raster_scale.dart';
import 'desk_scene.dart' show kDeskShort;
import 'desktop_kit.dart';
import 'gradient_fill.dart';
import 'desktop_page.dart';

class DeskSplit extends StatelessWidget {
  const DeskSplit({
    super.key,
    required this.art,
    required this.child,
    this.onBack,
    this.artAlignment = Alignment.center,
    this.panelWidth = 440,
    this.showBack = true,
    this.muted = false,
    this.foot,
  });

  final String art;
  final Widget child;
  final VoidCallback? onBack;
  final Alignment artAlignment;
  final double panelWidth;
  final bool showBack;
  final bool muted;
  final Widget? foot;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final dark = context.appTheme == AppThemeData.dark;
    final back = onBack ?? () => deskBack(context);
    final picture = DeskRasterArt(
      asset: 'assets/illustrations/${art}_${dark ? 'dark' : 'light'}.svg',
      size: const Size(1080, 560),
      alignment: artAlignment,
    );
    return DeskEscape(
      onEscape: showBack ? back : null,
      child: Material(
        color: d.window,
        child: LayoutBuilder(
          builder: (context, box) {
            final narrow = box.maxWidth < 1100;
            final artWidth = box.maxWidth * (narrow ? 0.5 : 0.6);
            return Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: artWidth,
                  child: ExcludeSemantics(
                    child: muted ? DeskMutedArt(child: picture) : picture,
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: GradientFill(
                        LinearGradient(
                          stops: narrow
                              ? const [0.26, 0.41, 0.48]
                              : const [0.36, 0.51, 0.58],
                          colors: [
                            d.window.withValues(alpha: 0),
                            d.window.withValues(alpha: 0.9),
                            d.window,
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: narrow ? 32 : 56,
                  top: 0,
                  bottom: 0,
                  width: panelWidth,
                  child: switch (foot) {
                    null => SingleChildScrollView(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: box.maxHeight),
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 48),
                            child: child,
                          ),
                        ),
                      ),
                    ),
                    final foot => Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Flexible(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.only(top: 48, bottom: 8),
                            child: child,
                          ),
                        ),
                        Padding(
                          padding: EdgeInsets.only(
                            top: 14,
                            bottom: box.maxHeight < kDeskShort ? 24 : 48,
                          ),
                          child: foot,
                        ),
                      ],
                    ),
                  },
                ),
                if (showBack)
                  Positioned(left: 30, top: 30, child: DeskBackChip(back)),
              ],
            );
          },
        ),
      ),
    );
  }
}

class DeskBackChip extends StatelessWidget {
  const DeskBackChip(this.onBack, {super.key});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return DeskHover(
      semanticsLabel: 'Back',
      onTap: onBack,
      builder: (context, hover) => Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: hover ? d.window : d.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: d.line),
        ),
        alignment: Alignment.center,
        child: DeskIcon(DeskIcons.back, color: d.ink),
      ),
    );
  }
}

class DeskEscape extends StatelessWidget {
  const DeskEscape({super.key, required this.onEscape, required this.child});

  final VoidCallback? onEscape;
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
    autofocus: true,
    skipTraversal: true,
    onKeyEvent: (_, event) {
      final leave = onEscape;
      if (leave != null &&
          event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        leave();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: child,
  );
}

class DeskMutedArt extends StatelessWidget {
  const DeskMutedArt({super.key, required this.child});

  final Widget child;

  static const _grey = <double>[
    0.3307,
    0.6079,
    0.0614,
    0,
    0,
    0.1807,
    0.7579,
    0.0614,
    0,
    0,
    0.1807,
    0.6079,
    0.2114,
    0,
    0,
    0,
    0,
    0,
    0.8,
    0,
  ];

  @override
  Widget build(BuildContext context) =>
      ColorFiltered(colorFilter: const ColorFilter.matrix(_grey), child: child);
}

class DeskHeading extends StatelessWidget {
  const DeskHeading({super.key, required this.title, this.sub});

  final String title;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: DesktopType.wordsTitle.copyWith(color: d.ink),
          ),
        ),
        if (sub != null) ...[
          const SizedBox(height: 8),
          Text(sub!, style: DesktopType.lede.copyWith(color: d.muted)),
        ],
      ],
    );
  }
}

class DeskLabel extends StatelessWidget {
  const DeskLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 6),
    child: Text(
      text,
      style: DesktopType.body.copyWith(color: context.desk.inkSecondary),
    ),
  );
}

class DeskInput extends StatefulWidget {
  const DeskInput({
    super.key,
    required this.controller,
    this.focusNode,
    this.hint,
    this.onChanged,
    this.onSubmitted,
    this.mono = false,
    this.obscure = false,
    this.autofocus = false,
    this.trailing = const [],
    this.inputFormatters,
    this.invalid = false,
    this.enabled = true,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String? hint;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool mono;
  final bool obscure;
  final bool autofocus;
  final List<Widget> trailing;
  final List<TextInputFormatter>? inputFormatters;
  final bool invalid;
  final bool enabled;

  @override
  State<DeskInput> createState() => _DeskInputState();
}

class _DeskInputState extends State<DeskInput> {
  late final FocusNode _focus = widget.focusNode ?? FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_changed);
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _focus.removeListener(_changed);
    if (widget.focusNode == null) _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final focused = _focus.hasFocus;
    final edge = widget.invalid
        ? d.destructiveText
        : focused
        ? d.brandText
        : d.line;
    return Container(
      constraints: const BoxConstraints(minHeight: 46),
      padding: const EdgeInsets.only(left: 14, right: 6),
      decoration: BoxDecoration(
        color: d.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: edge, width: focused ? 1.5 : 1),
        boxShadow: focused
            ? [BoxShadow(color: edge.withValues(alpha: 0.14), spreadRadius: 4)]
            : null,
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: widget.controller,
              focusNode: _focus,
              enabled: widget.enabled,
              obscureText: widget.obscure,
              obscuringCharacter: '●',
              inputFormatters: widget.inputFormatters,
              onChanged: widget.onChanged,
              onSubmitted: widget.onSubmitted,
              cursorColor: d.brandText,
              style: (widget.mono ? DesktopType.monoShort : DesktopType.lede)
                  .copyWith(color: d.ink),
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: widget.hint,
                hintStyle: DesktopType.lede.copyWith(color: d.muted),
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
          for (final t in widget.trailing) ...[const SizedBox(width: 6), t],
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

class DeskChip extends StatelessWidget {
  const DeskChip(this.label, {super.key, this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return DeskHover(
      semanticsLabel: label,
      onTap: onTap,
      builder: (context, hover) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: hover ? d.line : d.surfaceSunk,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: DesktopType.bodyMedium.copyWith(color: d.inkSecondary),
        ),
      ),
    );
  }
}

class DeskStepperRow extends StatelessWidget {
  const DeskStepperRow({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    Widget step(String icon, int to, bool ok, String name) => DeskHover(
      semanticsLabel: name,
      onTap: ok ? () => onChanged(to) : null,
      builder: (context, hover) => Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: hover && ok ? d.line : d.surfaceSunk,
          borderRadius: BorderRadius.circular(9),
        ),
        alignment: Alignment.center,
        child: DeskIcon(
          icon,
          size: 14,
          color: ok ? d.ink : d.muted.withValues(alpha: 0.6),
        ),
      ),
    );
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      decoration: BoxDecoration(
        color: d.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: d.line),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: DesktopType.body.copyWith(color: d.ink)),
          ),
          step('<path d="M6 12h12"/>', value - 1, value > min, 'Fewer'),
          SizedBox(
            width: 36,
            child: Text(
              '$value',
              textAlign: TextAlign.center,
              style: DesktopType.section.copyWith(color: d.ink),
            ),
          ),
          step(DeskIcons.plus, value + 1, value < max, 'More'),
        ],
      ),
    );
  }
}

class DeskLink extends StatelessWidget {
  const DeskLink(this.label, {super.key, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return DeskHover(
      semanticsLabel: label,
      onTap: onTap,
      builder: (context, hover) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Text(
          label,
          style: DesktopType.bodyMedium.copyWith(
            color: d.brandText,
            decoration: hover ? TextDecoration.underline : null,
            decorationColor: d.brandText,
          ),
        ),
      ),
    );
  }
}

class DeskNote extends StatelessWidget {
  const DeskNote(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Semantics(
      liveRegion: true,
      child: Text(
        text,
        style: DesktopType.body.copyWith(color: color ?? context.desk.muted),
      ),
    ),
  );
}

class DeskWordGrid extends StatelessWidget {
  const DeskWordGrid({
    super.key,
    this.words,
    this.controllers,
    this.focusNodes,
    this.onChanged,
    this.hidden = const {},
  });

  final List<String>? words;
  final List<TextEditingController>? controllers;
  final List<FocusNode>? focusNodes;
  final ValueChanged<int>? onChanged;
  final Set<int> hidden;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return LayoutBuilder(
      builder: (context, box) {
        final columns =
            box.maxWidth / MediaQuery.textScalerOf(context).scale(1) < 300
            ? 2
            : 3;
        final w = (box.maxWidth - (columns - 1) * 8) / columns;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var i = 0; i < 12; i++)
              SizedBox(
                width: w,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 40),
                  padding: const EdgeInsets.only(left: 12, right: 8),
                  decoration: BoxDecoration(
                    color: d.surface,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: focusNodes != null && focusNodes![i].hasFocus
                          ? d.brandText
                          : d.line,
                      width: focusNodes != null && focusNodes![i].hasFocus
                          ? 1.5
                          : 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: MediaQuery.textScalerOf(context).scale(22),
                        child: Text(
                          '${i + 1}',
                          softWrap: false,
                          style: DesktopType.body.copyWith(color: d.muted),
                        ),
                      ),
                      Expanded(
                        child: controllers != null && !hidden.contains(i)
                            ? TextField(
                                controller: controllers![i],
                                focusNode: focusNodes?[i],
                                onChanged: (_) => onChanged?.call(i),
                                autocorrect: false,
                                enableSuggestions: false,
                                cursorColor: d.brandText,
                                style: DesktopType.bodyMedium.copyWith(
                                  color: d.ink,
                                ),
                                decoration: const InputDecoration(
                                  isCollapsed: true,
                                  border: InputBorder.none,
                                  contentPadding: EdgeInsets.symmetric(
                                    vertical: 10,
                                  ),
                                ),
                              )
                            : Text(
                                words == null || i >= words!.length
                                    ? ''
                                    : words![i],
                                style: DesktopType.bodyMedium.copyWith(
                                  color: d.ink,
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class DeskSteps extends StatelessWidget {
  const DeskSteps({super.key, required this.steps, required this.current});

  final List<String> steps;
  final int current;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final dot = MediaQuery.textScalerOf(context).scale(22);
    return Semantics(
      label: current < 0
          ? steps.join(', ')
          : current < steps.length
          ? 'Step ${current + 1} of ${steps.length}: ${steps[current]}'
          : 'All ${steps.length} steps done',
      child: ExcludeSemantics(
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            for (var i = 0; i < steps.length; i++) ...[
              if (i > 0) Container(width: 26, height: 1, color: d.line),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: dot,
                    height: dot,
                    decoration: BoxDecoration(
                      color: i < current ? d.primary.bg : d.surface,
                      shape: BoxShape.circle,
                      border: i < current
                          ? null
                          : Border.all(
                              color: i == current ? d.brandText : d.line,
                              width: i == current ? 2 : 1,
                            ),
                    ),
                    alignment: Alignment.center,
                    child: i < current
                        ? DeskIcon(
                            DeskIcons.check,
                            size: 12,
                            stroke: 2.6,
                            color: d.primary.label,
                          )
                        : Text(
                            '${i + 1}',
                            style: DesktopType.step.copyWith(
                              color: i == current ? d.brandText : d.muted,
                            ),
                          ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    steps[i],
                    style: DesktopType.bodyMedium.copyWith(
                      color: i == current ? d.ink : d.muted,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class DeskRasterArt extends StatelessWidget {
  const DeskRasterArt({
    super.key,
    required this.asset,
    required this.size,
    this.alignment = Alignment.center,
  });

  final String asset;
  final Size size;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => RasterScale(
      scale: math.max(box.maxWidth / size.width, box.maxHeight / size.height),
      child: SvgPicture.asset(
        asset,
        fit: BoxFit.cover,
        alignment: alignment,
        renderingStrategy: RenderingStrategy.raster,
      ),
    ),
  );
}
