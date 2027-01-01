/// Putting things in another order, the same everywhere: hold and pull, at
/// the edge of the screen the list goes on by itself, several chosen go
/// together, and far away is one tap («в начало», «на место», «в конец»).
library;

import 'dart:async';

import 'package:flutter/rendering.dart' show HitTestResult, RenderMetaData;
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// [moving] pulled onto the place of [onto]: those go forward stand after it,
/// those go back before it.
List<T> movedOnto<T>(List<T> list, Set<T> moving, T onto) {
  if (moving.contains(onto) || !list.contains(onto)) return [...list];
  final some = [
    for (final x in list)
      if (moving.contains(x)) x,
  ];
  if (some.isEmpty) return [...list];
  final forward = list.indexOf(some.first) < list.indexOf(onto);
  final rest = [
    for (final x in list)
      if (!moving.contains(x)) x,
  ];
  return rest..insertAll(rest.indexOf(onto) + (forward ? 1 : 0), some);
}

/// [moving] so that the first of them is the one number [place] (from 1).
List<T> movedToPlace<T>(List<T> list, Set<T> moving, int place) {
  final rest = [
    for (final x in list)
      if (!moving.contains(x)) x,
  ];
  return rest..insertAll((place - 1).clamp(0, rest.length), [
    for (final x in list)
      if (moving.contains(x)) x,
  ]);
}

/// Where to put what is chosen: a number, or one of the ends. Null = nowhere.
Future<int?> askPlace(BuildContext context, int count) =>
    showDialog<int>(context: context, builder: (_) => _PlaceDialog(count));

class _PlaceDialog extends StatefulWidget {
  final int count;
  const _PlaceDialog(this.count);

  @override
  State<_PlaceDialog> createState() => _PlaceDialogState();
}

class _PlaceDialogState extends State<_PlaceDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _go() {
    final n = int.tryParse(_text.text.trim());
    if (n != null) Navigator.pop(context, n.clamp(1, widget.count));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Куда переставить'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          children: [
            ActionChip(
              key: const Key('placeFirst'),
              avatar: const Icon(Icons.first_page, size: 18),
              label: const Text('В начало'),
              onPressed: () => Navigator.pop(context, 1),
            ),
            ActionChip(
              key: const Key('placeLast'),
              avatar: const Icon(Icons.last_page, size: 18),
              label: const Text('В конец'),
              onPressed: () => Navigator.pop(context, widget.count),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          key: const Key('placeNumber'),
          controller: _text,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: 'Или на место, 1–${widget.count}',
          ),
          onSubmitted: (_) => _go(),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('ОТМЕНА'),
      ),
      TextButton(
        key: const Key('placeGo'),
        onPressed: _go,
        child: const Text('ПЕРЕСТАВИТЬ'),
      ),
    ],
  );
}

/// The list goes on while something is held at its edge.
class _EdgeScroll {
  /// The list has gone on.
  final VoidCallback moved;
  _EdgeScroll(this.moved);
  Timer? _timer;
  ScrollPosition? _at;
  double _step = 0;

  void update(BuildContext context, Offset finger) {
    // The nearest list that can move at all: a grid may lie whole in another.
    ScrollableState? s;
    context.visitAncestorElements((e) {
      if (e is StatefulElement && e.state is ScrollableState) {
        final x = e.state as ScrollableState;
        if (x.position.hasContentDimensions &&
            x.position.maxScrollExtent > 0 &&
            x.position.axis == Axis.vertical) {
          s = x;
          return false;
        }
      }
      return true;
    });
    final box = s?.context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return stop();
    final y = box.globalToLocal(finger).dy, h = box.size.height;
    const edge = 90.0;
    final into = y < edge
        ? y - edge
        : y > h - edge
        ? y - (h - edge)
        : 0.0;
    _at = s!.position;
    _step = (into / edge).clamp(-1.3, 1.3) * 14;
    if (_step == 0) return stop();
    _timer ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      final p = _at!;
      final to = (p.pixels + _step).clamp(p.minScrollExtent, p.maxScrollExtent);
      if (to == p.pixels) return;
      p.jumpTo(to);
      WidgetsBinding.instance.addPostFrameCallback((_) => moved());
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}

/// One thing in a grid that can be pulled to another place.
class MoveTile<T extends Object> extends StatefulWidget {
  final T item;

  /// How it looks; also under the finger.
  final Widget face;

  /// How it stands in the grid: with its taps. [face] when null.
  final Widget? child;

  /// How many go with it: more than one is told by a number.
  final int together;
  final void Function(T moved, T onto) onDrop;
  final Size size;
  final Duration delay;

  /// Empty room around, that is still its own: a grid of these needs no
  /// spaces where nothing can be put down.
  final double gap;
  const MoveTile({
    super.key,
    required this.item,
    required this.face,
    required this.onDrop,
    this.child,
    this.together = 1,
    this.size = const Size(100, 150),
    this.delay = const Duration(milliseconds: 250),
    this.gap = 0,
  });

