import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/story.dart';
import '../widgets/attachments_view.dart';
import 'reader_look.dart';

/// A stretch of a paragraph shown on a colour (a highlight, a found word).
class Tint {
  final int start;
  final int end;
  final Color color;
  const Tint(this.start, this.end, this.color);
}

/// What the reader's page asks of the screen around it.
class PageHost {
  final ReaderLook look;
  final String Function(int part) nameOf;

  /// Name of the volume that begins with this part ('' = none).
  final String Function(int part) volumeOf;
  final List<Tint> Function(StoryItem) tints;
  final bool Function(StoryItem) bookmarked;
  final void Function(String title) onLink;

  /// Held: the item and the letter under the finger.
  final void Function(StoryItem, int offset) onHold;
  final void Function(String attachmentId) onImage;

  /// What stands after the last paragraph of a part.
  final Widget Function(int part) ending;
  const PageHost({
    required this.look,
    required this.nameOf,
    required this.volumeOf,
    required this.tints,
    required this.bookmarked,
    required this.onLink,
    required this.onHold,
    required this.onImage,
    required this.ending,
  });
}

double _indentOf(StoryItem i, ReaderLook l) =>
    l.indent && i.kind == ItemKind.text ? l.size * 1.6 : 0;

double spaceBefore(StoryItem i, ReaderLook l) {
  if (i.index <= 0) return 0;
  final line = l.size * l.line;
  return switch (i.kind) {
    ItemKind.text => line * (l.space + (i.gap ? 0.5 : 0)),
    ItemKind.scene => line * 0.6,
    _ => line * 0.5,
  };
}

final _words = RegExp(r'[\p{L}\p{N}]+', unicode: true);

