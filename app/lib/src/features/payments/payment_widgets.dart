import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/config/network_config.dart';
import '../../core/errors/zafe_error_copy.dart';
import '../../core/formatting/member_label.dart';
import '../../core/layout/mobile/seen_gate.dart';
import '../../core/widgets/app_confirm.dart' show DestructiveButton;
import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../core/security/unlock_act.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_loading_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../../desktop/desktop_dialog.dart' show showDeskConfirm;
import 'payee_words.dart';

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

const kPublicVaultNote =
    'Anyone with the address can see the balance and payments.';

class InfoStrip extends StatelessWidget {
  const InfoStrip(this.title, {super.key, this.body, this.ring, this.icon});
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

class AlertCard extends StatelessWidget {
  const AlertCard(
    this.title, {
    super.key,
    this.body,
    this.onTap,
    this.urgent = false,
    this.below,
  });
  final Widget? below;
  final String title;
  final String? body;
  final bool urgent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final card = Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.s,
      ),
      decoration: BoxDecoration(
        color: urgent
            ? colors.background.destructiveSubtle
            : colors.background.ground,
        borderRadius: BorderRadius.circular(AppRadii.large),
        border: Border.all(
          color: urgent
              ? colors.border.destructive
              : colors.border.subtleOpacity,
          width: 1.5,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: AppIcon(
              AppIcons.warning,
              size: 20,
              color: urgent ? colors.icon.destructive : colors.icon.warning,
              patina: urgent ? colors.icon.destructive : colors.icon.warning,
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
                      color: urgent
                          ? colors.text.accent
                          : colors.text.secondary,
                    ),
                  ),
                ],
                if (below != null) ...[
                  const SizedBox(height: AppSpacing.s),
                  below!,
                ],
              ],
            ),
          ),
          if (onTap != null)
            AppIcon(
              AppIcons.chevronForward,
              size: 16,
              color: colors.icon.muted,
            ),
        ],
      ),
    );
    return MustSee(
      what: (title, body),
      child: onTap == null ? card : AppTappable(onTap: onTap!, child: card),
    );
  }
}

class PaymentMessage extends StatelessWidget {
  const PaymentMessage(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => MustSee(
    what: text,
    child: Text(
      '"$text"',
      textAlign: TextAlign.center,
      style: AppTypography.bodyMedium.copyWith(
        color: context.colors.text.accent,
      ),
    ),
  );
}

class LookalikeCard extends StatelessWidget {
  const LookalikeCard(this.warning, {super.key});
  final LookalikeWarning warning;

  @override
  Widget build(BuildContext context) {
    return AlertCard(
      warning.title,
      body: warning.body,
      below: LookalikeEnds(warning),
    );
  }
}

class LookalikeEnds extends StatelessWidget {
  const LookalikeEnds(this.warning, {super.key});
  final LookalikeWarning warning;

  @override
  Widget build(BuildContext context) {
    final info = warning.info;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _AddressEnds(
          label: warning.knownLabel,
          beginning: info.beginningThere,
          start: [for (final x in info.start) (x.there, x.isSame)],
          end: [for (final x in info.end) (x.there, x.isSame)],
        ),
        const SizedBox(height: AppSpacing.xs),
        _AddressEnds(
          label: warning.thisLabel,
          beginning: info.beginningHere,
          start: [for (final x in info.start) (x.here, x.isSame)],
          end: [for (final x in info.end) (x.here, x.isSame)],
        ),
      ],
    );
  }
}

class _AddressEnds extends StatelessWidget {
  const _AddressEnds({
    required this.label,
    required this.beginning,
    required this.start,
    required this.end,
  });
  final String label;
  final String beginning;
  final List<(String, bool)> start;
  final List<(String, bool)> end;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final same = AppTypography.codeSmall.copyWith(color: colors.text.secondary);
    final differs = same.copyWith(
      color: colors.text.warning,
      fontWeight: FontWeight.w500,
      decoration: TextDecoration.underline,
      decorationColor: colors.text.warning,
    );
    TextSpan piece((String, bool) x) =>
        TextSpan(text: x.$1, style: x.$2 ? same : differs);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AppTypography.bodySmall.copyWith(color: colors.text.accent),
        ),
        Text.rich(
          TextSpan(
            style: same,
            children: [
              TextSpan(text: beginning),
              for (final x in start) piece(x),
              const TextSpan(text: '… …'),
              for (final x in end) piece(x),
            ],
          ),
        ),
      ],
    );
  }
}

