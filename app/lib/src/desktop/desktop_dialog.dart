import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/layout/mobile/seen_gate.dart';
import '../core/security/unlock_act.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/action_button.dart' show ActionButton;
import 'desktop_kit.dart';

export 'desk_send_to_phone.dart' show showDeskSendToPhone;

Future<T?> showDeskDialog<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool dismissible = true,
  bool readable = false,
}) {
  final theme = context.appTheme;
  ProviderContainer? container;
  try {
    container = ProviderScope.containerOf(context, listen: false);
  } on StateError {
    container = null;
  }
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: dismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: const Color(0x00000000),
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 160),
    pageBuilder: (dialog, _, _) {
      final d = theme.colors.desktop;
      final body = AppTheme(
        data: theme,
        child: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: readable
                    ? ColoredBox(color: d.scrim)
                    : BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                        child: ColoredBox(color: d.scrim),
                      ),
              ),
            ),
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Builder(builder: builder),
              ),
            ),
          ],
        ),
      );
      return container == null
          ? body
          : UncontrolledProviderScope(container: container, child: body);
    },
    transitionBuilder: (context, animation, _, child) => FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
      child: ScaleTransition(
        scale: Tween(
          begin: 0.98,
          end: 1.0,
        ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOut)),
        child: child,
      ),
    ),
  );
}

class DeskDialog extends StatelessWidget {
  const DeskDialog({
    super.key,
    required this.title,
    this.body,
    this.content,
    this.art,
    this.warning = false,
    this.warningIcon = DeskIcons.warn,
    this.icon,
    this.iconTone = DeskDialogTone.brand,
    required this.actions,
    this.onEscape,
    this.onEnter,
    this.width = 480,
    this.grabFocus = true,
    this.centered = false,
  });