  @override
  State<MoveTile<T>> createState() => _MoveTileState<T>();
}

class _MoveTileState<T extends Object> extends State<MoveTile<T>>
    with AutomaticKeepAliveClientMixin {
  late final _edge = _EdgeScroll(_aim);

  /// Pulled far, its own place goes off the screen: kept till it is let go.
  bool _held = false;
  @override
  bool get wantKeepAlive => _held;

  Offset _finger = Offset.zero;

  /// The tile under the finger; the list may go under it by itself, so it is
  /// looked for and not waited for.
  _MoveTileState<T>? _onto;
  bool _over = false;

  void _aim() {
    if (!mounted) return;
    final hit = HitTestResult();
    WidgetsBinding.instance.hitTestInView(
      hit,
      _finger,
      View.of(context).viewId,
    );
    _MoveTileState<T>? to;
    for (final e in hit.path) {
      if (e.target case RenderMetaData(:final _MoveTileState<T> metaData)) {
        to = metaData;
        break;
      }
    }
    if (identical(to, this)) to = null;
    if (identical(to, _onto)) return;
    _onto?._light(false);
    _onto = to?.._light(true);
  }

  void _light(bool on) {
    if (mounted && _over != on) setState(() => _over = on);
  }

  void _drop() {
    _edge.stop();
    _aim();
    final to = _onto;
    _onto = null;
    to?._light(false);
    _held = false;
    if (!mounted) return;
    updateKeepAlive();
    if (to != null && to.mounted) {
      widget.onDrop(widget.item, to.widget.item);
    }
  }

  @override
  void dispose() {
    _edge.stop();
    _onto?._light(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final pad = EdgeInsets.all(widget.gap / 2);
    return MetaData(
      metaData: this,
      behavior: HitTestBehavior.opaque,
      child: LongPressDraggable<T>(
        data: widget.item,
        delay: widget.delay,
        onDragStarted: () {
          _held = true;
          updateKeepAlive();
        },
        onDragUpdate: (d) {
          _finger = d.globalPosition;
          _edge.update(context, _finger);
          _aim();
        },
        onDragEnd: (_) => _drop(),
        feedback: SizedBox.fromSize(
          size: widget.size,
          child: Material(
            color: Colors.transparent,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Opacity(opacity: 0.85, child: widget.face),
                if (widget.together > 1)
                  Align(
                    alignment: Alignment.topRight,
                    child: CircleAvatar(
                      radius: 15,
                      backgroundColor: context.accent,
                      child: Text(
                        '${widget.together}',
                        style: const TextStyle(color: Colors.black87),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        childWhenDragging: Padding(
          padding: pad,
          child: Opacity(opacity: 0.3, child: widget.face),
        ),
        child: Padding(
          padding: pad,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: _over
                  ? Border.all(color: context.accent, width: 3)
                  : null,
            ),
            child: widget.child ?? widget.face,
          ),
        ),
      ),
    );
  }
}

/// A whole grid to be put in order: a tap chooses, held ones are pulled, all
/// chosen together.
class OrderGrid<T extends Object> extends StatefulWidget {
  final List<T> items;
  final Widget Function(T item, int index) face;
  final Key Function(T item, int index)? tileKey;
  final void Function(List<T> order) onOrder;
  final double widest, ratio;
  const OrderGrid({
    super.key,
    required this.items,
    required this.face,
    required this.onOrder,
    this.tileKey,
    this.widest = 120,
    this.ratio = 0.7,
  });

  @override
  State<OrderGrid<T>> createState() => _OrderGridState<T>();
}

class _OrderGridState<T extends Object> extends State<OrderGrid<T>> {
  final _picked = <T>{};

  Set<T> _with(T x) => _picked.contains(x) ? {..._picked} : {x};

  Future<void> _far() async {
    final to = await askPlace(context, widget.items.length);
    if (to == null || !mounted) return;
    final l = movedToPlace(widget.items, _picked, to);
    setState(_picked.clear);
    widget.onOrder(l);
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.items;
    _picked.retainAll(l.toSet());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _picked.isEmpty
                      ? 'Удержите и тяните. Касание — выбрать несколько'
                      : 'Выбрано ${_picked.length}: тяните любую из них',
                  style: TextStyle(color: NColors.textDim, fontSize: 13),
                ),
              ),
              if (_picked.isNotEmpty) ...[
                TextButton.icon(
                  key: const Key('orderPlace'),
                  icon: const Icon(Icons.low_priority, size: 18),
                  label: const Text('Куда…'),
                  onPressed: () => unawaited(_far()),
                ),
                IconButton(
                  key: const Key('orderNone'),
                  tooltip: 'Отменить выбор',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(_picked.clear),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: GridView.builder(
            key: const Key('orderGrid'),
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 24),
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: widget.widest,
              childAspectRatio: widget.ratio,
            ),
            itemCount: l.length,
            itemBuilder: (_, i) {
              final x = l[i];
              final on = _picked.contains(x);
              final face = ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    widget.face(x, i),
                    if (on)
                      ColoredBox(color: context.accent.withValues(alpha: 0.3)),
                    Align(
                      alignment: Alignment.bottomLeft,
                      child: Container(
                        margin: const EdgeInsets.all(4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Text(
                          '${i + 1}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                    if (on)
                      Align(
                        alignment: Alignment.topRight,
                        child: Icon(Icons.check_circle, color: context.accent),
                      ),
                  ],
                ),
              );
              return MoveTile<T>(
                key: ValueKey(x),
                item: x,
                together: _with(x).length,
                gap: 8,
                face: face,
                onDrop: (a, b) => widget.onOrder(movedOnto(l, _with(a), b)),
                child: InkWell(
                  key: widget.tileKey?.call(x, i) ?? Key('order_$i'),
                  onTap: () =>
                      setState(() => on ? _picked.remove(x) : _picked.add(x)),
                  child: face,
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
