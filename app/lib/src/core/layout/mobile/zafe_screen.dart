import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../theme/app_theme.dart';
import 'mobile_top_nav.dart';
import 'seen_gate.dart';
import '../../security/desktop_secrets.dart' show isDesktopPlatform;
import '../../../desktop/desktop_page.dart' show DeskSubPage;

class ZafeScreen extends StatefulWidget {
  const ZafeScreen({
    super.key,
    required this.title,
    required this.children,
    this.bottom,
    this.onBack,
    this.showBack = true,
    this.nav,
    this.pinAtLargeText = false,
    this.commits = false,
    this.tail = const [],
  });

  final List<Widget> tail;

  final String title;
  final List<Widget> children;
  final Widget? bottom;
  final VoidCallback? onBack;
  final bool showBack;
  final Widget? nav;
  final bool pinAtLargeText;
  final bool commits;

  static const double pinBottomHeight = 360;
  static const double largeTextScale = 1.3;

  static bool largeText(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(10) / 10 > largeTextScale;

  @override
  State<ZafeScreen> createState() => _ZafeScreenState();
}

class _ZafeScreenState extends State<ZafeScreen> {
  final _bottomKey = GlobalKey();
  bool _hasMore = false;

  void _more(bool more) {
    if (more == _hasMore) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && more != _hasMore) setState(() => _hasMore = more);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (isDesktopPlatform) {
      return DeskSubPage(
        title: widget.title,
        onBack: widget.onBack,
        showBack: widget.showBack,
        bottom: widget.bottom,
        children: [...widget.children, ...widget.tail],
      );
    }
    final colors = context.colors;
    final large = ZafeScreen.largeText(context);
    final bottom = widget.bottom == null
        ? null
        : KeyedSubtree(
            key: _bottomKey,
            child: SizedBox(width: double.infinity, child: widget.bottom),
          );
    final screen = Scaffold(
      backgroundColor: colors.background.window,
      body: SafeArea(
        child: Column(
          children: [
            widget.nav ??
                MobileTopNav.back(
                  title: widget.title,
                  titleMaxLines: large ? 2 : 1,
                  height: large && widget.title.isNotEmpty
                      ? kMobileTopNavHeight + 60
                      : kMobileTopNavHeight,
                  onBack: widget.showBack
                      ? (widget.onBack ?? () => context.pop())
                      : null,
                ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final pinned =
                      bottom != null &&
                      (!large || widget.pinAtLargeText) &&
                      box.maxHeight + MediaQuery.viewInsetsOf(context).bottom >=
                          ZafeScreen.pinBottomHeight;
                  return Column(
                    children: [
                      Expanded(
                        child: Stack(
                          children: [
                            NotificationListener<ScrollMetricsNotification>(
                              onNotification: (n) {
                                _more(n.metrics.extentAfter > 1);
                                return false;
                              },
                              child: NotificationListener<ScrollNotification>(
                                onNotification: (n) {
                                  _more(n.metrics.extentAfter > 1);
                                  return false;
                                },
                                child: ListView(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    12,
                                    16,
                                    24,
                                  ),
                                  children: _listed([
                                    ...widget.children,
                                    if (bottom != null && !pinned) bottom,
                                    ...widget.tail,
                                  ]),
                                ),
                              ),
                            ),
                            if (pinned && _hasMore)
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
                          child: bottom,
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
    return widget.commits ? SeenGate(child: screen) : screen;
  }

  List<Widget> _listed(List<Widget> items) => !widget.commits
      ? items
      : [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: items,
          ),
        ];
}