  final bool grabFocus;
  final bool centered;
  final String title;
  final String? body;
  final Widget? content;
  final Widget? art;
  final bool warning;
  final String warningIcon;
  final String? icon;
  final DeskDialogTone iconTone;
  final List<Widget> actions;
  final VoidCallback? onEscape;
  final VoidCallback? onEnter;
  final double width;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Focus(
      autofocus: grabFocus,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.escape && onEscape != null) {
          onEscape!();
          return KeyEventResult.handled;
        }
        final enter =
            event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter;
        if (enter && onEnter != null) {
          onEnter!();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Semantics(
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: title,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: d.surface,
              borderRadius: BorderRadius.circular(22),
              boxShadow: deskRaisedShadow(d),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Flexible(
                      child: DeskScrolls(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (art != null)
                              SizedBox(
                                height: 170,
                                child: ColoredBox(color: d.window, child: art),
                              ),
                            Padding(
                              padding: EdgeInsets.fromLTRB(
                                26,
                                warning || icon != null ? 26 : 22,
                                26,
                                0,
                              ),
                              child: MustSee(
                                what: body ?? title,
                                child: Column(
                                  crossAxisAlignment: centered
                                      ? CrossAxisAlignment.center
                                      : CrossAxisAlignment.start,
                                  children: [
                                    if (warning || icon != null) ...[
                                      _IconTile(
                                        icon: warning ? warningIcon : icon!,
                                        tone: warning
                                            ? DeskDialogTone.destructive
                                            : iconTone,
                                      ),
                                      const SizedBox(height: 14),
                                    ],
                                    Text(
                                      title,
                                      textAlign: centered
                                          ? TextAlign.center
                                          : null,
                                      style: DesktopType.dialogTitle.copyWith(
                                        color: d.ink,
                                      ),
                                    ),
                                    if (body != null) ...[
                                      const SizedBox(height: 8),
                                      Text(
                                        body!,
                                        textAlign: centered
                                            ? TextAlign.center
                                            : null,
                                        style: DesktopType.body.copyWith(
                                          color: d.inkSecondary,
                                        ),
                                      ),
                                    ],
                                    ?content,
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(26, 24, 26, 24),
                      child: Align(
                        heightFactor: 1,
                        alignment: centered
                            ? Alignment.center
                            : Alignment.centerRight,
                        child: Wrap(
                          alignment: centered
                              ? WrapAlignment.center
                              : WrapAlignment.end,
                          spacing: 10,
                          runSpacing: 10,
                          children: actions,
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
    );
  }
}

enum DeskDialogTone { brand, gold, destructive }

class _IconTile extends StatelessWidget {
  const _IconTile({required this.icon, required this.tone});

  final String icon;
  final DeskDialogTone tone;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final (ink, fill, mix) = switch (tone) {
      DeskDialogTone.brand => (d.brandText, d.brandText, 0.12),
      DeskDialogTone.gold => (d.goldText, d.goldGlow, 0.16),
      DeskDialogTone.destructive => (
        d.destructiveText,
        d.destructiveText,
        0.12,
      ),
    };
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: Color.lerp(d.surface, fill, mix),
        borderRadius: BorderRadius.circular(14),
      ),
      alignment: Alignment.center,
      child: DeskIcon(icon, color: ink),
    );
  }
}

Future<bool> showDeskConfirm(
  BuildContext context, {
  required String title,
  required String body,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  bool destructive = true,
  Widget? art,
  UnlockAct? about,
}) async {
  final ok = await showDeskDialog<bool>(
    context,
    readable: destructive,
    builder: (dialog) => DeskConfirm(
      title: title,
      body: body,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
      destructive: destructive,
      art: art,
      about: about,
      onConfirm: () => Navigator.of(dialog).pop(true),
      onCancel: () => Navigator.of(dialog).pop(false),
    ),
  );
  return ok ?? false;
}

class DeskConfirm extends StatelessWidget {
  const DeskConfirm({
    super.key,
    required this.title,
    required this.body,
    required this.confirmLabel,
    required this.cancelLabel,
    required this.destructive,
    required this.onConfirm,
    required this.onCancel,
    this.art,
    this.about,
  });

  final String title;
  final String body;
  final String confirmLabel;
  final String cancelLabel;
  final bool destructive;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;
  final Widget? art;
  final UnlockAct? about;

  @override
  Widget build(BuildContext context) => SeenGate(
    child: DeskDialog(
      title: title,
      body: body,
      content: about == null
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 14),
              child: _ActFacts(act: about!),
            ),
      art: art,
      warning: destructive,
      warningIcon: confirmLabel.startsWith('Remove')
          ? DeskIcons.trash
          : DeskIcons.warn,
      onEscape: onCancel,
      onEnter: destructive ? null : onConfirm,
      actions: [
        DeskButton(
          label: cancelLabel,
          kind: DeskButtonKind.secondary,
          keycap: 'Esc',
          onPressed: onCancel,
        ),
        if (destructive)
          _DestructiveDeskButton(label: confirmLabel, onPressed: onConfirm)
        else
          DeskButton(
            label: confirmLabel,
            keycap: 'Enter',
            onPressed: onConfirm,
          ),
      ],
    ),
  );
}

class _DestructiveDeskButton extends StatelessWidget {
  const _DestructiveDeskButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final gate = SeenGate.watch(context);
    final rest = gate != null && !gate.allSeen;
    return DeskButton(
      label: rest ? ActionButton.seeRest : label,
      kind: DeskButtonKind.destructive,
      leading: rest && !gate.restIsAbove ? DeskIcons.received : null,
      onPressed: () => gate == null || gate.readyToCommit()
          ? onPressed()
          : unawaited(gate.showRest()),
    );
  }
}

class DeskPasswordDialog extends StatefulWidget {
  const DeskPasswordDialog({
    super.key,
    required this.reason,
    required this.check,
    this.action = 'Confirm',
    this.act,
  });

  final UnlockAct? act;
  final String reason;
  final String action;
  final Future<bool> Function(String password) check;

  @override
  State<DeskPasswordDialog> createState() => _DeskPasswordDialogState();
}

class _DeskPasswordDialogState extends State<DeskPasswordDialog> {
  final _password = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _password.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_busy || _password.text.isEmpty) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    final ok = await widget.check(_password.text);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
      return;
    }
    _password.clear();
    setState(() {
      _busy = false;
      _problem = 'Wrong password';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  void _cancel() {
    if (!_busy) Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final act = widget.act;
    final cancels = widget.action == 'Cancel';
    return DeskDialog(
      title: act?.title ?? widget.reason,
      grabFocus: false,
      onEscape: _cancel,
      onEnter: () => unawaited(_confirm()),
      content: Padding(
        padding: const EdgeInsets.only(top: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (act != null) ...[
              _ActFacts(act: act),
              const SizedBox(height: 18),
            ],
            _StaysPut(
              isOn: _password.text.isEmpty && _problem == null,
              child: DeskPasswordField(
                controller: _password,
                focusNode: _focus,
                autofocus: true,
                enabled: !_busy,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => unawaited(_confirm()),
              ),
            ),
            if (_problem != null) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(
                  _problem!,
                  style: DesktopType.body.copyWith(color: d.destructiveText),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        DeskButton(
          label: act == null && !cancels ? 'Cancel' : 'Not now',
          kind: DeskButtonKind.secondary,
          keycap: 'Esc',
          onPressed: _busy ? null : _cancel,
        ),
        DeskButton(
          label: cancels ? widget.reason : widget.action,
          keycap: 'Enter',
          busy: _busy,
          onPressed: _password.text.isEmpty
              ? null
              : () => unawaited(_confirm()),
        ),
      ],
    );
  }
}

class DeskSunk extends StatelessWidget {
  const DeskSunk({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
    decoration: BoxDecoration(
      color: context.desk.window,
      borderRadius: BorderRadius.circular(14),
    ),
    child: child,
  );
}

class _ActFacts extends StatelessWidget {
  const _ActFacts({required this.act});

  final UnlockAct act;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final muted = DesktopType.body.copyWith(color: d.muted);
    return DeskSunk(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (act.amount case final amount?)
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Zec(
                amount: amount,
                style: DesktopType.askAmount,
                tickerStyle: DesktopType.askTicker,
              ),
            ),
          if (act.address case final address?)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('To', style: muted),
                GroupedAddress(address: address),
              ],
            ),
          if (act.payees.isNotEmpty) _ActPayees(act.payees),
          for (final (label, value) in act.facts)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: muted),
                const SizedBox(width: 24),
                Expanded(
                  child: Text(
                    value,
                    textAlign: TextAlign.end,
                    style: DesktopType.bodyStrong.copyWith(color: d.ink),
                  ),
                ),
              ],
            ),
          if (act.line case final line?)
            Text(line, style: DesktopType.body.copyWith(color: d.inkSecondary)),
        ],
      ),
    );
  }
}

