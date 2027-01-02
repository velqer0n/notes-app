/// Picking many by one finger, as in a phone's gallery: hold and slide, or
/// slide sideways at once; at an edge the list goes on by itself.
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'pinch.dart';

class SlidePick extends StatefulWidget {
  /// Of the list inside; its tiles are wrapped by [SlideTile].
  final ScrollController scroll;
  final bool Function(int i) isOn;

  /// Those of the slide that changed, in the order of the row.
  final void Function(Map<int, bool> now) onSet;

  /// Held and let go without sliding.
  final void Function(int i)? onHold;
  final Widget child;
  const SlidePick({
    super.key,
    required this.scroll,
    required this.isOn,
    required this.onSet,
    this.onHold,
    required this.child,
  });

  @override
  State<SlidePick> createState() => _SlidePickState();
}

class _SlidePickState extends State<SlidePick> {
  final _key = GlobalKey();
  int? _from;
  var _on = true, _slid = false;

  /// How those touched by this slide were before it.
  final _was = <int, bool>{};
  Timer? _edge;
  Offset _finger = Offset.zero;

  @override
  void initState() {
    super.initState();
    // A sideways finger picks and does not leave the screen.
    SwipeHold.instance.set(this, true);
  }

  @override
  void dispose() {
    _edge?.cancel();
    SwipeHold.instance.set(this, false);
    super.dispose();
  }

  RenderBox? get _box => _key.currentContext?.findRenderObject() as RenderBox?;

  int? _at(Offset global) {
    final box = _box;
    if (box == null) return null;
    final r = BoxHitTestResult();
    box.hitTest(r, position: box.globalToLocal(global));
    for (final e in r.path) {
      if (e.target case RenderMetaData(metaData: final _Place p)) return p.i;
    }
    return null;
  }

  void _start(Offset global, {required bool now}) {
    _was.clear();
    _slid = false;
    _from = _at(global);
    final i = _from;
    if (i == null) return;
    _on = !widget.isOn(i);
    if (now) _reach(i);
  }

  void _reach(int to) {
    final from = _from!;
    _slid = true;
    final lo = from < to ? from : to, hi = from < to ? to : from;
    final now = <int, bool>{};
    for (var i = lo; i <= hi; i++) {
      final is_ = widget.isOn(i);
      _was.putIfAbsent(i, () => is_);
      if (is_ != _on) now[i] = _on;
    }
    // The finger came back: those it left are as they were.
    for (final e in _was.entries) {
      if ((e.key < lo || e.key > hi) && widget.isOn(e.key) != e.value) {
        now[e.key] = e.value;
      }
    }
    if (now.isNotEmpty) widget.onSet(now);
  }

  void _slide(Offset global) {
    final to = _at(global);
    if (_from == null || to == null || !_slid && to == _from) return;
    _reach(to);
  }

  double _past() {
    final box = _box;
    if (box == null || !box.attached) return 0;
    final y = box.globalToLocal(_finger).dy, h = box.size.height;
    return y < 56
        ? y - 56
        : y > h - 56
        ? y - (h - 56)
        : 0;
  }

  void _move(Offset global) {
    _finger = global;
    _slide(global);
    if (_from == null || _past() == 0) return _stopEdge();
    _edge ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!mounted || !widget.scroll.hasClients || !_slid) return;
      final p = widget.scroll.position;
      final to = (p.pixels + _past().clamp(-56, 56) / 4).clamp(
        p.minScrollExtent,
        p.maxScrollExtent,
      );
      if (to == p.pixels) return;
      p.jumpTo(to);
      _slide(_finger);
    });
  }

  void _stopEdge() {
    _edge?.cancel();
    _edge = null;
  }

  void _end() {
    _from = null;
    _stopEdge();
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    key: _key,
    gestures: {
      LongPressGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () => LongPressGestureRecognizer(
              duration: const Duration(milliseconds: 280),
            ),
            (r) => r
              ..onLongPressStart = ((d) {
                _start(d.globalPosition, now: widget.onHold == null);
              })
              ..onLongPressMoveUpdate = ((d) => _move(d.globalPosition))
              ..onLongPressEnd = ((_) {
                final i = _from, slid = _slid;
                _end();
                if (i != null && !slid) widget.onHold?.call(i);
              })
              ..onLongPressCancel = _end,
          ),
      HorizontalDragGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<HorizontalDragGestureRecognizer>(
            HorizontalDragGestureRecognizer.new,
            (r) => r
              ..dragStartBehavior = DragStartBehavior.down
              ..onStart = ((d) => _start(d.globalPosition, now: true))
              ..onUpdate = ((d) => _move(d.globalPosition))
              ..onEnd = ((_) => _end())
              ..onCancel = _end,
          ),
    },
    child: widget.child,
  );
}

class _Place {
  final int i;
  const _Place(this.i);
}

/// The tile number [i] of a [SlidePick].
class SlideTile extends StatelessWidget {
  final int i;
  final Widget child;
  const SlideTile(this.i, {super.key, required this.child});

  @override
  Widget build(BuildContext context) => MetaData(
    metaData: _Place(i),
    behavior: HitTestBehavior.opaque,
    child: child,
  );
}
