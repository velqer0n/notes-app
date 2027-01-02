import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/chapter_rows.dart';
import '../../data/episodes.dart';
import '../../data/extra_chapters.dart';
import '../../data/models.dart';
import '../../data/title_parts.dart';
import '../theme.dart';
import 'attachments_view.dart' show EncryptedImage;
import 'watch_day.dart';

/// Chapters of a title in one card: a ribbon of the whole, a line for a
/// volume (or for ten), and folds over what is read and what is far ahead.
/// What a circle is and does is the grid's business.
class ChapterRowsCard extends StatefulWidget {
  final Node title;
  final List<ChapterVolume> volumes;

  /// How many there are is not known: no ribbon, no «из».
  final bool guess;

  /// «8.5» and others between the numbered ones.
  final List<ExtraChapter> between;
  final Widget Function(int i, int shown, double size) cell;
  final Widget Function(ExtraChapter e, double size) extra;

  /// Held and slid over circles; null = only to look at.
  final ({
    void Function(Object at) start,
    void Function(Object at) move,
    VoidCallback end,
    VoidCallback cancel,
  })?
  drag;

  /// A name was touched: what to do with [from]..[to]; [volume] is given when
  /// it is a whole one.
  final void Function(String what, int from, int to, ChapterVolume? volume)?
  onName;
  final void Function(ChapterVolume volume)? onHold;

  /// Parts being picked, by their places; null = not picking.
  final Set<int>? picked;
  final Widget footer;
  const ChapterRowsCard({
    super.key,
    required this.title,
    required this.volumes,
    required this.guess,
    required this.between,
    required this.cell,
    required this.extra,
    required this.drag,
    required this.onName,
    required this.onHold,
    required this.picked,
    required this.footer,
  });

  @override
  State<ChapterRowsCard> createState() => _ChapterRowsCardState();
}

class _ChapterRowsCardState extends State<ChapterRowsCard> {
  /// Lines that do not fold, by their first chapter. Kept while the card is
  /// on the screen: a volume read to its end does not fold under the finger.
  late Set<int> _open = openRows(t, widget.volumes);

  /// Folds that are looked into, and lines opened in them.
  final _into = <int>{}, _lines = <int>{};

  final _keys = <int, GlobalKey>{};

  /// What stands in the circles of a line, and how many of them in a row.
  final _laid =
      <int, ({List<Object> row, double step, double down, int per})>{};

  Node get t => widget.title;

  @override
  void didUpdateWidget(ChapterRowsCard old) {
    super.didUpdateWidget(old);
    if (old.title.id != t.id) {
      _open = openRows(t, widget.volumes);
      _into.clear();
      _lines.clear();
    }
  }

  GlobalKey _keyOf(int from) => _keys.putIfAbsent(from, GlobalKey.new);

