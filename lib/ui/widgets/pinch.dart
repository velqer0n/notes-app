import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// While photos are being picked or pinched, a sideways finger neither turns
/// the tab nor opens the side menu.
class SwipeHold extends ChangeNotifier {
  SwipeHold._();
  static final instance = SwipeHold._();
  final _by = <Object>{};

  bool get on => _by.isNotEmpty;

  void set(Object by, bool hold) {
    final was = on;
    hold ? _by.add(by) : _by.remove(by);
    if (on == was) return;
    final b = SchedulerBinding.instance;
    // Told while the screen is being built or torn down: right after it.
    b.schedulerPhase == SchedulerPhase.persistentCallbacks
        ? b.addPostFrameCallback((_) => notifyListeners())
        : notifyListeners();
  }
}

/// Two fingers on [builder]'s grid change how many stand in a row.
class PinchColumns extends StatefulWidget {
  final int columns, least, most;

  /// The fingers are off: this many it is.
  final ValueChanged<int> onSet;

  /// While two fingers pinch the grid must not scroll.
  final Widget Function(BuildContext context, int columns, bool pinching)
  builder;
  const PinchColumns({
    super.key,
    required this.columns,
    required this.onSet,
    required this.builder,
    this.least = 2,
    this.most = 6,
  });

  @override
  State<PinchColumns> createState() => _PinchColumnsState();
}

class _PinchColumnsState extends State<PinchColumns> {
  final _fingers = <int, Offset>{};
  bool _pinching = false;
  double _span0 = 0;
  int _columns0 = 0;

  /// Until the choice is kept and comes back in the widget.
  int? _now;

  int get _columns => _now ?? widget.columns;

  @override
  void didUpdateWidget(PinchColumns old) {
    super.didUpdateWidget(old);
    if (!_pinching && old.columns != widget.columns) _now = null;
  }

  @override
  void dispose() {
    SwipeHold.instance.set(this, false);
    super.dispose();
  }

  double _span() {
    final p = _fingers.values.toList();
    return (p[0] - p[1]).distance;
  }

  void _count() {
    final two = _fingers.length == 2;
    if (two) {
      _span0 = _span();
      _columns0 = _columns;
    }
    final on = _fingers.length >= 2;
    if (on == _pinching) return;
    // Told in both ways: the grid scrolls again as soon as a finger is off.
    setState(() => _pinching = on);
    SwipeHold.instance.set(this, on);
    if (!on && _columns != widget.columns) widget.onSet(_columns);
  }

  void _move(PointerMoveEvent e) {
    if (!_fingers.containsKey(e.pointer)) return;
    _fingers[e.pointer] = e.position;
    if (_fingers.length != 2 || _span0 < 1) return;
    // Spread fingers: bigger tiles (fewer a row), pinch: more a row.
    final k = _span() / _span0;
    final steps = (k >= 1 ? (k - 1) / 0.35 : -(1 / k - 1) / 0.35).truncate();
    final c = (_columns0 - steps).clamp(widget.least, widget.most);
    if (c != _columns) setState(() => _now = c);
  }

  void _off(PointerEvent e) {
    if (_fingers.remove(e.pointer) != null) _count();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (e) {
      _fingers[e.pointer] = e.position;
      _count();
    },
    onPointerMove: _move,
    onPointerUp: _off,
    onPointerCancel: _off,
    child: widget.builder(context, _columns, _pinching),
  );
}
