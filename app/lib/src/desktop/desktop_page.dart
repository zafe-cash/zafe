import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../core/layout/mobile/seen_gate.dart' show SeenGate, MustSee;
import '../core/theme/app_theme.dart';
import 'desktop_frame.dart';
import 'desktop_kit.dart';

class DeskLegacyPage extends StatelessWidget {
  const DeskLegacyPage({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      ColoredBox(color: context.colors.background.window, child: child);
}

class DeskSubPage extends StatelessWidget {
  const DeskSubPage({
    super.key,
    required this.title,
    required this.children,
    this.bottom,
    this.onBack,
    this.showBack = true,
  });

  final String title;
  final List<Widget> children;
  final Widget? bottom;
  final VoidCallback? onBack;
  final bool showBack;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return DeskPushedPage(
      title: DeskLocation.of(context)?.place?.label ?? 'Back',
      onBack: onBack,
      showBack: showBack,
      child: Material(
        type: MaterialType.transparency,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(40, 70, 40, 60),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: DesktopType.pageTitle.copyWith(color: d.ink),
                    ),
                  ),
                  const SizedBox(height: 18),
                  ...children,
                  if (bottom != null) ...[
                    const SizedBox(height: 22),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 360),
                        child: bottom,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

void deskBack(BuildContext context) {
  final router = GoRouter.of(context);
  if (router.canPop()) {
    router.pop();
  } else {
    router.go(DeskLocation.of(context)?.place?.path ?? '/home');
  }
}

class DeskPage extends StatelessWidget {
  const DeskPage({
    super.key,
    required this.child,
    this.maxWidth = 880,
    this.padding = const EdgeInsets.fromLTRB(40, 44, 40, 60),
  });

  final Widget child;
  final double maxWidth;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.desk.window,
    child: SingleChildScrollView(
      padding: padding,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: child,
        ),
      ),
    ),
  );
}

class DeskPushedPage extends StatelessWidget {
  const DeskPushedPage({
    super.key,
    required this.title,
    required this.child,
    this.bar,
    this.barWidth = 720,
    this.onBack,
    this.showBack = true,
    this.titleFocus = false,
    this.takesNote = false,
  });

  final bool titleFocus;
  final bool takesNote;
  final String title;
  final Widget child;
  final Widget? bar;
  final double barWidth;
  final VoidCallback? onBack;
  final bool showBack;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final back = onBack ?? () => deskBack(context);
    final given = bar;
    final note = takesNote && given is DeskBarRow && _isLarge(context)
        ? given.pageNote
        : null;
    final shown = note == null ? given : (given! as DeskBarRow).withoutNote();
    return Focus(
      skipTraversal: true,
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (showBack &&
            event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          back();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: FocusScope(
        autofocus: true,
        child: Material(
          color: d.window,
          child: Column(
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: DeskPageNote(text: note, child: child),
                    ),
                    if (showBack)
                      Positioned(
                        left: 30,
                        top: 0,
                        height: 56,
                        child: Center(
                          child: DeskHover(
                            semanticsLabel: 'Back',
                            onTap: back,
                            builder: (context, hover) => Container(
                              constraints: const BoxConstraints(minHeight: 32),
                              padding: const EdgeInsets.fromLTRB(7, 4, 12, 4),
                              decoration: BoxDecoration(
                                color: hover ? d.window : d.surface,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: d.line),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  DeskIcon(DeskIcons.back, color: d.ink),
                                  const SizedBox(width: 8),
                                  Semantics(
                                    header: true,
                                    child: Text(
                                      title,
                                      style: DesktopType.body.copyWith(
                                        color: hover ? d.ink : d.inkSecondary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (shown != null)
                DeskBottomBar(
                  width: barWidth,
                  child: FocusTraversalGroup(child: shown),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

bool _isLarge(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(10) > 14;

class DeskPageNote extends InheritedWidget {
  const DeskPageNote({super.key, required this.text, required super.child});

  final String? text;

  static Widget below(BuildContext context, Widget child) {
    final text = context
        .dependOnInheritedWidgetOfExactType<DeskPageNote>()
        ?.text;
    if (text == null) return child;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        child,
        const SizedBox(height: 18),
        MustSee(
          what: text,
          child: Text(
            text,
            style: DesktopType.body.copyWith(color: context.desk.muted),
          ),
        ),
      ],
    );
  }

  @override
  bool updateShouldNotify(DeskPageNote old) => old.text != text;
}

class DeskBottomBar extends StatelessWidget {
  const DeskBottomBar({super.key, required this.child, this.width = 720});

  final Widget child;
  final double width;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          constraints: const BoxConstraints(minHeight: 84),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          decoration: BoxDecoration(
            color: d.glass,
            border: Border(top: BorderSide(color: d.line)),
          ),
          alignment: Alignment.center,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: width,
              maxHeight: MediaQuery.sizeOf(context).height * 0.45,
            ),
            child: SingleChildScrollView(child: child),
          ),
        ),
      ),
    );
  }
}

class DeskBarNote extends StatelessWidget {
  const DeskBarNote(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 320),
    child: Text(
      text,
      style: DesktopType.body.copyWith(color: color ?? context.desk.muted),
    ),
  );
}

class DeskOnceSeen extends StatelessWidget {
  const DeskOnceSeen({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

class DeskBarRow extends StatelessWidget {
  const DeskBarRow({
    super.key,
    this.note,
    this.total,
    this.actions = const [],
    this.noteColor,
  });

  final String? note;
  final String? total;
  final List<Widget> actions;
  final Color? noteColor;

  String? get pageNote => noteColor == null ? note : null;

  Widget? withoutNote() => total == null && actions.isEmpty
      ? null
      : DeskBarRow(total: total, actions: actions);

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final text = note == null && total == null
        ? null
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (total case final total?)
                Text(
                  total,
                  style: DesktopType.bodyStrong.copyWith(color: d.ink),
                ),
              if (note case final note?)
                Text(
                  note,
                  style: DesktopType.body.copyWith(color: noteColor ?? d.muted),
                ),
            ],
          );
    final isAllSeen = SeenGate.allSeenIn(context);
    final buttons = Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: [
        for (final action in actions)
          if (action is! DeskOnceSeen || isAllSeen) action,
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(1);
        if (box.maxWidth / scale < 620 && text != null && actions.isNotEmpty) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              text,
              const SizedBox(height: 10),
              Align(alignment: Alignment.centerRight, child: buttons),
            ],
          );
        }
        return Row(
          children: [
            if (text != null) Expanded(child: text) else const Spacer(),
            if (actions.isNotEmpty) ...[
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: math.max(
                    0,
                    box.maxWidth - (text == null ? 12 : 172 * scale),
                  ),
                ),
                child: buttons,
              ),
            ],
          ],
        );
      },
    );
  }
}

class DeskRoutePage<T> extends CustomTransitionPage<T> {
  const DeskRoutePage({super.key, required super.child})
    : super(
        transitionDuration: const Duration(milliseconds: 220),
        reverseTransitionDuration: const Duration(milliseconds: 160),
        transitionsBuilder: _rise,
      );

  static final _offset = Tween(
    begin: const Offset(0, 0.015),
    end: Offset.zero,
  ).chain(CurveTween(curve: Curves.easeOutCubic));

  static Widget _rise(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondary,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return FadeTransition(
      opacity: CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      ),
      child: SlideTransition(
        position: animation.drive(_offset),
        child: RepaintBoundary(child: child),
      ),
    );
  }
}