  /// The circle under a finger, whatever line it has come to.
  Object? _at(Offset global) {
    ({double far, Object at})? best;
    for (final MapEntry(key: from, value: l) in _laid.entries) {
      final box = _keys[from]?.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || l.row.isEmpty) continue;
      final p = box.globalToLocal(global);
      final far = p.dy < 0
          ? -p.dy
          : p.dy > box.size.height
          ? p.dy - box.size.height
          : 0.0;
      if (best != null && best.far <= far) continue;
      final col = (p.dx / l.step).floor().clamp(0, l.per - 1);
      final row = (p.dy / l.down).floor().clamp(0, 9999);
      best = (
        far: far,
        at: l.row[(row * l.per + col).clamp(0, l.row.length - 1)],
      );
    }
    return best?.at;
  }

  Widget _cells(ChapterVolume v, ChapterRow r) => LayoutBuilder(
    builder: (context, c) {
      final per = ((c.maxWidth + 5) / 44).floor().clamp(4, 10);
      final step = (c.maxWidth + 5) / per, size = math.min(step - 5, 46.0);
      final last = widget.volumes.last.to;
      final row = <Object>[
        for (var i = r.from; i <= r.to; i++) ...[
          if (i == 1)
            for (final e in widget.between)
              if (_no(e) < 1) e,
          i,
          for (final e in widget.between)
            if (_no(e) > i && (_no(e) < i + 1 || i == last)) e,
        ],
      ];
      _laid[r.from] = (row: row, step: size + 5, down: size + 7, per: per);
      final wrap = Wrap(
        key: _keyOf(r.from),
        spacing: 5,
        runSpacing: 7,
        children: [
          for (final x in row)
            x is int
                ? widget.cell(x, v.shown(x), size)
                : widget.extra(x as ExtraChapter, size),
        ],
      );
      final drag = widget.drag;
      if (drag == null) return wrap;
      return GestureDetector(
        key: Key('epDrag_${r.from}'),
        onLongPressStart: (d) {
          final x = _at(d.globalPosition);
          if (x == null) return;
          HapticFeedback.selectionClick();
          drag.start(x);
        },
        onLongPressMoveUpdate: (d) {
          if (_at(d.globalPosition) case final x?) drag.move(x);
        },
        onLongPressEnd: (_) => drag.end(),
        onLongPressCancel: drag.cancel,
        child: wrap,
      );
    },
  );

  static double _no(ExtraChapter e) => double.parse(e.chapter!.number);

  String _range(ChapterVolume v, int a, int b) =>
      a == b ? '${v.shown(a)}' : '${v.shown(a)}–${v.shown(b)}';

  TextStyle get _dim => TextStyle(color: NColors.textDim, fontSize: 12);

  double _score(ChapterVolume v) {
    if (v.part < 0) return 0;
    final r = t.partRanges[v.part];
    return partScore(t, r);
  }

  Widget? _stars(ChapterVolume v) {
    final s = _score(v);
    if (s <= 0) return null;
    final text = s == s.roundToDouble()
        ? '${s.round()}'
        : s.toStringAsFixed(1).replaceAll('.', ',');
    return Text(
      '★$text',
      style: const TextStyle(color: NColors.yellow, fontSize: 12),
    );
  }

  Widget? _poster(ChapterVolume v) {
    if (v.part < 0) return null;
    final id = t.titleParts[v.part].poster;
    if (id.isEmpty || !t.attachments.any((a) => a.id == id)) return null;
    return ClipRRect(
      key: Key('partPoster_${v.part}'),
      borderRadius: BorderRadius.circular(5),
      child: SizedBox(
        width: 36,
        height: 50,
        child: EncryptedImage(
          attachmentId: id,
          fit: BoxFit.cover,
          cacheWidth: 108,
        ),
      ),
    );
  }

  /// A name has a line of its own over a long volume, or when it is long.
  bool _headed(ChapterVolume v) =>
      v.label.isNotEmpty && (v.rows.length != 1 || v.label.length > 8);

  Widget _tick(ChapterVolume v) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: Icon(
      widget.picked!.contains(v.part)
          ? Icons.check_circle
          : Icons.radio_button_unchecked,
      size: 18,
      color: widget.picked!.contains(v.part) ? context.accent : NColors.textDim,
    ),
  );

  void Function()? _hold(ChapterVolume v) =>
      v.part < 0 || widget.onHold == null ? null : () => widget.onHold!(v);

  Widget _head(ChapterVolume v) {
    final n = v.length, w = n > 0 ? watchedIn(t, v.from, v.to) : 0;
    final part = v.part < 0 ? null : t.titleParts[v.part];
    final soon = part?.ahead(episodeClock()) ?? false;
    return InkWell(
      key: Key('volume_${v.from}_${v.part}'),
      onTap: widget.onName == null
          ? null
          : () => widget.onName!(v.label, v.from, v.to, v),
      onLongPress: _hold(v),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            if (widget.picked != null && v.part >= 0) _tick(v),
            if (_poster(v) case final p?) ...[p, const SizedBox(width: 10)],
            Expanded(
              child: Text.rich(
                TextSpan(
                  text: v.label,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                  children: [
                    if (n > 0)
                      TextSpan(
                        text: ' · ${_range(v, v.from, v.to)}',
                        style: TextStyle(
                          color: NColors.textDim,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                  ],
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (_stars(v) case final s?) ...[s, const SizedBox(width: 8)],
            Text(
              soon
                  ? 'анонс'
                  : part != null && part.skip
                  ? 'не читаю'
                  : n <= 0
                  ? 'сколько глав — не указано'
                  : '$w из $n',
              style: _dim,
            ),
          ],
        ),
      ),
    );
  }

  /// A line: the name on the left, its circles on the right.
  Widget _line(ChapterVolume v, ChapterRow r, {bool folds = false}) {
    final n = r.to - r.from + 1, w = watchedIn(t, r.from, r.to);
    final own = v.label.isNotEmpty && !_headed(v);
    final name = own ? v.label : _range(v, r.from, r.to);
    final part = v.part < 0 ? null : t.titleParts[v.part];
    final cells = !folds || _lines.contains(r.from);
    final poster = own ? _poster(v) : null;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: NColors.textDim.withValues(alpha: 0.15)),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            SizedBox(
              width: cells ? 62 : 120,
              child: InkWell(
                key: Key('chapterName_${r.from}'),
                borderRadius: BorderRadius.circular(6),
                onTap: widget.onName == null
                    ? null
                    : () => widget.onName!(
                        own ? name : 'Главы $name',
                        r.from,
                        r.to,
                        own ? v : null,
                      ),
                onLongPress: own ? _hold(v) : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (own && widget.picked != null && v.part >= 0) _tick(v),
                      ?poster,
                      Text(
                        name,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.fade,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        own && part != null && part.skip
                            ? 'не читаю'
                            : w == n
                            ? '✓ $n'
                            : widget.guess
                            ? '$w'
                            : '$w/$n',
                        style: _dim.copyWith(
                          color: w == n ? context.accent : null,
                        ),
                      ),
                      if (own) ?_stars(v),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: cells
                  ? _cells(v, r)
                  : InkWell(
                      key: Key('chapterLine_${r.from}'),
                      onTap: () => setState(() => _lines.add(r.from)),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (own) Text(_range(v, r.from, r.to), style: _dim),
                            Icon(
                              Icons.expand_more,
                              size: 20,
                              color: NColors.textDim,
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _fold(ChapterFold f) {
    final first = widget.volumes[f.volumes.first];
    final last = widget.volumes[f.volumes.last];
    final a = f.rows.first.from, b = f.rows.last.to;
    final open = _into.contains(a);
    final named = f.whole && first.label.isNotEmpty;
    // «Тома 1–6» when they are numbered so, «Том 1 … Эпилог» otherwise.
    final no = RegExp(r'^Том (\d+)$');
    final x = no.firstMatch(first.label)?[1];
    final y = no.firstMatch(last.label)?[1];
    final name = !named
        ? 'Главы'
        : first == last
        ? first.label
        : x != null && y != null
        ? 'Тома $x–$y'
        : '${first.label} … ${last.label}';
    final range = '${first.shown(a)}–${last.shown(b)}';
    final n = f.rows.fold(0, (s, r) => s + r.to - r.from + 1);
    final w = watchedIn(t, a, b);
    final left = [
      for (final e in widget.between)
        if (!e.read && _no(e) >= a && _no(e) < b + 1) e.chapter!.number,
    ];
    final right = f.read
        ? left.isNotEmpty
              ? 'осталась ${left.take(3).join(', ')}'
              : switch (watchSpanOf(t, a, b)) {
                  (final from, final to) when from == to => dayLabel(from),
                  (final from, final to) => spanLabel(from, to),
                  _ => '',
                }
        : w > 0
        ? '$w из $n'
        : '$n гл.';
    return [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Material(
          color: NColors.background,
          borderRadius: BorderRadius.circular(9),
          child: InkWell(
            key: Key('chapterFold_$a'),
            borderRadius: BorderRadius.circular(9),
            onTap: () => setState(() {
              if (!_into.remove(a)) {
                _into.add(a);
                // A few: their circles at once.
                if (n <= chaptersUnfolded) {
                  _lines.addAll([for (final r in f.rows) r.from]);
                }
              }
            }),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 6, 10),
              child: Row(
                children: [
                  if (f.read)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Icon(Icons.check, size: 18, color: context.accent),
                    ),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: named ? name : '$name $range',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          if (named) TextSpan(text: ' · $range'),
                        ],
                      ),
                    ),
                  ),
                  Text(right, style: _dim),
                  Icon(
                    open ? Icons.expand_less : Icons.expand_more,
                    size: 20,
                    color: NColors.textDim,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      if (open)
        for (final k in f.volumes) ...[
          if (f.whole && _headed(widget.volumes[k])) _head(widget.volumes[k]),
          for (final r in f.rows)
            if (r.from >= widget.volumes[k].from &&
                r.to <= widget.volumes[k].to)
              _line(widget.volumes[k], r, folds: true),
        ],
    ];
  }

  /// To chapter [i]: its line is opened and brought into sight.
  void _go(int i) {
    for (final v in widget.volumes) {
      for (final r in v.rows) {
        if (i < r.from || i > r.to) continue;
        setState(() => _open.add(r.from));
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final at = _keys[r.from]?.currentContext;
          if (at == null || !at.mounted) return;
          unawaited(
            Scrollable.ensureVisible(
              at,
              alignment: 0.3,
              duration: const Duration(milliseconds: 250),
            ),
          );
        });
        return;
      }
    }
  }

  Widget _ribbon(int count) {
    final next = nextEpisode(t);
    final here = next <= count;
    final x = count < 2 ? 0.0 : (next - 1) / (count - 1);
    final seen = [for (var i = 1; i <= count; i++) isWatched(t, i)];
    final v = widget.volumes.lastWhere(
      (v) => v.from <= next && v.to >= next,
      orElse: () => widget.volumes.first,
    );
    return LayoutBuilder(
      builder: (context, c) => GestureDetector(
        key: const Key('chapterRibbon'),
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) => _go(
          (d.localPosition.dx / c.maxWidth * count).floor().clamp(
                0,
                count - 1,
              ) +
              1,
        ),
        child: Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 4),
          child: Column(
            children: [
              CustomPaint(
                size: Size(c.maxWidth, 10),
                painter: _Ribbon(
                  seen,
                  {for (final v in widget.volumes) v.from - 1},
                  context.accent,
                  NColors.textDim.withValues(alpha: 0.3),
                ),
              ),
              const SizedBox(height: 4),
              if (here)
                Align(
                  alignment: Alignment(x * 2 - 1, 0),
                  child: Text(
                    'вы здесь — ${v.shown(next)}',
                    style: TextStyle(color: context.accent, fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final volumes = widget.volumes;
    final count = volumes.fold(0, (a, v) => v.to > a ? v.to : a);
    // Where one reads now is always open, and stays so.
    final next = nextEpisode(t);
    for (final v in volumes) {
      for (final r in v.rows) {
        if (next >= r.from && next <= r.to) _open.add(r.from);
      }
    }
    _laid.clear();
    final pieces = chapterPieces(t, volumes, _open);
    final out = <Widget>[];
    int? headed;
    for (final p in pieces) {
      final v = volumes[p.volume];
      final inside = p.fold == null || !p.fold!.whole;
      if (inside && headed != p.volume && (_headed(v) || v.rows.isEmpty)) {
        headed = p.volume;
        out.add(_head(v));
      }
      if (p.row case final r?) out.add(_line(v, r));
      if (p.fold case final f?) out.addAll(_fold(f));
    }
    return Container(
      key: const Key('chapterRows'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.guess && count > chaptersUnfolded) _ribbon(count),
          ...out,
          widget.footer,
        ],
      ),
    );
  }
}

class _Ribbon extends CustomPainter {
  final List<bool> seen;

  /// Where a volume begins.
  final Set<int> starts;
  final Color on, off;
  const _Ribbon(this.seen, this.starts, this.on, this.off);

  @override
  void paint(Canvas canvas, Size size) {
    final step = size.width / seen.length;
    // Gaps between volumes only where there is room for them.
    final gap = starts.length * 6 < size.width ? 2.0 : 0.0;
    for (var a = 0; a < seen.length;) {
      var b = a + 1;
      while (b < seen.length && seen[b] == seen[a] && !starts.contains(b)) {
        b++;
      }
      final cut = b < seen.length && starts.contains(b) ? gap : 0.0;
      canvas.drawRRect(
        RRect.fromLTRBR(
          a * step,
          0,
          math.max(a * step + 1, b * step - cut),
          size.height,
          const Radius.circular(2),
        ),
        Paint()..color = seen[a] ? on : off,
      );
      a = b;
    }
  }

  @override
  bool shouldRepaint(_Ribbon old) => true;
}
