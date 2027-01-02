import 'package:material_ui/material_ui.dart';

import 'attachments_view.dart' show PinchArea, ZoomablePhoto;
import 'media_facts.dart';

/// Pictures not taken in yet, on the whole screen: turned with a finger,
/// zoomed with two or a double tap, ticked right there.
class LookPages extends StatefulWidget {
  final int count, from;
  final Widget Function(int) picture;

  /// What plays by itself instead of being zoomed; null: a picture.
  final Widget? Function(int)? player;
  final bool Function(int)? on;
  final Future<void> Function(int)? tick;

  /// «Сведения» of one.
  final void Function(int)? info;
  const LookPages({
    super.key,
    required this.count,
    required this.from,
    required this.picture,
    this.player,
    this.on,
    this.tick,
    this.info,
  });

  @override
  State<LookPages> createState() => _LookPagesState();
}

class _LookPagesState extends State<LookPages> {
  late int _i = widget.from;
  late final _pages = PageController(initialPage: widget.from);
  bool _zoomed = false;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _past(int step) {
    final to = _i + step;
    if (to < 0 || to >= widget.count) return;
    _pages.animateToPage(
      to,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      title: Text('${_i + 1} из ${widget.count}'),
      actions: [
        if (widget.info case final info?)
          factsButton(key: const Key('lookInfo'), () => info(_i)),
        if (widget.on case final on?)
          Checkbox(
            key: const Key('lookTick'),
            value: on(_i),
            onChanged: (_) async {
              await widget.tick?.call(_i);
              if (mounted) setState(() {});
            },
          ),
        const SizedBox(width: 8),
      ],
    ),
    body: PinchArea(
      child: PageView.builder(
        controller: _pages,
        // Zoomed in, the finger moves the picture.
        physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
        itemCount: widget.count,
        onPageChanged: (i) => setState(() {
          _i = i;
          _zoomed = false;
        }),
        itemBuilder: (_, i) =>
            widget.player?.call(i) ??
            ZoomablePhoto(
              key: ValueKey(i),
              attachmentId: 'look_$i',
              onClose: () => Navigator.pop(context),
              onZoom: (z) {
                if (i == _i && z != _zoomed) setState(() => _zoomed = z);
              },
              onPast: _past,
              child: Center(child: widget.picture(i)),
            ),
      ),
    ),
  );
}
