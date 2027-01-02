/// One touch opens one window. While the phone is busy a person taps again,
/// and each tap used to open the same thing once more, or something of the
/// window that had just come up under the finger.
library;

import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

class OneWindow extends NavigatorObserver {
  OneWindow() {
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  final _clock = Stopwatch()..start();

  /// Touches since a window was last opened or closed.
  final _downs = <Duration>[];
  Route<dynamic>? _last;
  Duration _lastAt = Duration.zero;

  /// Who opened [_last].
  String _from = '';

  /// Several touches came before [_last] was opened.
  bool _hasty = false;
  bool _touched = true;

  void _onPointer(PointerEvent e) {
    if (e is! PointerDownEvent) return;
    _touched = true;
    _downs.add(_clock.elapsed);
    if (_downs.length > 8) _downs.removeAt(0);
  }

  void _forget() {
    _downs.clear();
    _last = null;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    LateTaps.instance.opened();
    final now = _clock.elapsed;
    final last = _last;
    // The same place of the code opens it: the same thing asked for twice,
    // however late the answer comes.
    final from = '${StackTrace.current}';
    final again =
        last != null &&
        identical(last, previousRoute) &&
        last.isActive &&
        !_touched &&
        from == _from &&
        _same(last, route);
    if (again ||
        last != null &&
            identical(last, previousRoute) &&
            _hasty &&
            !_touched &&
            last.isCurrentOrUnder(route) &&
            _same(last, route) &&
            now - _lastAt < const Duration(milliseconds: 1500)) {
      // The answer to an extra tap: nothing was chosen in it.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (route.isActive && !route.isFirst) navigator?.removeRoute(route);
      });
      SchedulerBinding.instance.scheduleFrame();
      return;
    }
    _hasty =
        _downs
            .where((d) => now - d < const Duration(milliseconds: 2500))
            .length >
        1;
    _downs.clear();
    _last = route;
    _from = from;
    _lastAt = now;
    _touched = false;
  }

  /// Opened twice, and not one that led to another by itself (a file to the
  /// table it turned out to be).
  bool _same(Route<dynamic> a, Route<dynamic> b) {
    if (a.runtimeType != b.runtimeType) return false;
    if (a is! MaterialPageRoute || b is! MaterialPageRoute) return true;
    final c = navigator!.context;
    return a.builder(c).runtimeType == b.builder(c).runtimeType;
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _forget();
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (identical(route, _last)) _forget();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _forget();
}

extension on Route<dynamic> {
  bool isCurrentOrUnder(Route<dynamic> top) => isCurrent || top.isCurrent;
}

/// Touches made before a new window could be seen were meant for the one
/// before: the phone gives them late, after a stop.
class LateTaps {
  LateTaps._();
  static final instance = LateTaps._();

  /// When the last window was first drawn, by the clock of touches; null =
  /// not drawn yet.
  Duration? _seen = Duration.zero;
  final _dropped = <int>{};

  void opened() {
    _seen = null;
    final s = SchedulerBinding.instance;
    s.addPostFrameCallback((_) => _seen = s.currentSystemFrameTimeStamp);
  }

  @visibleForTesting
  void seenAt(Duration at) => _seen = at;

  /// Puts itself before the app in the way of touches.
  void listen() {
    final d = ui.PlatformDispatcher.instance;
    final to = d.onPointerDataPacket;
    if (to == null) return;
    d.onPointerDataPacket = (p) => to(ui.PointerDataPacket(data: pass(p.data)));
  }

  bool _late(ui.PointerData e) {
    final seen = _seen;
    if (seen == null) return true;
    final by = seen - e.timeStamp;
    // Another clock would tell nonsense: then nothing is held back.
    return by > Duration.zero && by < const Duration(seconds: 10);
  }

  /// [data] without the touches that came too late, whole: from the finger
  /// down to the finger up.
  List<ui.PointerData> pass(List<ui.PointerData> data) => [
    for (final e in data)
      if (_keep(e)) e,
  ];

  bool _keep(ui.PointerData e) {
    switch (e.change) {
      case ui.PointerChange.down:
        if (!_late(e)) return true;
        _dropped.add(e.device);
        return false;
      case ui.PointerChange.move:
        return !_dropped.contains(e.device);
      case ui.PointerChange.up || ui.PointerChange.cancel:
        return !_dropped.remove(e.device);
      default:
        return true;
    }
  }
}
