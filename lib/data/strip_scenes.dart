/// A manhwa is one long strip, cut into pages of the same height wherever
/// the knife fell. Here it is found where the pictures end, and the strip is
/// cut there instead.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// What is known of a page row by row.
class StripRows {
  final int width, height;

  /// 0: the row is of one colour, nothing is drawn across it; the more, the
  /// more is drawn.
  final Uint8List busy;

  /// How light the row is.
  final Uint8List tone;

  /// The first and the last row, [edgeFields] fields of three colours.
  final Uint8List first, last;

  /// It moves (.gif): joined with others it would stand still, so it stays
  /// a page of its own.
  final bool moves;
  const StripRows(
    this.width,
    this.height,
    this.busy,
    this.tone,
    this.first,
    this.last, {
    this.moves = false,
  });
}

const edgeFields = 80;

/// Looks at the rows of a picture of [w] by [h] points, RGBA.
StripRows readRows(Uint8List rgba, int w, int h) {
  final busy = Uint8List(h), tone = Uint8List(h);
  // A thin line down the page is the frame of a caption, not nothing.
  final many = w ~/ 800;
  final seen = Uint32List(16);
  for (var y = 0; y < h; y++) {
    final o = y * w * 4;
    // The colour of the row is the commonest of its points, by lightness.
    seen.fillRange(0, 16, 0);
    for (var x = 0; x < w; x += 5) {
      final q = o + x * 4;
      seen[(rgba[q] * 3 + rgba[q + 1] * 6 + rgba[q + 2]) ~/ 10 >> 4]++;
    }
    var top = 0;
    for (var i = 1; i < 16; i++) {
      if (seen[i] > seen[top]) top = i;
    }
    var (r, g, b, n) = (0, 0, 0, 0);
    for (var x = 0; x < w; x += 5) {
      final q = o + x * 4;
      if ((rgba[q] * 3 + rgba[q + 1] * 6 + rgba[q + 2]) ~/ 10 >> 4 != top) {
        continue;
      }
      r += rgba[q];
      g += rgba[q + 1];
      b += rgba[q + 2];
      n++;
    }
    r = r ~/ n;
    g = g ~/ n;
    b = b ~/ n;
    tone[y] = (r * 3 + g * 6 + b) ~/ 10;
    var off = 0;
    for (var q = o; q < o + w * 4; q += 4) {
      // The noise of packing is not a drawing.
      if ((rgba[q] - r).abs() > 22 ||
          (rgba[q + 1] - g).abs() > 22 ||
          (rgba[q + 2] - b).abs() > 22) {
        off++;
      }
    }
    busy[y] = off <= many ? 0 : math.max(1, off * 255 ~/ w);
  }
  Uint8List edge(int y) {
    final out = Uint8List(edgeFields * 3);
    for (var i = 0; i < edgeFields; i++) {
      final from = i * w ~/ edgeFields;
      final to = math.max(from + 1, (i + 1) * w ~/ edgeFields);
      for (var c = 0; c < 3; c++) {
        var sum = 0;
        for (var x = from; x < to; x++) {
          sum += rgba[(y * w + x) * 4 + c];
        }
        out[i * 3 + c] = sum ~/ (to - from);
      }
    }
    return out;
  }

  return StripRows(w, h, busy, tone, edge(0), edge(h - 1));
}

/// Rows read in pieces, from the top down, as one page.
StripRows joinedRows(List<StripRows> l, {bool moves = false}) =>
    l.length == 1 && !moves
    ? l.single
    : StripRows(
        l.first.width,
        l.fold(0, (a, r) => a + r.height),
        Uint8List.fromList([for (final r in l) ...r.busy]),
        Uint8List.fromList([for (final r in l) ...r.tone]),
        l.first.first,
        l.last.last,
        moves: moves,
      );

enum SceneMode {
  /// The same pages, only cut between the pictures.
  seams,

  /// Every picture a page of its own.
  scenes,
}

/// Rows [top]..[top]+[rows] of page [page], [height] of them in the new one.
typedef ScenePart = ({int page, int top, int rows, int height});

