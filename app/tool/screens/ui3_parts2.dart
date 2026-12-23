import 'dart:math' as math;

import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:zafe/src/core/layout/mobile/mobile_top_nav.dart';
import 'package:zafe/src/core/theme/app_theme.dart';
import 'package:zafe/src/core/widgets/app_button.dart';
import 'package:zafe/src/core/widgets/app_icon.dart';
import 'package:zafe/src/core/widgets/mobile/zafe_detail.dart';
import 'package:zafe/src/features/proposals/proposal_timeline.dart';

import 'ui3_parts.dart';

const nb = '\u00a0';
const payeeFull = 'u1k3v8m$nb....${nb}f6d8s0a';
const expiresDay =
    'Sat, Dec$nb'
    '26';

class WaitRing extends StatelessWidget {
  const WaitRing(this.fraction, {super.key, this.size = 20});
  final double fraction;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: CustomPaint(
      painter: _RingPainter(fraction, context.colors.icon.brand),
    ),
  );
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.fraction, this.color);
  final double fraction;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(1);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      paint..color = color.withValues(alpha: 0.28),
    );
    canvas.drawArc(
      rect,
      -math.pi / 2,
      math.pi * 2 * fraction,
      false,
      paint..color = color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.fraction != fraction || old.color != color;
}

class NextLine extends StatelessWidget {
  const NextLine(
    this.title, {
    super.key,
    this.body,
    this.ring,
    this.icon = AppIcons.time,
    this.onCard = false,
  });
  final String title;
  final String? body;
  final double? ring;
  final String icon;
  final bool onCard;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final card = colors.vaultCard;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: ring != null
              ? WaitRing(ring!)
              : AppIcon(
                  icon,
                  size: 20,
                  color: onCard ? card.textSecondary : colors.icon.regular,
                ),
        ),
        const SizedBox(width: AppSpacing.s),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: AppTypography.labelLarge.copyWith(
                  color: onCard ? card.text : colors.text.accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (body != null) ...[
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  body!,
                  style: AppTypography.bodySmall.copyWith(
                    color: onCard ? card.textSecondary : colors.text.secondary,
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

class Strip extends StatelessWidget {
  const Strip(this.title, {super.key, this.body, this.ring, this.icon});
  final String title;
  final String? body;
  final double? ring;
  final String? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(
      horizontal: AppSpacing.sm,
      vertical: AppSpacing.s,
    ),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(AppRadii.large),
      border: Border.all(color: context.colors.border.medium),
    ),
    child: NextLine(title, body: body, ring: ring, icon: icon ?? AppIcons.time),
  );
}

class Alert extends StatelessWidget {
  const Alert(this.title, {super.key, this.body, this.chevron = false});
  final String title;
  final String? body;
  final bool chevron;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.s,
      ),
      decoration: BoxDecoration(
        color: colors.background.ground,
        borderRadius: BorderRadius.circular(AppRadii.large),
        border: Border.all(color: colors.border.subtleOpacity, width: 1.5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: AppIcon(
              AppIcons.warning,
              size: 20,
              color: colors.icon.warning,
              patina: colors.icon.warning,
            ),
          ),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (body != null) ...[
                  const SizedBox(height: AppSpacing.xxs),
                  Text(
                    body!,
                    style: AppTypography.bodySmall.copyWith(
                      color: colors.text.secondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (chevron)
            AppIcon(
              AppIcons.chevronForward,
              size: 16,
              color: colors.icon.muted,
            ),
        ],
      ),
    );
  }
}

class ToChip extends StatelessWidget {
  const ToChip({super.key, this.onCard = false, this.first = false});
  final bool onCard;
  final bool first;

  static const whole =
      'u1k3v8m2 q9x7h5f4 d6s8a0p2 o4i6u8y0 t2r4e6w8 q0z9x7c5 v3b1n2m4 l6k8j0h2 g4f6d8s0a';

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final card = colors.vaultCard;
    return Column(
      crossAxisAlignment: onCard
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.s,
            vertical: AppSpacing.xs,
          ),
          decoration: BoxDecoration(
            color: onCard ? card.chip : colors.background.neutralSubtleOpacity,
            borderRadius: BorderRadius.circular(AppRadii.medium),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(
                AppIcons.shieldKeyhole,
                size: 14,
                color: colors.icon.brand,
              ),
              const SizedBox(width: AppSpacing.xxs),
              Flexible(
                child: Text(
                  first ? 'To $whole' : 'To u1k3v8m$nb....${nb}f6d8s0a',
                  style: AppTypography.codeSmall.copyWith(
                    color: onCard ? card.text : colors.text.accent,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.xxs),
              AppIcon(
                AppIcons.chevronForward,
                size: 14,
                color: colors.icon.muted,
              ),
            ],
          ),
        ),
        if (first) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            'First payment to this address',
            style: AppTypography.bodySmall.copyWith(color: colors.text.warning),
          ),
        ],
      ],
    );
  }
}

class Hero2 extends StatelessWidget {
  const Hero2({
    super.key,
    this.label = 'Payment',
    this.amount = '80.00',
    this.struck = false,
    this.next,
    this.chip = true,
  });
  final String label;
  final String amount;
  final bool struck;
  final Widget? next;
  final bool chip;