class PayeeChip extends StatelessWidget {
  const PayeeChip({
    super.key,
    required this.address,
    required this.onTap,
    this.recipients = 1,
    this.isPublic,
    this.onCard = false,
    this.firstPayment,
    this.paidBefore,
    this.full = false,
  });
  final String? paidBefore;
  final String address;
  final VoidCallback onTap;
  final int recipients;
  final bool? isPublic;
  final bool onCard;
  final String? firstPayment;
  final bool full;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final card = colors.vaultCard;
    final text = recipients > 1
        ? 'To $recipients recipients'
        : full
        ? 'To ${groupedAddress(address)}'
        : 'To ${compactAddress(address).replaceAll(' ', '\u00a0')}';
    return Column(
      crossAxisAlignment: onCard
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        MustSee(
          what: (address, recipients),
          child: AppTappable(
            semanticsLabel: recipients == 1 ? 'Show the full address' : null,
            onTap: recipients == 1 ? onTap : null,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.s,
                vertical: AppSpacing.xs,
              ),
              decoration: BoxDecoration(
                color: onCard
                    ? card.chip
                    : colors.background.neutralSubtleOpacity,
                borderRadius: BorderRadius.circular(AppRadii.medium),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isPublic ?? false) ...[
                    AppIcon(AppIcons.eye, size: 14, color: colors.icon.brand),
                    const SizedBox(width: AppSpacing.xxs),
                  ],
                  Flexible(
                    child: Text(
                      text,
                      style: AppTypography.codeSmall.copyWith(
                        color: onCard ? card.text : colors.text.accent,
                      ),
                    ),
                  ),
                  if (recipients == 1) ...[
                    const SizedBox(width: AppSpacing.xxs),
                    AppIcon(
                      AppIcons.chevronForward,
                      size: 14,
                      color: colors.icon.muted,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (firstPayment case final text?) ...[
          const SizedBox(height: AppSpacing.xs),
          MustSee(
            what: address,
            clearance: 12,
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: AppTypography.labelLarge.copyWith(
                color: colors.text.warning,
              ),
            ),
          ),
        ] else if (paidBefore case final text?) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            text,
            textAlign: TextAlign.center,
            style: AppTypography.bodySmall.copyWith(
              color: colors.text.secondary,
            ),
          ),
        ],
      ],
    );
  }
}

class PaymentHero extends StatelessWidget {
  const PaymentHero({
    super.key,
    required this.amountText,
    this.label = 'Payment',
    this.struck = false,
    this.next,
    this.chip,
  });
  final String label;
  final String amountText;
  final bool struck;
  final Widget? next;
  final Widget? chip;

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
          Semantics(
            container: true,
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
                    Flexible(
                      child: Text(
                        label,
                        style: AppTypography.labelMedium.copyWith(
                          color: card.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.s),
                MustSee(
                  what: amountText,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: amountText,
                            style: AppTypography.hero.copyWith(
                              color: card.text.withValues(alpha: alpha),
                              decoration: struck
                                  ? TextDecoration.lineThrough
                                  : TextDecoration.none,
                              decorationColor: card.text.withValues(
                                alpha: 0.55,
                              ),
                            ),
                          ),
                          TextSpan(
                            text: ' $kZcashDefaultCurrencyTicker',
                            style: AppTypography.heroTicker.copyWith(
                              color: card.ticker.withValues(alpha: alpha),
                            ),
                          ),
                        ],
                      ),
                      maxLines: 1,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (next != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Semantics(container: true, child: next),
          ],
          if (chip != null) ...[const SizedBox(height: AppSpacing.sm), chip!],
        ],
      ),
    );
  }
}