class ScenePage {
  final List<ScenePart> parts;

  /// It ends in the middle of a picture: that is longer than a page may be.
  final bool torn;
  const ScenePage(this.parts, {this.torn = false});
  int get height => parts.fold(0, (a, p) => a + p.height);
}

class ScenePlan {
  final int width;
  final List<ScenePage> pages;

  /// After which pages (from 0) the old ones were cut through a picture.
  final List<int> bad;

  /// Rows of empty space left out, and of all there were.
  final int dropped, total;

  /// Rows of the whole strip after which a new page begins, and whether a
  /// picture is parted there.
  final List<(int, bool)> cuts;

  /// Pages (from 0) whose end should be looked at: a picture is parted there
  /// or the empty place is narrow.
  final List<int> doubt;
  const ScenePlan(
    this.width,
    this.pages,
    this.bad, {
    this.dropped = 0,
    this.total = 0,
    this.cuts = const [],
    this.doubt = const [],
  });

  int get torn => pages.where((p) => p.torn).length;

  /// Page [i] is the old page number it was, untouched; null: made anew.
  int? same(int i, List<StripRows> old) {
    final l = pages[i].parts;
    if (l.length != 1) return null;
    final p = l.single;
    return p.top == 0 && p.rows == old[p.page].height ? p.page : null;
  }

  /// Where row [row] (of the old page [page]) is now. What was left out is
  /// at the nearest place that stayed.
  (int, double) placeOf(int page, double row) {
    (int, double)? before;
    for (final (i, x) in pages.indexed) {
      var y = 0.0;
      for (final p in x.parts) {
        final k = p.height / p.rows;
        if (p.page == page && row < p.top + p.rows) {
          return (i, y + math.max(0, row - p.top) * k);
        }
        y += p.height;
        if (p.page <= page) before = (i, y - 1);
      }
    }
    return before ?? (0, 0);
  }
}

/// The whole strip in rows of one width.
class _Strip {
  final List<StripRows> pages;
  final int width;

  /// Where each page begins; the last is the end of all.
  final starts = <int>[0];
  late final Uint8List busy, tone;

  _Strip(this.pages) : width = _usual(pages) {
    for (final p in pages) {
      starts.add(
        starts.last + math.max(1, (p.height * width / p.width)).round(),
      );
    }
    busy = Uint8List(starts.last);
    tone = Uint8List(starts.last);
    for (final (i, p) in pages.indexed) {
      final n = starts[i + 1] - starts[i];
      for (var y = 0; y < n; y++) {
        final from = math.min(p.height - 1, y * p.height ~/ n);
        busy[starts[i] + y] = p.busy[from];
        tone[starts[i] + y] = p.tone[from];
      }
    }
  }

  int get length => starts.last;

  /// The commonest width by height, the wider of two alike.
  static int _usual(List<StripRows> l) {
    final by = <int, int>{};
    for (final p in l) {
      by[p.width] = (by[p.width] ?? 0) + p.height;
    }
    return by.entries
        .reduce(
          (a, b) =>
              b.value > a.value || b.value == a.value && b.key > a.key ? b : a,
        )
        .key;
  }

  /// Runs of empty rows at least [least] tall.
  List<(int, int)> bands(int least) {
    final out = <(int, int)>[];
    var from = -1;
    for (var y = 0; y <= length; y++) {
      if (y < length && busy[y] == 0) {
        if (from < 0) from = y;
      } else if (from >= 0) {
        if (y - from >= least) out.add((from, y));
        from = -1;
      }
    }
    return out;
  }

  /// The picture goes on from page [i] to the next: the two rows are alike.
  bool goesOn(int i) {
    if (pages[i].moves || pages[i + 1].moves) return false;
    final a = pages[i].last, b = pages[i + 1].first;
    var off = 0;
    for (var k = 0; k < a.length; k++) {
      off += (a[k] - b[k]).abs();
    }
    return off <= a.length * 24;
  }