/// The nearer half of every word bold; the letters stay the same, so places
/// in the text do too.
List<InlineSpan> _boldStarts(String s, GestureRecognizer? tap) {
  final out = <InlineSpan>[];
  var at = 0;
  for (final m in _words.allMatches(s)) {
    final to = m.start + ((m.end - m.start) / 2).ceil();
    if (m.start > at) {
      out.add(TextSpan(text: s.substring(at, m.start), recognizer: tap));
    }
    out.add(
      TextSpan(
        text: s.substring(m.start, to),
        recognizer: tap,
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
    );
    at = to;
  }
  if (at < s.length) {
    out.add(TextSpan(text: s.substring(at), recognizer: tap));
  }
  return out;
}

/// The paragraph as it is drawn and measured: one and the same.
TextSpan itemSpan(
  StoryItem item,
  ReaderLook look, {
  List<Tint> tints = const [],
  GestureRecognizer? Function(String link)? tap,
}) {
  final cuts = <int>{
    for (final t in tints) ...[t.start, t.end],
  };
  final kids = <InlineSpan>[
    if (_indentOf(item, look) > 0)
      WidgetSpan(child: SizedBox(width: _indentOf(item, look))),
  ];
  var at = 0;
  for (final r in item.runs) {
    final end = at + r.text.length;
    final marks = [
      at,
      ...cuts.where((c) => c > at && c < end).toList()..sort(),
      end,
    ];
    for (var k = 0; k + 1 < marks.length; k++) {
      final from = marks[k];
      final to = marks[k + 1];
      if (from == to) continue;
      final tint = tints
          .where((t) => t.start <= from && t.end >= to)
          .lastOrNull;
      kids.add(
        TextSpan(
          text: look.bold ? null : item.text.substring(from, to),
          children: look.bold
              ? _boldStarts(
                  item.text.substring(from, to),
                  r.link == null ? null : tap?.call(r.link!),
                )
              : null,
          recognizer: r.link == null ? null : tap?.call(r.link!),
          style: TextStyle(
            fontWeight: r.bold ? FontWeight.bold : null,
            fontStyle: r.italic ? FontStyle.italic : null,
            backgroundColor: tint?.color,
            decoration: r.link == null ? null : TextDecoration.underline,
            decorationStyle: TextDecorationStyle.dotted,
            decorationColor: look.page.dim,
          ),
        ),
      );
    }
    at = end;
  }
  return TextSpan(style: look.style, children: kids);
}

TextAlign _align(ReaderLook l) =>
    l.justify ? TextAlign.justify : TextAlign.start;

/// One item of the story.
class StoryRow extends StatefulWidget {
  final StoryItem item;
  final PageHost host;

  /// In pages a picture has a height of its own.
  final double? imageHeight;
  const StoryRow(this.item, this.host, {super.key, this.imageHeight});

  @override
  State<StoryRow> createState() => _StoryRowState();
}

class _StoryRowState extends State<StoryRow> {
  final _links = <TapGestureRecognizer>[];
  final _text = GlobalKey();

  void _drop() {
    for (final l in _links) {
      l.dispose();
    }
    _links.clear();
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final h = widget.host;
    final look = h.look;
    final page = look.page;
    switch (item.kind) {
      case ItemKind.heading:
        final vol = h.volumeOf(item.part);
        return Padding(
          padding: EdgeInsets.only(
            top: look.size,
            bottom: look.size * look.line,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (vol.isNotEmpty)
                Padding(
                  padding: EdgeInsets.only(bottom: look.size * 0.4),
                  child: Text(
                    vol,
                    textAlign: TextAlign.center,
                    textScaler: TextScaler.noScaling,
                    style: look.style.copyWith(
                      color: page.dim,
                      fontSize: look.size * 0.9,
                    ),
                  ),
                ),
              Text(
                h.nameOf(item.part),
                textAlign: TextAlign.center,
                textScaler: TextScaler.noScaling,
                style: look.style.copyWith(
                  fontSize: look.size * 1.35,
                  height: 1.25,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        );
      case ItemKind.end:
        return h.ending(item.part);
      case ItemKind.scene:
        return SizedBox(
          height: look.size * look.line,
          child: Center(
            child: Text(
              '* * *',
              textScaler: TextScaler.noScaling,
              style: look.style.copyWith(height: 1, color: page.dim),
            ),
          ),
        );
      case ItemKind.image:
        final b = item.image!;
        final pic = EncryptedImage(
          attachmentId: b.ref,
          fit: widget.imageHeight == null ? BoxFit.fitWidth : BoxFit.contain,
          cacheWidth: 1080,
        );
        final caption = b.text.trim();
        return GestureDetector(
          onTap: () => h.onImage(b.ref),
          child: Align(
            alignment: switch (b.align) {
              'left' => Alignment.centerLeft,
              'right' => Alignment.centerRight,
              _ => Alignment.center,
            },
            heightFactor: widget.imageHeight == null ? 1 : null,
            child: FractionallySizedBox(
              widthFactor: b.width,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.imageHeight != null)
                    Expanded(child: pic)
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: 60,
                        minWidth: double.infinity,
                      ),
                      child: pic,
                    ),
                  if (caption.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        caption,
                        textAlign: TextAlign.center,
                        textScaler: TextScaler.noScaling,
                        style: look.style.copyWith(
                          fontSize: look.size * 0.8,
                          color: page.dim,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      case ItemKind.text:
        _drop();
        final text = RichText(
          key: _text,
          textAlign: _align(look),
          text: itemSpan(
            item,
            look,
            tints: h.tints(item),
            tap: (link) {
              final r = TapGestureRecognizer()..onTap = () => h.onLink(link);
              _links.add(r);
              return r;
            },
          ),
        );
        return GestureDetector(
          onLongPressStart: (d) {
            final box = _text.currentContext?.findRenderObject();
            var at = 0;
            if (box is RenderParagraph) {
              at = box
                  .getPositionForOffset(box.globalToLocal(d.globalPosition))
                  .offset;
              if (_indentOf(item, look) > 0) at--;
            }
            h.onHold(item, at.clamp(0, item.text.length));
          },
          child: !h.bookmarked(item)
              ? SizedBox(width: double.infinity, child: text)
              : Stack(
                  clipBehavior: Clip.none,
                  children: [
                    SizedBox(width: double.infinity, child: text),
                    Positioned(
                      left: -math.min(look.margin, 16.0),
                      top: look.size * (look.line - 1) / 2,
                      child: Icon(
                        Icons.bookmark,
                        size: math.min(look.margin, 14.0),
                        color: const Color(0xFFE57373),
                      ),
                    ),
                  ],
                ),
        );
    }
  }
}

/// Text that scrolls down: one part, or all of them. It can start at any
/// paragraph without laying out what is before it.
class ScrollText extends StatefulWidget {
  final List<StoryItem> items;
  final PageHost host;
  final int start;
  final double into;

  /// The item at the top of the screen and how much of it has gone up;
  /// [low] and [lowInto] = the same for the bottom of the screen; [atEnd] =
  /// the last item is seen.
  final void Function(
    int item,
    double into,
    bool atEnd,
    int low,
    double lowInto,
  )
  onMove;

  /// Scrolls by itself, points a second (0 = no).
  final double auto;
  final VoidCallback? onAutoEnd;

  /// Told the way to turn a screenful, while this text is the one read.
  final ValueSetter<void Function(int)>? onTurner;
  const ScrollText({
    this.onTurner,
    super.key,
    required this.items,
    required this.host,
    required this.start,
    this.into = 0,
    required this.onMove,
    this.auto = 0,
    this.onAutoEnd,
  });

  @override
  State<ScrollText> createState() => ScrollTextState();
}

class ScrollTextState extends State<ScrollText>
    with SingleTickerProviderStateMixin {
  final _c = ScrollController();
  final _view = GlobalKey();
  final _centre = GlobalKey();
  final _shown = <int, BuildContext>{};
  late int _anchor = widget.start.clamp(0, widget.items.length - 1);
  late int _top = _anchor;
  late double _into = widget.into;
  late final Ticker _ticker = createTicker(_tick);
  Duration _last = Duration.zero;
  bool _held = false;

  @override
  void initState() {
    super.initState();
    _c.addListener(_look);
    widget.onTurner?.call(turn);
    WidgetsBinding.instance.addPostFrameCallback((_) => _settle());
    _run();
  }

  @override
  void didUpdateWidget(ScrollText oldWidget) {
    super.didUpdateWidget(oldWidget);
    widget.onTurner?.call(turn);
    if (!oldWidget.host.look.sameLayout(widget.host.look) ||
        oldWidget.items.length != widget.items.length) {
      go(_top, _into);
    }
    if ((oldWidget.auto > 0) != (widget.auto > 0)) _run();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _c.dispose();
    super.dispose();
  }

  /// A screenful on (1) or back (−1), a line of the old one left in sight.
  void turn(int way) {
    if (!_c.hasClients) return;
    final p = _c.position;
    final to = (p.pixels + way * p.viewportDimension * 0.88).clamp(
      p.minScrollExtent,
      p.maxScrollExtent,
    );
    unawaited(
      _c
          .animateTo(
            to,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          )
          // The listener hears of the move before it is laid out.
          .then(
            (_) => WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _look();
            }),
          ),
    );
  }

  void _run() {
    if (widget.auto > 0) {
      _last = Duration.zero;
      if (!_ticker.isActive) _ticker.start();
    } else {
      _ticker.stop();
    }
  }

  void _tick(Duration now) {
    final dt = (now - _last).inMicroseconds / 1e6;
    _last = now;
    if (_held || !_c.hasClients || dt > 0.5) return;
    final p = _c.position;
    if (p.pixels >= p.maxScrollExtent) {
      _ticker.stop();
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => widget.onAutoEnd?.call(),
      );
      return;
    }
    _c.jumpTo(math.min(p.pixels + widget.auto * dt, p.maxScrollExtent));
  }

  /// Shows [item] at the top, [into] of it scrolled past.
  void go(int item, [double into = 0]) {
    setState(() {
      _anchor = _top = item.clamp(0, widget.items.length - 1);
      _into = into;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _settle());
  }

  /// After a new anchor is laid out: the exact spot in it.
  void _settle() {
    if (!mounted || !_c.hasClients) return;
    final box = _shown[_anchor]?.findRenderObject();
    var to = 0.0;
    if (box is RenderBox && box.hasSize) to = box.size.height * _into;
    final p = _c.position;
    final sliver = _centre.currentContext?.findRenderObject();
    if (sliver is RenderSliver) {
      // Near the end the page is filled with what is before.
      final below = sliver.geometry?.scrollExtent ?? double.infinity;
      to = math.min(to, below - p.viewportDimension);
    }
    _c.jumpTo(math.max(to, p.minScrollExtent));
    _look();
  }

  void _look() {
    final view = _view.currentContext?.findRenderObject();
    if (view is! RenderBox || !view.hasSize) return;
    int? top;
    var into = 0.0;
    var end = false;
    var low = 0;
    var lowInto = 0.0;
    for (final e in _shown.entries) {
      final box = e.value.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final y = box.localToGlobal(Offset.zero, ancestor: view).dy;
      final h = box.size.height;
      if (y + h > 1 && y < view.size.height && (top == null || e.key < top)) {
        top = e.key;
        into = h <= 0 ? 0 : (-y / h).clamp(0.0, 1.0);
      }
      if (y < view.size.height && e.key >= low) {
        low = e.key;
        lowInto = h <= 0 ? 1 : ((view.size.height - y) / h).clamp(0.0, 1.0);
      }
      if (e.key == widget.items.length - 1 && y < view.size.height) end = true;
    }
    if (top == null) return;
    _top = top;
    _into = into;
    widget.onMove(top, into, end, low, lowInto);
  }

  Widget _row(int i) {
    final item = widget.items[i];
    return _Seen(
      index: i,
      shown: _shown,
      child: Padding(
        padding: EdgeInsets.only(
          // A part opens with the bars over it: its name stands below them.
          top: item.kind == ItemKind.heading
              ? 40
              : spaceBefore(item, widget.host.look),
        ),
        child: StoryRow(item, widget.host),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final side = EdgeInsets.symmetric(horizontal: widget.host.look.margin);
    return Listener(
      onPointerDown: (_) => _held = true,
      onPointerUp: (_) => _held = false,
      onPointerCancel: (_) => _held = false,
      child: CustomScrollView(
        key: _view,
        controller: _c,
        center: _centre,
        slivers: [
          SliverPadding(
            padding: side,
            sliver: SliverList.builder(
              itemCount: _anchor,
              itemBuilder: (_, i) => _row(_anchor - 1 - i),
            ),
          ),
          SliverPadding(
            key: _centre,
            padding: side,
            sliver: SliverList.builder(
              itemCount: widget.items.length - _anchor,
              itemBuilder: (_, i) => _row(_anchor + i),
            ),
          ),
        ],
      ),
    );
  }
}

/// Tells which rows are laid out now.
class _Seen extends StatefulWidget {
  final int index;
  final Map<int, BuildContext> shown;
  final Widget child;
  _Seen({required this.index, required this.shown, required this.child})
    : super(key: ValueKey(index));

  @override
  State<_Seen> createState() => _SeenState();
}

class _SeenState extends State<_Seen> {
  @override
  void initState() {
    super.initState();
    widget.shown[widget.index] = context;
  }

  @override
  void dispose() {
    if (widget.shown[widget.index] == context) {
      widget.shown.remove(widget.index);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A piece of an item on a page: [height] of it from [top].
class PageSlice {
  final StoryItem item;

  /// Its place in the list that was paged.
  final int at;
  final double before;
  final double top;
  final double height;
  final double full;
  const PageSlice(
    this.item,
    this.at, {
    this.before = 0,
    this.top = 0,
    required this.height,
    required this.full,
  });
}

/// Lays [items] of one part out on pages of [size].
List<List<PageSlice>> paginate(
  List<StoryItem> items,
  ReaderLook look,
  Size size, {
  String Function(int part)? nameOf,
  String Function(int part)? volumeOf,
}) {
  final pages = <List<PageSlice>>[[]];
  var used = 0.0;
  void turn() {
    pages.add([]);
    used = 0;
  }

  double textHeight(String t, TextStyle s, [double? width]) {
    final p = TextPainter(
      text: TextSpan(text: t, style: s),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout(maxWidth: width ?? size.width);
    final h = p.height;
    p.dispose();
    return h;
  }

  for (final (at, item) in items.indexed) {
    final before = pages.last.isEmpty ? 0.0 : spaceBefore(item, look);
    double? whole;
    switch (item.kind) {
      case ItemKind.end:
        continue;
      case ItemKind.heading:
        final vol = volumeOf?.call(item.part) ?? '';
        whole =
            look.size * (1 + look.line) +
            textHeight(
              nameOf?.call(item.part) ?? '',
              look.style.copyWith(
                fontSize: look.size * 1.35,
                height: 1.25,
                fontWeight: FontWeight.bold,
              ),
            ) +
            (vol.isEmpty
                ? 0
                : look.size * 0.4 +
                      textHeight(
                        vol,
                        look.style.copyWith(fontSize: look.size * 0.9),
                      ));
      case ItemKind.scene:
        whole = look.size * look.line;
      case ItemKind.image:
        final width = size.width * item.image!.width;
        final caption = item.image!.text.trim();
        whole =
            math.min(size.height * 0.7, width * 0.75) +
            (caption.isEmpty
                ? 0
                : 4 +
                      textHeight(
                        caption,
                        look.style.copyWith(fontSize: look.size * 0.8),
                        width,
                      ));
      case ItemKind.text:
        break;
    }
    if (whole != null) {
      if (used + before + whole > size.height && pages.last.isNotEmpty) turn();
      final gap = pages.last.isEmpty ? 0.0 : before;
      final h = math.min(whole, size.height);
      pages.last.add(PageSlice(item, at, before: gap, height: h, full: whole));
      used += gap + h;
      continue;
    }
    final p = TextPainter(
      text: itemSpan(item, look),
      textDirection: TextDirection.ltr,
      textAlign: _align(look),
    );
    final set = _indentOf(item, look);
    if (set > 0) {
      p.setPlaceholderDimensions([
        PlaceholderDimensions(
          size: Size(set, 0),
          alignment: PlaceholderAlignment.bottom,
        ),
      ]);
    }
    p.layout(minWidth: size.width, maxWidth: size.width);
    final lines = [for (final l in p.computeLineMetrics()) l.height];
    final full = p.height;
    p.dispose();
    var from = 0;
    var top = 0.0;
    while (from < lines.length) {
      final gap = pages.last.isEmpty || from > 0 ? 0.0 : before;
      var n = 0;
      var h = 0.0;
      while (from + n < lines.length &&
          used + gap + h + lines[from + n] <= size.height + 0.01) {
        h += lines[from + n];
        n++;
      }
      final left = lines.length - from - n;
      final fresh = pages.last.isEmpty;
      // No lonely first or last line where it can be helped.
      if (!fresh && left > 0 && n == 1) n = 0;
      if (left == 1 && n > 2) n--;
      if (n == 0) {
        if (!fresh) {
          turn();
          continue;
        }
        n = 1; // a letter taller than the page
      }
      h = lines.skip(from).take(n).fold(0.0, (a, b) => a + b);
      pages.last.add(
        PageSlice(item, at, before: gap, top: top, height: h, full: full),
      );
      used += gap + h;
      top += h;
      from += n;
      if (from < lines.length) turn();
    }
  }
  return pages;
}

/// Pages turned sideways. The parts before and after are laid out too, so
/// turning goes on from one part to the next.
class PagedText extends StatefulWidget {
  /// Items of each part, heading first.
  final List<StoryItem> Function(int part) itemsOf;
  final int parts;
  final PageHost host;
  final int part;
  final int start;
  final double into;
  final void Function(int part, int item, double into, int page, int pages)
  onMove;
  const PagedText({
    super.key,
    required this.itemsOf,
    required this.parts,
    required this.host,
    required this.part,
    required this.start,
    this.into = 0,
    required this.onMove,
  });

  @override
  State<PagedText> createState() => PagedTextState();
}

class PagedTextState extends State<PagedText> {
  final _pages = <int, List<List<PageSlice>>>{};
  Size _size = Size.zero;
  late int _part = widget.part;
  late int _item = widget.start;
  late double _into = widget.into;

  /// (part, page) of every page that can be turned to now.
  List<(int, int)> _run = const [];
  PageController? _c;
  int _shown = 0;
  int _rev = 0;

  List<List<PageSlice>> _of(int part) => _pages[part] ??= paginate(
    widget.itemsOf(part),
    widget.host.look,
    _size,
    nameOf: widget.host.nameOf,
    volumeOf: widget.host.volumeOf,
  );

  int _pageFor(int part, int item, double into) {
    final pages = _of(part);
    var best = 0;
    for (final (n, p) in pages.indexed) {
      for (final s in p) {
        if (s.at < item || s.at == item && s.top <= into * s.full + 0.5) {
          best = n;
        }
      }
    }
    return best;
  }

  void _gather() {
    _run = [
      for (final p in [_part - 1, _part, _part + 1])
        if (p >= 0 && p < widget.parts)
          for (var i = 0; i < _of(p).length; i++) (p, i),
    ];
    _shown = math.max(0, _run.indexOf((_part, _pageFor(_part, _item, _into))));
    final old = _c;
    _c = PageController(initialPage: _shown);
    _rev++;
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _tell());
  }

  void _tell() {
    if (!mounted || _run.isEmpty) return;
    final (part, page) = _run[_shown];
    final slices = _of(part)[page];
    final s = slices.firstOrNull;
    _part = part;
    _item = s?.at ?? 0;
    _into = s == null || s.full <= 0 ? 0 : s.top / s.full;
    widget.onMove(part, _item, _into, page, _of(part).length);
  }

  void go(int part, int item, [double into = 0]) => setState(() {
    _part = part.clamp(0, widget.parts - 1);
    _item = item;
    _into = into;
    _gather();
  });

  /// Whether these words are on the page shown now.
  bool shows(int part, int item, double into) {
    if (_run.isEmpty || _size == Size.zero) return false;
    final (p, page) = _run[_shown];
    return p == part && _pageFor(part, item, into) == page;
  }

  void turn(int by) {
    final to = _shown + by;
    if (to < 0 || to >= _run.length) return;
    _c?.animateToPage(
      to,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
    );
  }

  @override
  void didUpdateWidget(PagedText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.host.look.sameLayout(widget.host.look)) _size = Size.zero;
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final m = widget.host.look.margin;
      final size = Size(
        math.max(40, box.maxWidth - 2 * m),
        math.max(40, box.maxHeight - 16),
      );
      if (size != _size) {
        _size = size;
        _pages.clear();
        _gather();
      }
      return NotificationListener<ScrollEndNotification>(
        onNotification: (_) {
          // At rest in another part: its neighbours come next.
          final here = _run[_shown].$1;
          final wants = [
            for (final p in [here - 1, here, here + 1])
              if (p >= 0 && p < widget.parts) p,
          ];
          final have = {for (final r in _run) r.$1};
          if (have.length != wants.length || !have.containsAll(wants)) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) setState(_gather);
            });
          }
          return false;
        },
        child: PageView.builder(
          key: ValueKey(_rev),
          controller: _c,
          itemCount: _run.length,
          onPageChanged: (i) {
            _shown = i;
            _tell();
          },
          itemBuilder: (context, i) {
            final (part, page) = _run[i];
            return Padding(
              padding: EdgeInsets.fromLTRB(m, 8, m, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final s in _of(part)[page]) ...[
                    if (s.before > 0) SizedBox(height: s.before),
                    SizedBox(
                      height: s.height,
                      child: s.height >= s.full - 0.01
                          ? _whole(s)
                          : ClipRect(
                              child: OverflowBox(
                                alignment: Alignment.topCenter,
                                minHeight: 0,
                                maxHeight: double.infinity,
                                child: Transform.translate(
                                  offset: Offset(0, -s.top),
                                  child: _whole(s),
                                ),
                              ),
                            ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      );
    },
  );

  Widget _whole(PageSlice s) => StoryRow(
    s.item,
    widget.host,
    imageHeight: s.item.kind == ItemKind.image ? s.height : null,
  );
}
