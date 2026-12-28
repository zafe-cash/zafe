import 'package:material_ui/material_ui.dart';

import '../core/security/desktop_secrets.dart' show rootNavigatorKey;
import 'desktop_kit.dart';

Future<T?> showDeskPopover<T>(
  BuildContext context, {
  required GlobalKey anchor,
  required WidgetBuilder builder,
  double width = 300,
  bool above = false,
}) {
  final box = anchor.currentContext?.findRenderObject() as RenderBox?;
  final rect = box == null
      ? Rect.zero
      : box.localToGlobal(Offset.zero) & box.size;
  return (rootNavigatorKey.currentState ?? Navigator.of(context)).push<T>(
    _PopoverRoute<T>(
      anchor: rect,
      width: width,
      above: above,
      builder: builder,
      label: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    ),
  );
}

class _PopoverRoute<T> extends PopupRoute<T> {
  _PopoverRoute({
    required this.anchor,
    required this.width,
    required this.builder,
    required this.label,
    this.above = false,
  });

  final bool above;

  final Rect anchor;
  final double width;
  final WidgetBuilder builder;
  final String label;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => label;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 140);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final d = context.desk;
    final size = MediaQuery.sizeOf(context);
    final left = anchor.left.clamp(8.0, size.width - width - 8);
    final top = anchor.bottom + 6;
    return Stack(
      children: [
        Positioned(
          left: left,
          top: above ? null : top,
          bottom: above ? size.height - anchor.top + 6 : null,
          width: width,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: above ? anchor.top - 18 : size.height - top - 12,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: d.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: d.line),
                boxShadow: deskRaisedShadow(d),
              ),
              child: Material(
                type: MaterialType.transparency,
                borderRadius: BorderRadius.circular(14),
                clipBehavior: Clip.antiAlias,
                child: builder(context),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
      child: child,
    );
  }
}