  /// Borders where one thing ends and another begins.
  late final forced = {
    for (var i = 0; i + 1 < pages.length; i++)
      if (!goesOn(i)) starts[i + 1],
  };

  /// Little room around the cut, or none.
  bool narrow(int at) {
    if (forced.contains(at)) return false;
    final room = math.max(8, width ~/ 40);
    var a = at, b = at;
    while (a > 0 && at - a < room && busy[a - 1] == 0) {
      a--;
    }
    while (b < length && b - at < room && busy[b] == 0) {
      b++;
    }
    return b - a < room;
  }

  /// How good it is to cut in the band [x] in place of [near], less is
  /// better: a wide place between two groups is worth going further for.
  double cost((int, int) x, int near) {
    final far = near < x.$1
        ? x.$1 - near
        : near > x.$2
        ? near - x.$2
        : 0;
    return far / width - math.min(x.$2 - x.$1, width * 0.45) / width * 2.5;
  }

  bool quiet(int at) {
    for (var y = math.max(0, at - 2); y < math.min(length, at + 2); y++) {
      if (busy[y] > 0) return false;
    }
    return true;
  }

  /// The emptiest row of [from]..[to], the nearest to [near] of those alike.
  int calmest(int from, int to, int near) {
    var best = near.clamp(from, to), least = 1 << 30;
    for (var y = from; y < to; y++) {
      final d = busy[y] * 64 + (y - near).abs() * 640 ~/ math.max(1, width);
      if (d < least) (best, least) = (y, d);
    }
    return best;
  }
}

/// How tall a new page may be: more does not fit into the memory of a phone.
int _tallest(_Strip s) => math.min(
  60000,
  math.max(
    math.min(s.width * 20, 24000000 ~/ s.width),
    s.pages.map((p) => p.height * s.width ~/ p.width).fold(0, math.max),
  ),
);

/// Old pages cut through a picture, those after which it goes on.
List<int> tornAfter(List<StripRows> pages) {
  if (pages.length < 2) return const [];
  final s = _Strip(pages);
  return [
    for (var i = 0; i + 1 < pages.length; i++)
      if (!s.quiet(s.starts[i + 1]) && s.goesOn(i)) i,
  ];
}

/// How [pages] are to be cut. [gapMost]: empty space taller than so many
/// widths is made that tall; null: it stays. [at]: cut there and nowhere
/// else, as it was put right by hand.
ScenePlan planScenes(
  List<StripRows> pages, {
  SceneMode mode = SceneMode.seams,
  double? gapMost,
  List<int>? at,
}) {
  if (pages.isEmpty) return const ScenePlan(0, [], []);
  final s = _Strip(pages);
  final bad = tornAfter(pages);
  final still = [
    for (final (i, p) in pages.indexed)
      if (p.moves) (s.starts[i], s.starts[i + 1]),
  ];
  bool inStill(int y) => still.any((m) => y > m.$1 && y < m.$2);
  final cuts = [
    for (final c
        in at != null
            ? _byHand(s, at)
            : mode == SceneMode.seams
            ? _seams(s, bad)
            : _scenes(s))
      if (!inStill(c.$1)) c,
  ];
  // Rows to be left out.
  final out = <(int, int)>[];
  if (gapMost != null) {
    final most = math.max(8, (s.width * gapMost).round());
    for (final (a, b) in s.bands(most + 1)) {
      // One that turns from dark to light would jump.
      if ((s.tone[a] - s.tone[b - 1]).abs() > 10) continue;
      if (still.any((m) => a < m.$2 && b > m.$1)) continue;
      final half = most ~/ 2;
      out.add((a + half, b - (most - half)));
    }
  }
  final edges = [0, ...cuts.map((c) => c.$1), s.length];
  final torn = {
    for (final c in cuts)
      if (c.$2) c.$1,
  };
  final made = <ScenePage>[];
  var dropped = 0;
  for (var i = 0; i + 1 < edges.length; i++) {
    final parts = <ScenePart>[];
    var at = edges[i];
    final end = edges[i + 1];
    for (final (a, b) in [...out, (end, end)]) {
      if (b <= at || a > end) continue;
      _take(s, at, math.min(a, end), parts);
      dropped += math.max(0, math.min(b, end) - math.max(a, at));
      at = math.max(at, math.min(b, end));
    }
    if (parts.isNotEmpty) {
      made.add(ScenePage(parts, torn: torn.contains(end)));
    }
  }
  return ScenePlan(
    s.width,
    made,
    bad,
    dropped: dropped,
    total: s.length,
    cuts: cuts,
    doubt: [
      // Every page but the last ends at a cut.
      if (made.length == cuts.length + 1)
        for (final (i, c) in cuts.indexed)
          if (s.narrow(c.$1)) i,
    ],
  );
}