  @override
  Widget build(BuildContext context) {
    final card = context.colors.vaultCard;
    final alpha = struck ? 0.55 : 1.0;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 16, 18),
      decoration: BoxDecoration(
        color: card.background,
        borderRadius: BorderRadius.circular(AppRadii.large),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AppIcon(
                AppIcons.zcashCurrency,
                size: 18,
                color: card.textSecondary,
              ),
              const SizedBox(width: AppSpacing.xs),
              Text(
                label,
                style: AppTypography.labelMedium.copyWith(
                  color: card.textSecondary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: amount,
                    style: AppTypography.hero.copyWith(
                      color: card.text.withValues(alpha: alpha),
                      decoration: struck
                          ? TextDecoration.lineThrough
                          : TextDecoration.none,
                      decorationColor: card.text.withValues(alpha: 0.55),
                    ),
                  ),
                  TextSpan(
                    text: ' $kTicker',
                    style: AppTypography.heroTicker.copyWith(
                      color: card.ticker.withValues(alpha: alpha),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (next != null) ...[const SizedBox(height: AppSpacing.sm), next!],
          if (chip) ...[
            const SizedBox(height: AppSpacing.sm),
            const ToChip(onCard: true),
          ],
        ],
      ),
    );
  }
}

class Screen2 extends StatelessWidget {
  const Screen2({
    super.key,
    required this.title,
    required this.children,
    this.bottom = const [],
    this.keepPinned = false,
  });
  final String title;
  final List<Widget> children;
  final List<Widget> bottom;
  final bool keepPinned;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    final block = bottom.isEmpty
        ? null
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: bottom,
          );
    return Scaffold(
      backgroundColor: colors.background.window,
      body: SafeArea(
        child: Column(
          children: [
            MobileTopNav.back(
              title: title,
              onBack: () {},
              titleMaxLines: scale > 1.3 ? 2 : 1,
              height: scale > 1.3 ? 132 : 72,
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final pinned =
                      block != null &&
                      (keepPinned || box.maxHeight >= 360 * scale);
                  return Column(
                    children: [
                      Expanded(
                        child: Stack(
                          children: [
                            ListView(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                12,
                                16,
                                24,
                              ),
                              children: [
                                ...children,
                                if (block != null && !pinned) ...[
                                  const SizedBox(height: AppSpacing.md),
                                  block,
                                ],
                              ],
                            ),
                            if (pinned)
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                height: 24,
                                child: IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          colors.background.window.withValues(
                                            alpha: 0,
                                          ),
                                          colors.background.window,
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (pinned)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: block,
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class History extends StatelessWidget {
  const History(this.steps, {super.key});
  final List<TimelineStep> steps;

  @override
  Widget build(BuildContext context) => ProposalTimeline(steps: steps);
}

class Quiet extends StatelessWidget {
  const Quiet(this.label, {super.key, this.icon, this.onPressed});
  final String label;
  final String? icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: context.colors.border.medium),
    ),
    child: AppButton(
      expand: true,
      variant: AppButtonVariant.secondary,
      onPressed: onPressed ?? () {},
      leading: icon == null ? null : AppIcon(icon!, size: 20),
      child: Text(label),
    ),
  );
}

class PaymentPage2 extends StatelessWidget {
  const PaymentPage2({
    super.key,
    required this.title,
    this.amount = '80.00',
    this.struck = false,
    this.next,
    this.alert,
    this.steps = const [],
    this.rows = const [],
    this.bottom = const [],
    this.keepPinned = false,
  });
  final String title;
  final String amount;
  final bool struck;
  final Widget? next;
  final Widget? alert;
  final List<TimelineStep> steps;
  final List<Widget> rows;
  final List<Widget> bottom;
  final bool keepPinned;

  @override
  Widget build(BuildContext context) => Screen2(
    title: title,
    bottom: bottom,
    keepPinned: keepPinned,
    children: [
      Hero2(amount: amount, struck: struck, next: next),
      if (alert != null) ...[gapS, alert!],
      if (steps.isNotEmpty) ...[gapM, History(steps)],
      if (rows.isNotEmpty) ...[gapM, Rows(rows)],
    ],
  );
}

const message = DetailRow(label: 'Message', value: 'Q1 grants');
const fee = DetailRow(label: 'Network fee', value: '0.0001 $kTicker');
const holds = DetailRow(label: 'Holds', value: '100 $kTicker (80 + 20 change)');

Future<bool> showCancelConfirm(
  BuildContext context, {
  required String body,
}) async {
  final appTheme = context.appTheme;
  final ok = await showDialog<bool>(
    context: context,
    barrierColor: context.colors.background.neutralScrim,
    builder: (dialog) => AppTheme(
      data: appTheme,
      child: CancelConfirmCard(
        body: body,
        onConfirm: () => Navigator.of(dialog).pop(true),
        onKeep: () => Navigator.of(dialog).pop(false),
      ),
    ),
  );
  return ok ?? false;
}

class CancelConfirmCard extends StatelessWidget {
  const CancelConfirmCard({
    super.key,
    required this.body,
    this.onConfirm,
    this.onKeep,
  });

  final String body;
  final VoidCallback? onConfirm;
  final VoidCallback? onKeep;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Dialog(
      backgroundColor: colors.background.base,
      surfaceTintColor: const Color(0x00000000),
      insetPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.md,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xLarge),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.sm,
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.sm,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Cancel this payment?',
                      style: AppTypography.bodyLarge.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colors.text.accent,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      body,
                      style: AppTypography.bodyMedium.copyWith(
                        color: colors.text.secondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            AppButton(
              expand: true,
              variant: AppButtonVariant.destructive,
              onPressed: onConfirm,
              child: const Text('Cancel payment'),
            ),
            const SizedBox(height: AppSpacing.xs),
            AppButton(
              expand: true,
              variant: AppButtonVariant.ghost,
              onPressed: onKeep,
              child: const Text('Keep it'),
            ),
          ],
        ),
      ),
    );
  }
}
