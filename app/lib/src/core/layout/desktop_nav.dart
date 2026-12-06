import 'package:flutter/material.dart' show Scaffold;
import 'package:flutter/widgets.dart';

import '../config/network_config.dart';
import '../theme/app_theme.dart';
import '../widgets/app_icon.dart';
import '../widgets/app_tappable.dart';
import 'mobile/app_mobile_tab_bar.dart';

enum WindowArrangement { compact, medium, expanded }

const double kMediumFrom = 720;
const double kExpandedFrom = 1080;
const double kRailWidth = 80;
const double kSidebarWidth = 220;
const double kListPaneWidth = 440;

WindowArrangement arrangementFor(double width, double textScale) {
  final effective = width / (textScale <= 0 ? 1 : textScale);
  if (effective >= kExpandedFrom) return WindowArrangement.expanded;
  if (effective >= kMediumFrom) return WindowArrangement.medium;
  return WindowArrangement.compact;
}

WindowArrangement windowArrangement(BuildContext context) {
  final media = MediaQuery.of(context);
  return arrangementFor(media.size.width, media.textScaler.scale(1));
}

class DesktopNavShell extends StatelessWidget {
  const DesktopNavShell({
    super.key,
    required this.arrangement,
    required this.items,
    required this.currentIndex,
    required this.onSelect,
    required this.body,
    this.onLock,
  });

  final WindowArrangement arrangement;
  final List<AppMobileTabItem> items;
  final int currentIndex;
  final ValueChanged<int> onSelect;
  final Widget body;
  final VoidCallback? onLock;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final wide = arrangement == WindowArrangement.expanded;
    return Scaffold(
      backgroundColor: colors.background.window,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: wide ? kSidebarWidth : kRailWidth,
            decoration: BoxDecoration(
              color: colors.macosUtility.navPanel,
              border: Border(
                right: BorderSide(color: colors.macosUtility.thinBorder),
              ),
            ),
            child: SafeArea(
              right: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: AppSpacing.sm,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < items.length; i++)
                      _NavItem(
                        item: items[i],
                        active: i == currentIndex,
                        wide: wide,
                        onTap: () => onSelect(i),
                      ),
                    const Spacer(),
                    if (onLock != null)
                      _NavItem(
                        item: const AppMobileTabItem(
                          iconName: AppIcons.lock,
                          label: 'Lock',
                        ),
                        active: false,
                        wide: wide,
                        onTap: onLock!,
                      ),
                    if (kZafeNetwork != 'main') _NetworkTag(wide: wide),
                  ],
                ),
              ),
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.item,
    required this.active,
    required this.wide,
    required this.onTap,
  });

  final AppMobileTabItem item;
  final bool active;
  final bool wide;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final color = active ? colors.navPanel.activeIcon : colors.icon.muted;
    final text = AppTypography.labelLarge.copyWith(
      color: active ? colors.text.accent : colors.text.secondary,
    );
    final icon = Stack(
      clipBehavior: Clip.none,
      children: [
        AppIcon(item.iconName, size: 22, color: color, active: active),
        if (item.badge)
          Positioned(
            right: -3,
            top: -2,
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: colors.background.brandStrong,
                shape: BoxShape.circle,
              ),
            ),
          ),
      ],
    );
    return Semantics(
      label: item.badge ? '${item.label}, needs you' : item.label,
      button: true,
      selected: active,
      child: Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
        child: AppTappable(
          onTap: onTap,
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: wide ? AppSpacing.s : 0,
              vertical: AppSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: active ? colors.navPanel.activeBg : null,
              borderRadius: BorderRadius.circular(AppRadii.medium),
            ),
            child: wide
                ? Row(
                    children: [
                      icon,
                      const SizedBox(width: AppSpacing.s),
                      Expanded(child: Text(item.label, style: text)),
                    ],
                  )
                : Column(
                    children: [
                      icon,
                      const SizedBox(height: AppSpacing.xxs),
                      Text(
                        item.label,
                        style: text,
                        maxLines: 1,
                        overflow: TextOverflow.visible,
                        softWrap: false,
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class _NetworkTag extends StatelessWidget {
  const _NetworkTag({required this.wide});

  final bool wide;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Text(
        kZafeNetwork == 'test' ? 'TESTNET' : 'REGTEST',
        textAlign: wide ? TextAlign.start : TextAlign.center,
        style: AppTypography.labelLarge.copyWith(color: colors.text.muted),
      ),
    );
  }
}