List<(int, bool)> _byHand(_Strip s, List<int> at) => [
  for (final y in {...at}.toList()..sort())
    if (y > 0 && y < s.length) (y, !s.quiet(y) && !s.forced.contains(y)),
];

/// The whole strip for putting cuts right by hand.
class StripSheet {
  final _Strip _s;
  StripSheet(List<StripRows> pages) : _s = _Strip(pages);
  int get width => _s.width;
  int get length => _s.length;

  /// Row [y] of the whole for row [row] of page [page], and back.
  int rowOf(int page, double row) {
    final n = _s.starts[page + 1] - _s.starts[page];
    return (_s.starts[page] + row * n / _s.pages[page].height).round();
  }

  (int, double) placeOf(int y) {
    for (var i = 0; i < _s.pages.length; i++) {
      if (y < _s.starts[i + 1]) {
        final n = _s.starts[i + 1] - _s.starts[i];
        return (i, (y - _s.starts[i]) * _s.pages[i].height / n);
      }
    }
    return (_s.pages.length - 1, _s.pages.last.height - 1);
  }

  /// Rows [a]..[b] as rows of the pages.
  List<ScenePart> partsOf(int a, int b) {
    final out = <ScenePart>[];
    _take(_s, math.max(0, a), math.min(_s.length, b), out);
    return out;
  }

  /// Empty places around [y], the best first: wide and near.
  List<int> placesNear(int y) {
    final w = _s.width;
    final l = [
      for (final (a, b) in _s.bands(math.max(4, w ~/ 200)))
        if (a > 0 && b < _s.length && (a + b) ~/ 2 != y)
          if (((a + b) ~/ 2 - y).abs() <= w * 3) (a, b),
    ];
    double cost((int, int) x) => _s.cost(x, y);
    l.sort((p, q) => cost(p).compareTo(cost(q)));
    return [for (final (a, b) in l.take(8)) (a + b) ~/ 2];
  }

  /// [y] moved into the empty place it all but touches.
  int snap(int y) {
    final near = _s.width ~/ 25;
    if (_s.quiet(y)) return y;
    for (var d = 1; d <= near; d++) {
      for (final k in [y - d, y + d]) {
        if (k > 2 && k < _s.length - 2 && _s.quiet(k)) return k;
      }
    }
    return y;
  }

  bool quiet(int y) => _s.quiet(y);

  /// No page may be taller.
  int get tallest => _tallest(_s);
}

/// Rows [a]..[b] of the strip, as rows of its pages.
void _take(_Strip s, int a, int b, List<ScenePart> into) {
  if (b <= a) return;
  for (var i = 0; i < s.pages.length; i++) {
    final from = math.max(a, s.starts[i]), to = math.min(b, s.starts[i + 1]);
    if (to <= from) continue;
    final h = s.pages[i].height, n = s.starts[i + 1] - s.starts[i];
    final top = (from - s.starts[i]) * h ~/ n;
    final end = to == s.starts[i + 1] ? h : (to - s.starts[i]) * h ~/ n;
    into.add((
      page: i,
      top: top,
      rows: math.max(1, end - top),
      height: to - from,
    ));
  }
}

