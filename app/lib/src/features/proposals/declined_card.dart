import 'package:material_ui/material_ui.dart';

import '../../core/layout/mobile/seen_gate.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../desktop/desk_dial.dart' show DeskTone;
import '../../desktop/desk_document.dart' show DeskNext;
import '../../desktop/desktop_kit.dart';
import '../payments/payment_widgets.dart' show AlertCard, InfoStrip;
import 'objection_words.dart';

class SayNoButtons extends StatelessWidget {
  const SayNoButtons({super.key, required this.decline, required this.onWarn});
  final Widget? decline;
  final VoidCallback? onWarn;

  @override
  Widget build(BuildContext context) {
    final decline = this.decline;
    final isBeside =
        decline != null && onWarn != null && !ZafeScreen.largeText(context);
    final warn = onWarn == null
        ? null
        : AppButton(
            expand: true,
            variant: AppButtonVariant.secondary,
            leading: isBeside ? null : const AppIcon(AppIcons.share, size: 20),
            onPressed: onWarn,
            child: const Text(kWarnOthers),
          );
    if (isBeside) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 2, child: decline),
          const SizedBox(width: AppSpacing.xs),
          Expanded(flex: 3, child: warn!),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?decline,
        if (decline != null && warn != null)
          const SizedBox(height: AppSpacing.xs),
        ?warn,
      ],
    );
  }
}

class SayNoStrip extends StatelessWidget {
  const SayNoStrip(this.words, {super.key, this.lifted = true});
  final SayNoWords? words;
  final bool lifted;

  @override
  Widget build(BuildContext context) {
    final words = this.words;
    if (words == null) return const SizedBox.shrink();
    final (:title, :body) = words;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: MustSee(
        what: words,
        child: isDesktopPlatform
            ? DeskNext(
                title,
                body: body,
                icon: DeskIcons.signers,
                lifted: lifted,
              )
            : InfoStrip(title, body: body, icon: AppIcons.users),
      ),
    );
  }
}

class DeclinedCard extends StatelessWidget {
  const DeclinedCard(this.words, {super.key});
  final DeclinedWords? words;

  @override
  Widget build(BuildContext context) {
    final words = this.words;
    if (words == null) return const SizedBox.shrink();
    final (:title, :body, :byOthers) = words;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.s),
      child: MustSee(
        what: words,
        child: isDesktopPlatform
            ? DeskNext(
                title,
                body: body,
                icon: byOthers ? DeskIcons.warn : DeskIcons.cross,
                tone: byOthers ? DeskTone.warn : DeskTone.calm,
                lifted: true,
              )
            : byOthers
            ? AlertCard(title, body: body)
            : InfoStrip(title, body: body, icon: AppIcons.cross),
      ),
    );
  }
}
