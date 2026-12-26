import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

class SeenGate extends StatefulWidget {
  const SeenGate({super.key, required this.child});
  final Widget child;

  static const hold = Duration(milliseconds: 420);

  static SeenGateState? watch(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SeenScope>()?.gate;

  static bool allSeenIn(BuildContext context) =>
      watch(context)?.allSeen ?? true;

  static SeenGateState? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_SeenScope>()?.gate;

  @override
  State<SeenGate> createState() => SeenGateState();
}

class SeenGateState extends State<SeenGate>
    with SingleTickerProviderStateMixin {
  static const _pageOverlap = 64.0;
  static const _margin = 16.0;

  final _items = <_MustSeeState>{};
  late final AnimationController _hold = AnimationController(
    vsync: this,
    duration: SeenGate.hold,
    animationBehavior: AnimationBehavior.preserve,
  );
  bool _allSeen = true;
  bool _restIsAbove = false;
  bool _scheduled = false;

  bool get allSeen => _allSeen;
  bool get restIsAbove => _restIsAbove;

  @override
  void dispose() {
    _hold.dispose();
    super.dispose();
  }

  void _add(_MustSeeState item) {
    _items.add(item);
    _measureSoon();
  }

  void _remove(_MustSeeState item) {
    _items.remove(item);
    _measureSoon();
  }

  void _measureSoon() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _measure();
    });
  }

  List<_MustSeeState> _measure() {
    final unseen = [
      for (final item in _items)
        if (!item.measure()) item,
    ]..sort((a, b) => a.top.compareTo(b.top));
    if (_hold.isAnimating) return unseen;
    final allSeen = unseen.isEmpty;
    final above = !allSeen && _isAbove(unseen.first);
    if (allSeen != _allSeen || above != _restIsAbove) {
      setState(() {
        _allSeen = allSeen;
        _restIsAbove = above;
      });
    }
    return unseen;
  }

  static bool _isAbove(_MustSeeState item) => item.top + item.unseenFrom < 0;

  bool readyToCommit() => !_hold.isAnimating && _measure().isEmpty;

  Future<void> showRest() async {
    if (_hold.isAnimating) return;
    final unseen = _measure();
    if (unseen.isEmpty) return;
    final first = unseen.first;
    final position = Scrollable.of(first.context).position;
    final height = position.viewportDimension;
    final double by;
    if (_isAbove(first)) {
      by = first.top + first.unseenFrom - _margin;
    } else {
      final end = unseen.map((item) => item.bottom).reduce(math.max);
      by = math.min(
        end + _margin - height,
        math.max(height - _pageOverlap, height / 2),
      );
    }
    final target = (position.pixels + by).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (MediaQuery.disableAnimationsOf(context)) {
      position.jumpTo(target);
    } else {
      unawaited(
        position.animateTo(
          target,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeInOutCubic,
        ),
      );
    }
    await _hold.forward(from: 0).orCancel.catchError((Object _) {});
    if (!mounted) return;
    _hold.reset();
    _measure();
    for (final item in unseen) {
      if (item.mounted && item.topInView) {
        if (item.context.findRenderObject() case final shown?) {
          _firstWords(shown).sendSemanticsEvent(const FocusSemanticEvent());
        }
        break;
      }
    }
  }

  bool _moved(Notification _) {
    _measureSoon();
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: _moved,
        child: NotificationListener<ScrollNotification>(
          onNotification: _moved,
          child: _SeenScope(
            gate: this,
            allSeen: _allSeen,
            restIsAbove: _restIsAbove,
            child: widget.child,
          ),
        ),
      );
}

RenderObject _firstWords(RenderObject shown) {
  RenderObject? words;
  void look(RenderObject at) {
    if (words != null) return;
    if (at is RenderParagraph) {
      words = at;
    } else {
      at.visitChildrenForSemantics(look);
    }
  }

  look(shown);
  return words ?? shown;
}

class _SeenScope extends InheritedWidget {
  const _SeenScope({
    required this.gate,
    required this.allSeen,
    required this.restIsAbove,
    required super.child,
  });
  final SeenGateState gate;
  final bool allSeen;
  final bool restIsAbove;

  @override
  bool updateShouldNotify(_SeenScope old) =>
      old.allSeen != allSeen || old.restIsAbove != restIsAbove;
}

class MustSee extends StatefulWidget {
  const MustSee({
    super.key,
    required this.what,
    required this.child,
    this.clearance = 0,
  });

  final Object what;
  final double clearance;
  final Widget child;

  @override
  State<MustSee> createState() => _MustSeeState();
}

class _MustSeeState extends State<MustSee> {
  static const _enough = 32.0;

  SeenGateState? _gate;
  bool sawTop = false;
  double seenTo = 0;
  double get unseenFrom => sawTop ? seenTo : 0;
  bool _sawBottom = false;
  double top = 0;
  double bottom = 0;
  bool topInView = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final gate = SeenGate.read(context);
    if (gate == _gate) return;
    _gate?._remove(this);
    _gate = gate;
    gate?._add(this);
  }

  @override
  void didUpdateWidget(MustSee old) {
    super.didUpdateWidget(old);
    if (old.what != widget.what) {
      sawTop = _sawBottom = false;
      seenTo = 0;
    }
    _gate?._measureSoon();
  }

  @override
  void dispose() {
    _gate?._remove(this);
    super.dispose();
  }

  bool measure() {
    final scrollable = Scrollable.maybeOf(context);
    final box = context.findRenderObject() as RenderBox?;
    if (scrollable == null) return true;
    final view = scrollable.context.findRenderObject() as RenderBox?;
    if (box == null || view == null || !box.hasSize || !view.hasSize) {
      return sawTop && _sawBottom;
    }
    top = box.localToGlobal(Offset.zero, ancestor: view).dy;
    final height = box.size.height;
    final shown = math.min(height, _enough);
    final clear = scrollable.position.extentAfter > 1 ? widget.clearance : 0.0;
    bottom = top + height + clear;
    topInView = top >= -1 && top + shown <= view.size.height + 1;
    if (topInView) sawTop = true;
    final shownTo = view.size.height - top;
    if (-top <= seenTo + 1 && shownTo > seenTo) {
      seenTo = math.min(shownTo, height + clear);
    }
    if (bottom <= view.size.height + 1 &&
        top + height >= shown - 1 &&
        seenTo >= height + clear - 1) {
      _sawBottom = true;
    }
    return sawTop && _sawBottom;
  }

  @override
  Widget build(BuildContext context) => _gate == null
      ? widget.child
      : Semantics(container: true, child: widget.child);
}