/// Every new border, and whether it goes through a picture.
List<(int, bool)> _seams(_Strip s, List<int> bad) {
  final most = _tallest(s), least = (s.width * 0.3).round();
  final bands = s.bands(math.max(6, s.width ~/ 100));
  final out = <(int, bool)>[];
  int last() => out.isEmpty ? 0 : out.last.$1;
  for (var i = 0; i + 1 < s.pages.length; i++) {
    final c = s.starts[i + 1];
    if (c <= last()) continue;
    if (!bad.contains(i)) {
      out.add((c, false));
      continue;
    }
    // The end of the strip is a border too, and so is a page that begins
    // something else.
    var stop = s.length;
    for (var k = i + 1; k + 1 < s.pages.length; k++) {
      if (!s.goesOn(k)) {
        stop = s.starts[k + 1];
        break;
      }
    }
    int? best;
    var worth = double.infinity;
    for (final (a, b) in bands) {
      final mid = (a + b) ~/ 2;
      if (mid - last() < least || mid >= stop || mid - last() > most) continue;
      final w = s.cost((a, b), c);
      if (w < worth) (best, worth) = (mid, w);
    }
    if (stop - last() <= most) {
      final w = (stop - c) / s.width;
      if (w < worth) best = stop;
    }
    if (best == null) {
      final reach = (s.width * 0.6).round();
      out.add((
        s.calmest(
          math.max(last() + least, c - reach),
          math.min(s.length, c + reach),
          c,
        ),
        true,
      ));
    } else if (best < s.length) {
      out.add((best, false));
    }
  }
  return out;
}

List<(int, bool)> _scenes(_Strip s) {
  final most = _tallest(s);
  final gap = math.max(12, s.width ~/ 40);
  final forced = s.forced;
  // What is drawn, between the empty bands.
  final blocks = <(int, int)>[];
  var at = 0;
  void block(int a, int b) {
    for (final f in forced) {
      if (f > a && f < b) {
        block(a, f);
        block(f, b);
        return;
      }
    }
    if (b > a) blocks.add((a, b));
  }

  for (final (a, b) in s.bands(gap)) {
    block(at, a);
    at = b;
  }
  block(at, s.length);
  if (blocks.isEmpty) return const [];

  // A bubble or a word between two pictures goes with the nearer one.
  bool small((int, int) b) => b.$2 - b.$1 < s.width * 0.3;
  bool apart(int i) =>
      forced.any((f) => f >= blocks[i].$2 && f <= blocks[i + 1].$1);
  while (true) {
    var best = -1, least = (s.width * 0.9).round();
    for (var i = 0; i + 1 < blocks.length; i++) {
      final between = blocks[i + 1].$1 - blocks[i].$2;
      if (between >= least ||
          !small(blocks[i]) && !small(blocks[i + 1]) ||
          blocks[i + 1].$2 - blocks[i].$1 > most ||
          apart(i)) {
        continue;
      }
      (best, least) = (i, between);
    }
    if (best < 0) break;
    blocks[best] = (blocks[best].$1, blocks[best + 1].$2);
    blocks.removeAt(best + 1);
  }

  final out = <(int, bool)>[];
  for (final (i, b) in blocks.indexed) {
    // Longer than a page may be: cut where the least is drawn.
    var from = i == 0 ? 0 : out.last.$1;
    while (b.$2 - from > most) {
      final y = s.calmest(from + most * 2 ~/ 3, from + most, from + most);
      out.add((y, true));
      from = y;
    }
    if (i + 1 < blocks.length) {
      final (a, z) = (b.$2, blocks[i + 1].$1);
      final f = forced.where((f) => f >= a && f <= z).firstOrNull;
      out.add((f ?? (a + z) ~/ 2, false));
    }
  }
  return out;
}

