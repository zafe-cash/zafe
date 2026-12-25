import 'dart:math' as math;

import 'package:material_ui/material_ui.dart'
    show ButtonStyle, MenuController, MenuItemButton, WidgetStatePropertyAll;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../security/desktop_secrets.dart' show isDesktopPlatform;
import '../theme/app_theme.dart';
import 'app_icon.dart';

class AppMenuItem {
  const AppMenuItem({
    required this.label,
    required this.onTap,
    this.icon,
    this.selected = false,
    this.destructive = false,
  });

  final String label;
  final VoidCallback onTap;
  final String? icon;

  final bool selected;
  final bool destructive;
}

class AppMenu extends StatefulWidget {
  const AppMenu({super.key, required this.items, required this.builder});

  final List<AppMenuItem> items;

  final Widget Function(BuildContext context, VoidCallback open) builder;

  @override
  State<AppMenu> createState() => _AppMenuState();
}

class _AppMenuState extends State<AppMenu> {
  final _controller = MenuController();

  final _scope = FocusScopeNode(debugLabel: 'AppMenu');

  @override
  void dispose() {
    _scope.dispose();
    super.dispose();
  }

  void _opened() {
    setState(() => _open = true);
    if (!isDesktopPlatform) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _open) _scope.requestFocus();
    });
  }

  bool _open = false;

  static const _shortcuts = <ShortcutActivator, Intent>{
    SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
    SingleActivator(LogicalKeyboardKey.arrowDown): DirectionalFocusIntent(
      TraversalDirection.down,
    ),
    SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(
      TraversalDirection.up,
    ),
  };

  void _toggle() =>
      _controller.isOpen ? _controller.close() : _controller.open();

  @override
  Widget build(BuildContext context) {
    return RawMenuAnchor(
      controller: _controller,
      useRootOverlay: isDesktopPlatform,
      onOpen: _opened,
      onClose: () {
        if (mounted) setState(() => _open = false);
      },
      overlayBuilder: (context, info) {
        final media = MediaQuery.of(context);
        return Positioned.fill(
          child: CustomSingleChildLayout(
            delegate: AppMenuLayout(
              anchor: info.anchorRect,
              safe:
                  media.padding +
                  EdgeInsets.only(bottom: media.viewInsets.bottom),
              textDirection: Directionality.of(context),
            ),
            child: Semantics(
              scopesRoute: true,
              explicitChildNodes: true,
              child: TapRegion(
                groupId: info.tapRegionGroupId,
                onTapOutside: (_) => _controller.close(),
                child: Actions(
                  actions: {
                    DismissIntent: CallbackAction<DismissIntent>(
                      onInvoke: (_) => _controller.close(),
                    ),
                  },
                  child: Shortcuts(
                    shortcuts: _shortcuts,
                    child: FocusScope(node: _scope, child: _panel(context)),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      builder: (context, controller, _) => PopScope(
        canPop: !_open,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _controller.close();
        },
        child: widget.builder(context, _toggle),
      ),
    );
  }

  Widget _panel(BuildContext context) {
    final colors = context.colors;
    return IntrinsicWidth(
      child: Container(
        clipBehavior: Clip.antiAlias,
        constraints: const BoxConstraints(minWidth: 200),
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        decoration: BoxDecoration(
          color: colors.background.base,
          borderRadius: BorderRadius.circular(AppRadii.large),
          border: Border.all(color: colors.border.subtle),
          boxShadow: const [
            BoxShadow(
              color: Color(0x29000000),
              blurRadius: 24,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (final item in widget.items) _item(colors, item)],
          ),
        ),
      ),
    );
  }

  Widget _item(AppColors colors, AppMenuItem item) => MenuItemButton(
    onPressed: () {
      _controller.close();
      item.onTap();
    },
    overflowAxis: Axis.vertical,
    style: const ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(0, 48)),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      ),
    ),
    leadingIcon: item.icon == null
        ? null
        : AppIcon(
            item.icon!,
            size: 20,
            color: item.destructive
                ? colors.icon.destructive
                : colors.icon.muted,
            patina: item.destructive ? colors.icon.destructive : null,
          ),
    trailingIcon: item.selected
        ? AppIcon(AppIcons.check, size: 18, color: colors.icon.accent)
        : null,
    child: Text(
      item.label,
      style: AppTypography.labelLarge.copyWith(
        fontWeight: FontWeight.w400,
        color: item.destructive ? colors.text.destructive : colors.text.accent,
      ),
    ),
  );
}

class AppMenuLayout extends SingleChildLayoutDelegate {
  const AppMenuLayout({
    required this.anchor,
    required this.safe,
    required this.textDirection,
    this.margin = AppSpacing.sm,
    this.gap = AppSpacing.xxs,
  });

  final Rect anchor;
  final EdgeInsets safe;
  final TextDirection textDirection;
  final double margin;
  final double gap;

  Rect _area(Size size) => Rect.fromLTRB(
    safe.left + margin,
    safe.top + margin,
    size.width - safe.right - margin,
    size.height - safe.bottom - margin,
  );

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final area = _area(constraints.biggest);
    return BoxConstraints.loose(
      Size(math.max(0.0, area.width), math.max(0.0, area.height)),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final area = _area(size);
    final hang = textDirection == TextDirection.ltr
        ? anchor.right - childSize.width
        : anchor.left;
    final double x = hang
        .clamp(area.left, math.max(area.left, area.right - childSize.width))
        .toDouble();
    final below = anchor.bottom + gap;
    final above = anchor.top - gap - childSize.height;
    final double y;
    if (below + childSize.height <= area.bottom) {
      y = below;
    } else if (above >= area.top) {
      y = above;
    } else {
      y = math.max(area.top, area.bottom - childSize.height);
    }
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(AppMenuLayout old) =>
      anchor != old.anchor ||
      safe != old.safe ||
      textDirection != old.textDirection ||
      margin != old.margin ||
      gap != old.gap;
}
