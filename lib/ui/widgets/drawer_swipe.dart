import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'pinch.dart' show SwipeHold;

/// The side menu opens with a swipe right from most of the screen, and
/// horizontal lists («Продолжить смотреть», chips, photos) are swiped the
/// same way. A swipe that starts on such a list belongs to the list; when
/// the list is already at its start, swiping further right opens the menu.
///
/// Every horizontal list gets a [_HScrollMark] (through
/// [NottyScrollBehavior]); [DrawerSwipeFilter], high above every screen,
/// takes the menu's swipe area out of a touch that lands on a marked list.
class NottyScrollBehavior extends MaterialScrollBehavior {
  const NottyScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    final w = super.buildOverscrollIndicator(context, child, details);
    return details.direction == AxisDirection.right
        ? _HScrollMark(child: w)
        : w;
  }
}

/// The nearest screen with a side menu, if any.
ScaffoldState? _drawerScaffold(BuildContext context) {
  var s = context.findAncestorStateOfType<ScaffoldState>();
  while (s != null && !s.hasDrawer) {
    s = s.context.findAncestorStateOfType<ScaffoldState>();
  }
  return s;
}

class _HScrollMark extends StatefulWidget {
  final Widget child;
  const _HScrollMark({required this.child});

  @override
  State<_HScrollMark> createState() => _HScrollMarkState();
}

/// Pointers a deeper list has already taken (a list inside a list).
final _claimed = <int>{};

class _HScrollMarkState extends State<_HScrollMark> {
  bool _atStart = true;
  int? _pointer;
  Offset _from = Offset.zero;
  bool _startedAtStart = false;

  bool _metrics(ScrollMetrics m) {
    if (m.axis == Axis.horizontal) {
      _atStart = m.pixels <= m.minScrollExtent + 0.5;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final hasDrawer = _drawerScaffold(context) != null;
    return _MarkBox(
      active: hasDrawer,
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) => n.depth == 0 && _metrics(n.metrics),
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) => n.depth == 0 && _metrics(n.metrics),
          child: !hasDrawer
              ? widget.child
              : Listener(
                  onPointerDown: (e) {
                    if (_claimed.contains(e.pointer)) return;
                    _claimed.add(e.pointer);
                    _pointer = e.pointer;
                    _from = e.position;
                    _startedAtStart = _atStart;
                  },
                  onPointerMove: (e) {
                    if (e.pointer != _pointer || !_startedAtStart) return;
                    final d = e.position - _from;
                    if (d.dx < -12) {
                      _pointer = null; // scrolling the other way
                    } else if (d.dx > 28 && d.dx > d.dy.abs() * 1.5) {
                      _pointer = null;
                      if (SwipeHold.instance.on) return;
                      _drawerScaffold(context)?.openDrawer();
                    }
                  },
                  onPointerUp: (e) => _end(e.pointer),
                  onPointerCancel: (e) => _end(e.pointer),
                  child: widget.child,
                ),
        ),
      ),
    );
  }

  void _end(int pointer) {
    _claimed.remove(pointer);
    if (_pointer == pointer) _pointer = null;
  }
}

class _MarkBox extends SingleChildRenderObjectWidget {
  final bool active;
  const _MarkBox({required this.active, super.child});

  @override
  _RenderMark createRenderObject(BuildContext context) =>
      _RenderMark()..active = active;

  @override
  void updateRenderObject(BuildContext context, _RenderMark r) =>
      r.active = active;
}

class _RenderMark extends RenderProxyBox {
  bool active = false;
}

/// Put above every screen (MaterialApp.builder).
class DrawerSwipeFilter extends SingleChildRenderObjectWidget {
  const DrawerSwipeFilter({super.key, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderFilter();
}

class _RenderFilter extends RenderProxyBox {
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final from = result.path.length;
    final hit = super.hitTest(result, position: position);
    final path = result.path;
    if (path is! List<HitTestEntry>) return hit;
    // The touch landed on a horizontal list under a side menu?
    _RenderMark? mark;
    var at = -1;
    for (var i = from; i < path.length; i++) {
      final t = path[i].target;
      if (t is _RenderMark && t.active) {
        mark = t;
        at = i;
        break;
      }
    }
    if (mark == null) return hit;
    // Whatever was hit before the list and is not inside it lies over it:
    // that is the menu's swipe area (it covers the screen's left part).
    bool inside(RenderObject o) {
      RenderObject? p = o;
      while (p != null && p != mark) {
        p = p.parent;
      }
      return p != null;
    }

    for (var i = at - 1; i >= from; i--) {
      final t = path[i].target;
      if (t is RenderObject && !inside(t)) path.removeAt(i);
    }
    return hit;
  }
}