class _ActPayees extends StatelessWidget {
  const _ActPayees(this.payees);

  final List<(String, String)> payees;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final small = MediaQuery.sizeOf(context).height < 700;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.textScalerOf(context).scale(small ? 104 : 208),
      ),
      child: DeskScrolls(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            for (final (address, amount) in payees)
              Padding(
                padding: const EdgeInsets.only(right: 14),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 24,
                  children: [
                    Text(
                      shortAddress(address),
                      style: DesktopType.monoShort.copyWith(
                        color: d.inkSecondary,
                      ),
                    ),
                    Zec(
                      amount: amount,
                      style: DesktopType.rowAmount,
                      tickerStyle: DesktopType.rowTicker,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class DeskScrolls extends StatefulWidget {
  const DeskScrolls({super.key, required this.child});

  final Widget child;

  @override
  State<DeskScrolls> createState() => _DeskScrollsState();
}

class _DeskScrollsState extends State<DeskScrolls> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawScrollbar(
    controller: _scroll,
    thumbVisibility: true,
    thickness: 5,
    radius: const Radius.circular(3),
    crossAxisMargin: 3,
    mainAxisMargin: 18,
    thumbColor: context.desk.muted.withValues(alpha: 0.6),
    child: ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: SingleChildScrollView(controller: _scroll, child: widget.child),
    ),
  );
}

class _StaysPut extends SingleChildRenderObjectWidget {
  const _StaysPut({required this.isOn, super.child});

  final bool isOn;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderStaysPut(isOn);

  @override
  void updateRenderObject(BuildContext context, _RenderStaysPut renderObject) =>
      renderObject.isOn = isOn;
}

class _RenderStaysPut extends RenderProxyBox {
  _RenderStaysPut(this.isOn);

  bool isOn;

  @override
  void showOnScreen({
    RenderObject? descendant,
    Rect? rect,
    Duration duration = Duration.zero,
    Curve curve = Curves.ease,
  }) {
    if (isOn) return;
    super.showOnScreen(
      descendant: descendant,
      rect: rect,
      duration: duration,
      curve: curve,
    );
  }
}

class DeskPasswordField extends StatefulWidget {
  const DeskPasswordField({
    super.key,
    required this.controller,
    required this.focusNode,
    this.autofocus = false,
    this.enabled = true,
    this.onChanged,
    this.onSubmitted,
    this.hint = 'Password',
    this.shake,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool autofocus;
  final bool enabled;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final String hint;
  final Animation<double>? shake;

  @override
  State<DeskPasswordField> createState() => _DeskPasswordFieldState();
}

class _DeskPasswordFieldState extends State<DeskPasswordField> {
  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final focused = widget.focusNode.hasFocus;
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: d.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: focused ? d.brandText : d.line,
          width: focused ? 1.5 : 1,
        ),
        boxShadow: focused
            ? [
                BoxShadow(
                  color: d.brandText.withValues(alpha: 0.14),
                  spreadRadius: 5,
                ),
              ]
            : null,
      ),
      alignment: Alignment.centerLeft,
      child: TextField(
        controller: widget.controller,
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        enabled: widget.enabled,
        onTapOutside: (_) {},
        obscureText: true,
        obscuringCharacter: '●',
        enableSuggestions: false,
        autocorrect: false,
        cursorColor: d.brandText,
        style: DesktopType.password.copyWith(color: d.ink),
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
        decoration: InputDecoration(
          isCollapsed: true,
          border: InputBorder.none,
          hintText: widget.hint,
          hintStyle: DesktopType.lede.copyWith(color: d.muted),
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
        ),
      ),
    );
  }
}

class DeskSheetCard extends StatelessWidget {
  const DeskSheetCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    return Focus(
      autofocus: true,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          Navigator.of(context).maybePop();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 480,
          maxHeight: MediaQuery.sizeOf(context).height - 48,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: d.surface,
            borderRadius: BorderRadius.circular(22),
            boxShadow: deskRaisedShadow(d),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Material(
              type: MaterialType.transparency,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showDeskTell(
  BuildContext context, {
  required String title,
  required String text,
}) => showDeskDialog<void>(
  context,
  builder: (dialog) => DeskDialog(
    title: title,
    onEscape: () => Navigator.of(dialog).pop(),
    content: Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: dialog.desk.window,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          text,
          style: DesktopType.body.copyWith(color: dialog.desk.ink),
        ),
      ),
    ),
    actions: [
      DeskButton(
        label: 'Close',
        kind: DeskButtonKind.ghost,
        onPressed: () => Navigator.of(dialog).pop(),
      ),
      DeskCopyButton(label: 'Copy message', text: () => text),
    ],
  ),
);
