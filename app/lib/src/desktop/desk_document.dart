import 'dart:math' as math;

import 'package:material_ui/material_ui.dart' hide StepState;

import '../core/layout/mobile/seen_gate.dart';
import '../core/theme/app_theme.dart';
import '../features/proposals/proposal_timeline.dart'
    show StepState, TimelineStep;
import 'desk_dial.dart';
import 'desk_scene.dart' show deskIsShort;
import 'desk_select.dart';
import 'desktop_kit.dart';
import 'desktop_page.dart';

const kDeskDocument = 720.0;

const _kCrumbRow = 48.0;

class DeskDocumentPage extends StatelessWidget {
  const DeskDocumentPage({
    super.key,
    required this.crumb,
    required this.child,
    this.bar,
    this.onBack,
    this.showBack = true,
    this.width = kDeskDocument,
    this.isCentered = false,
  });

  final String crumb;
  final Widget child;
  final Widget? bar;
  final VoidCallback? onBack;
  final bool showBack;
  final double width;
  final bool isCentered;

  @override
  Widget build(BuildContext context) {
    final padding = EdgeInsets.fromLTRB(
      40,
      (deskIsShort(context) ? 54 : 66) - _kCrumbRow,
      40,
      32,
    );
    return SeenGate(
      child: DeskPushedPage(
        title: crumb,
        onBack: onBack,
        showBack: showBack,
        barWidth: width,
        titleFocus: true,
        takesNote: true,
        bar: bar,
        child: Padding(
          padding: const EdgeInsets.only(top: _kCrumbRow),
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              primary: true,
              padding: padding,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: isCentered
                      ? math.max(0, box.maxHeight - padding.vertical)
                      : 0,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: width),
                    child: DeskPageNote.below(context, child),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class DeskTitle extends StatelessWidget {
  const DeskTitle({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Focus(autofocus: true, child: Semantics(header: true, child: child));
}

class DeskDocument extends StatelessWidget {
  const DeskDocument({
    super.key,
    required this.children,
    this.addresses = const [],
  });

  final List<Widget> children;
  final List<String> addresses;

  static EdgeInsets inset(BuildContext context) =>
      EdgeInsets.symmetric(horizontal: deskIsShort(context) ? 28 : 36);

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final short = deskIsShort(context);
    return Container(
      padding: EdgeInsets.fromLTRB(0, short ? 20 : 30, 0, short ? 22 : 30),
      decoration: BoxDecoration(
        color: d.surface,
        borderRadius: BorderRadius.circular(24),
        boxShadow: deskRaisedShadow(d),
      ),
      child: DeskSelectable(
        addresses: addresses,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

class DeskBlock extends StatelessWidget {
  const DeskBlock({super.key, required this.child, this.top = 0});

  final Widget child;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
    padding: DeskDocument.inset(context).copyWith(top: top),
    child: child,
  );
}

class DeskNext extends StatelessWidget {
  const DeskNext(
    this.title, {
    super.key,
    this.body,
    this.share,
    this.icon = DeskIcons.clock,
    this.tone = DeskTone.calm,
    this.onTap,
    this.trailing,
    this.lifted = false,
    this.below,
  });

  final Widget? below;
  final String title;
  final String? body;
  final double? share;
  final String icon;
  final DeskTone tone;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool lifted;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final share = this.share;
    final accent = switch (tone) {
      DeskTone.calm => null,
      DeskTone.warn => d.goldGlow,
      DeskTone.danger => d.destructiveText,
    };
    final base = lifted ? d.surface : d.window;
    final under = MediaQuery.textScalerOf(context).scale(10) > 14;
    Widget box(bool hover) => Container(
      padding: EdgeInsets.fromLTRB(16, share == null ? 14 : 10, 18, 12),
      decoration: BoxDecoration(
        color: accent == null ? base : Color.lerp(d.surface, accent, 0.1),
        borderRadius: BorderRadius.circular(lifted ? 22 : 16),
        boxShadow: lifted ? deskCardShadow(d) : null,
        border: accent == null
            ? null
            : Border.all(color: accent.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          if (share != null)
            DeskDial(size: 64, share: share)
          else
            DeskIconSeat(icon, tone: tone),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: DesktopType.section.copyWith(color: d.ink)),
                if (body case final text? when text.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      text,
                      style: DesktopType.body.copyWith(color: d.inkSecondary),
                    ),
                  ),
                if (below case final more?)
                  Padding(padding: const EdgeInsets.only(top: 10), child: more),
                if (trailing != null && under) ...[
                  const SizedBox(height: 10),
                  trailing!,
                ],
              ],
            ),
          ),
          if (trailing != null && !under) ...[
            const SizedBox(width: 16),
            trailing!,
          ],
          if (onTap != null) ...[
            const SizedBox(width: 12),
            DeskIcon(DeskIcons.forward, color: hover ? d.ink : d.muted),
          ],
        ],
      ),
    );
    return MustSee(
      what: (title, body),
      child: onTap == null
          ? Semantics(container: true, child: box(false))
          : DeskHover(
              semanticsLabel: [title, ?body].join('. '),
              onTap: onTap,
              radius: lifted ? 22 : 16,
              builder: (context, hover) => box(hover),
            ),
    );
  }
}

class DeskFact extends StatelessWidget {
  const DeskFact(this.label, this.value, {super.key, this.child});

  final String label;
  final String value;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final text = child ?? Text(value, textAlign: TextAlign.end);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: Text(
              label,
              style: DesktopType.body.copyWith(color: d.muted),
            ),
          ),
          const SizedBox(width: 24),
          Expanded(
            flex: 3,
            child: Align(
              alignment: Alignment.centerRight,
              child: DefaultTextStyle.merge(
                style: DesktopType.body.copyWith(color: d.ink),
                child: text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class DeskRule extends StatelessWidget {
  const DeskRule({super.key, this.top = 18, this.bottom = 6});

  final double top;
  final double bottom;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: top, bottom: bottom),
    child: ColoredBox(
      color: context.desk.line,
      child: const SizedBox(height: 1, width: double.infinity),
    ),
  );
}

class DeskHistory extends StatelessWidget {
  const DeskHistory({super.key, required this.steps});

  final List<TimelineStep> steps;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final step in steps)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(
                    top: MediaQuery.textScalerOf(context).scale(11) - 8,
                  ),
                  child: DeskIcon(
                    switch (step.state) {
                      StepState.done => DeskIcons.check,
                      StepState.current => DeskIcons.clock,
                      StepState.failed => DeskIcons.cross,
                    },
                    size: 16,
                    stroke: 2,
                    color: switch (step.state) {
                      StepState.done => d.brandText,
                      StepState.current => d.muted,
                      StepState.failed => d.destructiveText,
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: Text(
                    step.title,
                    style: DesktopType.body.copyWith(color: d.ink),
                  ),
                ),
                if (step.detail case final moment?) ...[
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 2,
                    child: Text(
                      moment,
                      textAlign: TextAlign.end,
                      style: DesktopType.body.copyWith(color: d.muted),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class DeskPoint extends StatelessWidget {
  const DeskPoint({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.tone = DeskTone.calm,
  });

  final String icon;
  final String title;
  final String body;
  final DeskTone tone;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DeskIconSeat(icon, tone: tone),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: DesktopType.bodyStrong.copyWith(color: d.ink),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: DesktopType.body.copyWith(color: d.inkSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
