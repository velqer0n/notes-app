import 'dart:async';

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:material_ui/material_ui.dart';

/// A way back to the top of a long list. Shown while it is scrolled up far
/// from there, and gone by itself.
class UpButton extends StatefulWidget {
  final Widget child;

  /// So as not to lie on what stands at the bottom.
  final double bottom;
  const UpButton({super.key, required this.child, this.bottom = 16});

  @override
  State<UpButton> createState() => _UpButtonState();
}

class _UpButtonState extends State<UpButton> {
  ScrollPosition? _at;
  Timer? _gone;
  bool _on = false;

  @override
  void dispose() {
    _gone?.cancel();
    super.dispose();
  }

  void _show(bool on) {
    _gone?.cancel();
    if (on) _gone = Timer(const Duration(seconds: 3), () => _show(false));
    if (on != _on && mounted) setState(() => _on = on);
  }

  bool _moved(UserScrollNotification n) {
    final c = n.context;
    if (n.metrics.axis != Axis.vertical || c == null) return false;
    if (n.direction == ScrollDirection.idle) return false;
    _at = Scrollable.maybeOf(c)?.position;
    _show(
      n.direction == ScrollDirection.forward &&
          n.metrics.pixels > n.metrics.viewportDimension * 2,
    );
    return false;
  }

  void _up() {
    _show(false);
    final p = _at;
    if (p == null || !p.hasPixels) return;
    // From afar it is a jump: nobody wants to see it all go by.
    final near = p.viewportDimension * 2;
    if (p.pixels > near) p.jumpTo(near);
    unawaited(
      p.animateTo(
        p.minScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<UserScrollNotification>(
        onNotification: _moved,
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            widget.child,
            if (_on)
              Positioned(
                bottom: widget.bottom,
                left: 16,
                child: FloatingActionButton.small(
                  key: const Key('listUp'),
                  heroTag: null,
                  tooltip: 'В начало',
                  onPressed: _up,
                  child: const Icon(Icons.arrow_upward),
                ),
              ),
          ],
        ),
      );
}