class PageNote extends StatelessWidget {
  const PageNote(this.text, {super.key, this.warning = false});
  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) => Text(
    text,
    textAlign: TextAlign.center,
    style: AppTypography.bodySmall.copyWith(
      color: warning
          ? context.colors.text.warning
          : context.colors.text.secondary,
    ),
  );
}

Future<bool> showCancelConfirm(
  BuildContext context, {
  required String body,
  String title = 'Cancel this payment?',
  String confirmLabel = 'Cancel payment',
  String? keepLabel,
  UnlockAct? about,
}) async {
  if (isDesktopPlatform) {
    return showDeskConfirm(
      context,
      title: title,
      body: body,
      confirmLabel: confirmLabel,
      cancelLabel: keepLabel ?? 'Keep it',
      about: about,
    );
  }
  final appTheme = context.appTheme;
  final ok = await showDialog<bool>(
    context: context,
    barrierColor: context.colors.background.neutralScrim,
    builder: (dialog) => AppTheme(
      data: appTheme,
      child: CancelConfirmCard(
        title: title,
        confirmLabel: confirmLabel,
        keepLabel: keepLabel,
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
    this.title = 'Cancel this payment?',
    this.confirmLabel = 'Cancel payment',
    this.keepLabel,
    this.onConfirm,
    this.onKeep,
  });

  final String title;
  final String confirmLabel;
  final String? keepLabel;
  final String body;
  final VoidCallback? onConfirm;
  final VoidCallback? onKeep;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SeenGate(
      child: Dialog(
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
                  child: MustSee(
                    what: body,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          title,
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
              ),
              const SizedBox(height: AppSpacing.md),
              DestructiveButton(label: confirmLabel, onPressed: onConfirm),
              const SizedBox(height: AppSpacing.xs),
              AppButton(
                expand: true,
                variant: AppButtonVariant.ghost,
                onPressed: onKeep,
                child: Text(keepLabel ?? 'Keep it'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AskThenActButton extends StatefulWidget {
  const AskThenActButton({
    super.key,
    required this.label,
    required this.ask,
    required this.act,
    this.variant = AppButtonVariant.secondary,
    this.doneLabel,
  });

  final String label;
  final Future<bool> Function() ask;
  final Future<bool> Function() act;
  final AppButtonVariant variant;
  final String? doneLabel;

  @override
  State<AskThenActButton> createState() => _AskThenActButtonState();
}

enum _AskPhase { idle, asking, busy, done }

class _AskThenActButtonState extends State<AskThenActButton> {
  _AskPhase _phase = _AskPhase.idle;
  String? _error;

  Future<void> _run() async {
    if (_phase != _AskPhase.idle) return;
    _phase = _AskPhase.asking;
    final yes = await widget.ask();
    if (!mounted) return;
    if (!yes) {
      _phase = _AskPhase.idle;
      return;
    }
    setState(() {
      _phase = _AskPhase.busy;
      _error = null;
    });
    var ok = false;
    String? error;
    try {
      ok = await widget.act();
    } catch (e) {
      ok = false;
      error = zafeErrorMessage(e, fallback: 'That didn\'t work. Try again.');
    }
    if (!mounted) return;
    if (!ok || widget.doneLabel == null) {
      setState(() {
        _phase = _AskPhase.idle;
        _error = error;
      });
      return;
    }
    setState(() => _phase = _AskPhase.done);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (mounted) setState(() => _phase = _AskPhase.idle);
  }

  @override
  Widget build(BuildContext context) {
    final busy = _phase == _AskPhase.busy;
    final done = _phase == _AskPhase.done;
    final button = AppButton(
      expand: true,
      variant: widget.variant,
      leading: busy
          ? AppLoadingIcon(size: 20, color: context.colors.icon.muted)
          : done
          ? const AppIcon(AppIcons.check, size: 20)
          : null,
      onPressed: _run,
      child: Text(done ? widget.doneLabel! : widget.label),
    );
    final error = _error;
    if (error == null) return button;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageNote(error, warning: true),
        const SizedBox(height: AppSpacing.xs),
        button,
      ],
    );
  }
}