/// The picture at row [row] of page [page], whole: from the empty band above
/// it to the one below, with a little air.
ScenePage sceneAt(List<StripRows> pages, int page, int row) {
  final s = _Strip(pages);
  final n = s.starts[page + 1] - s.starts[page];
  final at = s.starts[page] + row * n ~/ pages[page].height;
  final plan = _scenes(s);
  var (from, to) = (0, s.length);
  for (final (c, _) in plan) {
    if (c <= at) from = c;
    if (c > at) {
      to = c;
      break;
    }
  }
  final air = s.width ~/ 40;
  var (a, b) = (from, to);
  while (a < b && s.busy[a] == 0) {
    a++;
  }
  while (b > a && s.busy[b - 1] == 0) {
    b--;
  }
  if (a >= b) (a, b) = (from, to);
  final parts = <ScenePart>[];
  _take(s, math.max(from, a - air), math.min(to, b + air), parts);
  return ScenePage(parts);
}

/// Where the strip is to be moved for the next picture ([on]) or the one
/// before. [scenes]: their tops and ends in order, [at]: the top of the
/// screen, [view]: its height. A picture that fits stands in the middle, a
/// taller one is gone through in steps. Null: none is that way.
double? sceneStep(
  List<(double, double)> scenes,
  double at,
  double view,
  bool on,
) {
  double middle((double, double) s) => s.$1 - (view - (s.$2 - s.$1)) / 2;
  bool fits((double, double) s) => s.$2 - s.$1 <= view;
  const hair = 4.0;
  if (on) {
    for (final s in scenes) {
      if (s.$2 <= at + view + hair) continue;
      if (fits(s)) return middle(s);
      // Not begun yet, or in the middle of it.
      if (s.$1 > at + hair) return s.$1;
      return math.min(at + view * 0.85, s.$2 - view);
    }
    return null;
  }
  for (final s in scenes.reversed) {
    if (s.$1 >= at - hair) continue;
    if (fits(s)) return middle(s);
    if (s.$2 < at + view - hair) return s.$2 - view;
    return math.max(at - view * 0.85, s.$1);
  }
  return null;
}

/// Where the drawn of [scene] begins and ends (a page and a row of it),
/// without the empty rows around.
((int, int), (int, int)) drawnOf(ScenePage scene, List<StripRows> pages) {
  final l = scene.parts;
  var from = (l.first.page, l.first.top);
  var to = (l.last.page, l.last.top + l.last.rows);
  bool drawn(int page, int y) => pages[page].busy[y] > 0;
  top:
  for (final x in l) {
    for (var y = x.top; y < x.top + x.rows; y++) {
      if (drawn(x.page, y)) {
        from = (x.page, math.max(x.top, y - 6));
        break top;
      }
    }
  }
  end:
  for (final x in l.reversed) {
    for (var y = x.top + x.rows - 1; y >= x.top; y--) {
      if (drawn(x.page, y)) {
        to = (x.page, math.min(x.top + x.rows, y + 7));
        break end;
      }
    }
  }
  return (from, to);
}

/// How much there is to look at in a picture: big, detailed and coloured
/// before a small one, an empty one or one of words alone. [rgba]: the small
/// picture of the strip, [wide] points wide, its rows [from]..[to].
double sceneWorth(Uint8List rgba, int wide, int from, int to) {
  to = math.min(to, rgba.length ~/ (wide * 4));
  if (to - from < 2) return 0;
  var edges = 0, colour = 0, pale = 0, n = 0;
  int light(int o) => (rgba[o] * 3 + rgba[o + 1] * 6 + rgba[o + 2]) ~/ 10;
  for (var y = from; y + 1 < to; y++) {
    for (var x = 0; x + 1 < wide; x++) {
      final o = (y * wide + x) * 4;
      final l = light(o);
      edges += (l - light(o + 4)).abs() + (l - light(o + wide * 4)).abs();
      final (r, g, b) = (rgba[o], rgba[o + 1], rgba[o + 2]);
      final most = math.max(r, math.max(g, b));
      colour += most - math.min(r, math.min(g, b));
      if (l > 244 || l < 8) pale++;
      n++;
    }
  }
  final size = math.min(1.0, (to - from) / (wide * 1.3));
  return size *
      (1 - pale / n * 0.9) *
      (math.min(1, edges / n / 24) * 0.6 + math.min(1, colour / n / 90) * 0.4);
}
