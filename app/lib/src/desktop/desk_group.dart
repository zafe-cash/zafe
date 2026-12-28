import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import 'desk_scene.dart';
import 'desktop_frame.dart';
import 'desktop_kit.dart';
import 'desktop_page.dart';

class DeskColumnPage extends StatelessWidget {
  const DeskColumnPage({
    super.key,
    required this.title,
    required this.children,
    this.sub,
    this.bar,
    this.onBack,
  });

  final String title;
  final String? sub;
  final List<Widget> children;
  final Widget? bar;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return DeskPushedPage(
      title: DeskLocation.of(context)?.place?.label ?? 'Back',
      onBack: onBack,
      bar: bar,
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
                if (sub case final sub?) ...[
                  const SizedBox(height: 8),
                  Text(sub, style: DesktopType.lede.copyWith(color: d.muted)),
                ],
                const SizedBox(height: 18),
                ...children,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class DeskGroup extends StatelessWidget {
  const DeskGroup({super.key, this.title, required this.rows});

  final String? title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: DeskCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title case final title?)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: DesktopType.day.copyWith(color: d.muted),
                  ),
                ),
              ),
            ...rows,
          ],
        ),
      ),
    );
  }
}

class DeskRow extends StatelessWidget {
  const DeskRow({
    super.key,
    required this.label,
    this.value,
    this.valueColor,
    this.trailing,
    this.onTap,
    this.below,
  });

  final String label;
  final String? value;
  final Color? valueColor;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return DeskHover(
      semanticsLabel: [label, ?value].join(', '),
      onTap: onTap,
      builder: (context, hover) => Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: hover && onTap != null ? d.window : null,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LayoutBuilder(
              builder: (context, box) => Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: DesktopType.body.copyWith(color: d.ink),
                    ),
                  ),
                  if (value != null)
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: box.maxWidth * 0.6),
                      child: Text(
                        value!,
                        textAlign: TextAlign.end,
                        style: DesktopType.body.copyWith(
                          color: valueColor ?? d.muted,
                        ),
                      ),
                    ),
                  if (trailing != null) ...[
                    const SizedBox(width: 12),
                    trailing!,
                  ],
                ],
              ),
            ),
            if (below != null) ...[const SizedBox(height: 6), below!],
          ],
        ),
      ),
    );
  }
}

class DeskChoiceRow extends StatelessWidget {
  const DeskChoiceRow({
    super.key,
    required this.label,
    required this.isSelected,
    required this.onTap,
    this.value,
    this.valueColor,
  });

  final String label;
  final bool isSelected;
  final VoidCallback? onTap;
  final String? value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Semantics(
      selected: isSelected,
      child: DeskHover(
        semanticsLabel: [label, ?value].join(', '),
        onTap: onTap,
        builder: (context, hover) => Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: hover && onTap != null ? d.window : null,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 28,
                child: isSelected
                    ? Align(
                        alignment: Alignment.centerLeft,
                        child: DeskIcon(
                          DeskIcons.check,
                          size: 16,
                          color: d.brandText,
                        ),
                      )
                    : null,
              ),
              Expanded(
                child: Text(
                  label,
                  style: DesktopType.body.copyWith(color: d.ink),
                ),
              ),
              if (value case final value?) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    value,
                    textAlign: TextAlign.end,
                    style: DesktopType.body.copyWith(
                      color: valueColor ?? d.muted,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class DeskNothingHere extends StatelessWidget {
  const DeskNothingHere({
    super.key,
    required this.title,
    required this.body,
    this.action = 'Go to Home',
    this.path = '/home',
  });

  final String title;
  final String body;
  final String action;
  final String path;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return DeskPushedPage(
      title: DeskLocation.of(context)?.place?.label ?? 'Back',
      child: DeskArtScene(
        art: 'empty_ledger',
        maxWidth: 560,
        child: Column(
          children: [
            const SizedBox(height: 28),
            Semantics(
              header: true,
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: DesktopType.wordsTitle.copyWith(color: d.ink),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              body,
              textAlign: TextAlign.center,
              style: DesktopType.lede.copyWith(color: d.inkSecondary),
            ),
            const SizedBox(height: 24),
            DeskButton(
              label: action,
              kind: DeskButtonKind.secondary,
              onPressed: () => context.go(path),
            ),
          ],
        ),
      ),
    );
  }
}

class DeskLoading extends StatelessWidget {
  const DeskLoading({super.key});

  @override
  Widget build(BuildContext context) => DeskPushedPage(
    title: DeskLocation.of(context)?.place?.label ?? 'Back',
    child: const Center(child: DeskPulse()),
  );
}

class DeskPaymentNotFound extends StatelessWidget {
  const DeskPaymentNotFound({super.key});

  @override
  Widget build(BuildContext context) => const DeskNothingHere(
    title: 'Payment not found',
    body:
        'It may belong to another vault, or this computer is still catching up.',
    action: 'See all activity',
    path: '/activity',
  );
}

class DeskNarrow extends StatelessWidget {
  const DeskNarrow({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: child,
    ),
  );
}
