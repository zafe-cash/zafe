import 'dart:async';

import 'package:material_ui/material_ui.dart'
    show Dialog, DialogRoute, showDialog;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/desktop_dialog.dart';
import '../layout/mobile/seen_gate.dart';
import '../security/desktop_secrets.dart' show isDesktopPlatform;
import '../theme/app_theme.dart';
import 'action_button.dart' show ActionButton;
import 'app_loading_icon.dart';
import 'app_button.dart';
import 'app_icon.dart';

Future<bool> showAppConfirm(
  BuildContext context, {
  required String title,
  required String body,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  bool destructive = true,
}) async {
  if (isDesktopPlatform) {
    return showDeskConfirm(
      context,
      title: title,
      body: body,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
      destructive: destructive,
    );
  }
  final appTheme = context.appTheme;
  ProviderContainer? container;
  try {
    container = ProviderScope.containerOf(context, listen: false);
  } on StateError {
    container = null;
  }
  final ok = await showDialog<bool>(
    context: context,
    barrierColor: context.colors.background.neutralScrim,
    builder: (dialog) {
      final card = AppTheme(
        data: appTheme,
        child: AppConfirmCard(
          title: title,
          body: body,
          confirmLabel: confirmLabel,
          cancelLabel: cancelLabel,
          destructive: destructive,
          onConfirm: () => Navigator.of(dialog).pop(true),
          onCancel: () => Navigator.of(dialog).pop(false),
        ),
      );
      return container == null
          ? card
          : UncontrolledProviderScope(container: container, child: card);
    },
  );
  return ok ?? false;
}

Future<T> showAppWait<T>(
  BuildContext context,
  String label,
  Future<T> work,
) async {
  if (isDesktopPlatform) {
    final navigator = Navigator.of(context, rootNavigator: true);
    BuildContext? dialog;
    unawaited(
      showDeskDialog<void>(
        context,
        dismissible: false,
        builder: (inside) {
          dialog = inside;
          return DeskDialog(title: label, actions: const []);
        },
      ),
    );
    try {
      return await work;
    } finally {
      final route = dialog == null ? null : ModalRoute.of(dialog!);
      if (route != null && route.isActive) navigator.removeRoute(route);
    }
  }
  final appTheme = context.appTheme;
  final colors = context.colors;
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: colors.background.neutralScrim,
    builder: (_) => PopScope(
      canPop: false,
      child: AppTheme(
        data: appTheme,
        child: Dialog(
          backgroundColor: colors.background.base,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Row(
              children: [
                AppLoadingIcon(size: 24, color: colors.icon.muted),
                const SizedBox(width: AppSpacing.s),
                Expanded(
                  child: Text(
                    label,
                    style: AppTypography.labelLarge.copyWith(
                      color: colors.text.accent,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  unawaited(navigator.push(route));
  try {
    return await work;
  } finally {
    if (route.isActive) navigator.removeRoute(route);
  }
}

class AppConfirmCard extends StatelessWidget {
  const AppConfirmCard({
    super.key,
    required this.title,
    required this.body,
    required this.confirmLabel,
    this.cancelLabel = 'Cancel',
    this.destructive = true,
    this.onConfirm,
    this.onCancel,
  });

  final String title;
  final String body;
  final String confirmLabel;
  final String cancelLabel;
  final bool destructive;
  final VoidCallback? onConfirm;
  final VoidCallback? onCancel;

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
                        if (destructive) ...[
                          Align(
                            alignment: Alignment.centerLeft,
                            child: AppIcon(
                              AppIcons.warning,
                              size: 24,
                              color: colors.icon.destructive,
                              patina: colors.icon.destructive,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.s),
                        ],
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
              if (destructive)
                DestructiveButton(label: confirmLabel, onPressed: onConfirm)
              else
                AppButton(
                  expand: true,
                  onPressed: onConfirm,
                  child: Text(confirmLabel),
                ),
              const SizedBox(height: AppSpacing.xs),
              AppButton(
                expand: true,
                variant: AppButtonVariant.ghost,
                onPressed: onCancel,
                child: Text(cancelLabel),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class DestructiveButton extends StatelessWidget {
  const DestructiveButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final gate = SeenGate.watch(context);
    final rest = gate != null && !gate.allSeen;
    return AppButton(
      expand: true,
      variant: AppButtonVariant.destructive,
      leading: rest && !gate.restIsAbove
          ? const AppIcon(AppIcons.arrowDown, size: 20)
          : null,
      onPressed: onPressed == null
          ? null
          : () => gate == null || gate.readyToCommit()
                ? onPressed!()
                : unawaited(gate.showRest()),
      child: Text(rest ? ActionButton.seeRest : label),
    );
  }
}
