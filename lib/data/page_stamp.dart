/// The name of a site stamped into a lower corner of every page. It is found
/// by being the same on many of them, in the pages' own dots. On bare paper
/// it is covered; a see-through one over a drawing is counted back out of the
/// dots, and where that does not come out clean the page is left as it is.
/// The pages in the file are never changed.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// The corner looked at, in dots of the page; four bytes each.
const cornerW = 560, cornerH = 130;

class PageStamp {
  /// In the right corner, or the left.
  final bool right;

  /// How thick it lies on each dot of the corner, 0 … 1.
  final Float32List shape;
  final int l, t, r, b;

  /// What it may be painted with: sites put a black one on light pages and a
  /// white one on dark ones. Empty: nothing can be counted out.
  final List<StampPaint> paints;
  const PageStamp(
    this.right,
    this.shape,
    this.l,
    this.t,
    this.r,
    this.b,
    this.paints,
  );
}

/// A tone, and how much of the page it hides at its thickest.
typedef StampPaint = ({double strength, double tone});

/// What goes over a corner: a place in it, and its dots.
typedef StampCover = ({int l, int t, int r, int b, Uint8List rgba});

double _light(Uint8List c, int i) =>
    (c[i * 4] * 299 + c[i * 4 + 1] * 587 + c[i * 4 + 2] * 114) / 1000;

/// What stands alone on bare paper in a corner.
class _Alone {
  final Uint8List corner, ink;
  final int paper, l, t, r, b, dots;
  _Alone(
    this.corner,
    this.ink,
    this.paper,
    this.l,
    this.t,
    this.r,
    this.b,
    this.dots,
  );

  static _Alone? of(Uint8List c) {
    final tones = List.filled(256, 0);
    const all = cornerW * cornerH;
    for (var i = 0; i < all; i++) {
      tones[_light(c, i).round()]++;
    }
    var paper = 0;
    for (var i = 1; i < 256; i++) {
      if (tones[i] > tones[paper]) paper = i;
    }
    // Only what is at the foot: a drawing may end higher up.
    bool isInk(int i) => (_light(c, i) - paper).abs() > 24;
    bool bare(int y) {
      for (var x = 0; x < cornerW; x++) {
        if (isInk(y * cornerW + x)) return false;
      }
      return true;
    }

    var b = cornerH;
    while (b > 0 && bare(b - 1)) {
      b--;
    }
    var t = b;
    while (t > 0 && !bare(t - 1)) {
      t--;
    }
    if (t < 3 || b - t < 8) return null;
    final ink = Uint8List(all);
    var l = cornerW, r = 0, dots = 0;
    for (var y = t; y < b; y++) {
      for (var x = 0; x < cornerW; x++) {
        final i = y * cornerW + x;
        if (!isInk(i)) continue;
        ink[i] = 1;
        dots++;
        l = math.min(l, x);
        r = math.max(r, x + 1);
      }
    }
    // Not a number of the page, nor the edge of a drawing.
    final w = r - l, h = b - t;
    if (dots < 120 || w < 50 || w < h * 2 || dots > w * h * 0.7) return null;
    if (l < 3 || r > cornerW - 1) return null;
    return _Alone(c, ink, paper, l, t, r, b, dots);
  }

  /// The part of these dots that [o] has too, give or take one.
  double sharedWith(_Alone o) {
    var both = 0;
    for (var y = t; y < b; y++) {
      for (var x = l; x < r; x++) {
        if (ink[y * cornerW + x] != 0 && _near(o.ink, x, y)) both++;
      }
    }
    return both / dots;
  }

  static bool _near(Uint8List ink, int x, int y) {
    for (var v = math.max(0, y - 1); v <= math.min(cornerH - 1, y + 1); v++) {
      for (var u = math.max(0, x - 1); u <= math.min(cornerW - 1, x + 1); u++) {
        if (ink[v * cornerW + u] != 0) return true;
      }
    }
    return false;
  }
}

/// The stamp three or more of the pages have alone in the same corner (or
/// two, with the others showing it over their drawings); those others tell
/// how much shows through it.
PageStamp? findStamp(({List<Uint8List> left, List<Uint8List> right}) pages) {
  var same = <_Alone>[];
  var right = true;
  for (final side in const [true, false]) {
    final all = [
      for (final c in side ? pages.right : pages.left) ?_Alone.of(c),
    ];
    for (final a in all) {
      final like = [
        for (final b in all)
          if (a.sharedWith(b) > 0.85 && b.sharedWith(a) > 0.85) b,
      ];
      if (like.length >= 2 && like.length > same.length) {
        same = like;
        right = side;
      }
    }
  }
  if (same.isEmpty) return null;
  final l = math.max(0, same.map((a) => a.l).reduce(math.min) - 4);
  final t = math.max(0, same.map((a) => a.t).reduce(math.min) - 4);
  final r = math.min(cornerW, same.map((a) => a.r).reduce(math.max) + 4);
  final b = math.min(cornerH, same.map((a) => a.b).reduce(math.max) + 4);

  // How thick it lies, each page measured by its own thickest dots.
  final shape = Float32List(cornerW * cornerH);
  for (final a in same) {
    final d = <double>[];
    for (var i = 0; i < a.ink.length; i++) {
      if (a.ink[i] != 0) d.add((_light(a.corner, i) - a.paper).abs());
    }
    d.sort();
    final full = d[d.length * 7 ~/ 10];
    final sign = _sign(a);
    for (var y = t; y < b; y++) {
      for (var x = l; x < r; x++) {
        final i = y * cornerW + x;
        shape[i] += (_light(a.corner, i) - a.paper) * sign / full / same.length;
      }
    }
  }
  for (var i = 0; i < shape.length; i++) {
    shape[i] = shape[i] < 0.04 ? 0 : math.min(shape[i], 1.1);
  }
  final paints = _paints([
    for (final c in right ? pages.right : pages.left)
      _blocks(shape, l, t, r, b, (i) => _light(c, i)),
  ]);
  final found = PageStamp(right, shape, l, t, r, b, paints);
  if (same.length > 2) return found;
  // Two alike may be by chance, unless the other pages show it too.
  final own = {for (final a in same) a.corner};
  final more = (right ? pages.right : pages.left).where(
    (c) => !own.contains(c) && coverOf(c, found) != null,
  );
  return more.length > 1 ? found : null;
}

int _sign(_Alone a) {
  var sum = 0.0;
  for (var i = 0; i < a.ink.length; i++) {
    if (a.ink[i] != 0) sum += _light(a.corner, i) - a.paper;
  }
  return sum < 0 ? -1 : 1;
}

const _block = 24;

/// Light under the letters and right beside them, block by block.
List<(double under, double beside)> _blocks(
  Float32List shape,
  int l,
  int t,
  int r,
  int b,
  double Function(int i) light,
) {
  final out = <(double, double)>[];
  for (var y0 = t; y0 < b; y0 += _block) {
    for (var x0 = l; x0 < r; x0 += _block) {
      var u = 0.0, o = 0.0, nu = 0, no = 0;
      for (var y = y0; y < math.min(b, y0 + _block); y++) {
        for (var x = x0; x < math.min(r, x0 + _block); x++) {
          final i = y * cornerW + x;
          if (shape[i] > 0.85) {
            u += light(i);
            nu++;
          } else if (shape[i] == 0) {
            o += light(i);
            no++;
          }
        }
      }
      if (nu >= 25 && no >= 25) out.add((u / nu, o / no));
    }
  }
  return out;
}

/// What the letters are painted with, told by the light under them and
/// beside them on each page.
List<StampPaint> _paints(List<List<(double under, double beside)>> pages) {
  double? middle(List<double> l, int least) =>
      l.length < least ? null : (l..sort())[l.length ~/ 2];
  final black = <double>[], white = <double>[];
  final all = <(double, double)>[];
  for (final p in pages) {
    all.addAll(p);
    if (p.length < 3) continue;
    final up = middle([for (final (u, o) in p) u - o], 1)!;
    for (final (u, o) in p) {
      // Where it can be told well: black on light places, white on dark.
      if (up < -6 && o > 100) black.add(1 - u / o);
      if (up > 6 && o < 155) white.add((u - o) / (255 - o));
    }
  }
  final out = <StampPaint>[];
  void add(double? strength, double tone) {
    if (strength != null && strength > 0.05 && strength < 0.85) {
      out.add((strength: strength, tone: tone));
    }
  }

  add(middle(black, 6), 0);
  add(middle(white, 6), 255);
  // Or one of some grey for all the pages: then it fades light places and
  // dark ones by the same part.
  all.sort((p, q) => p.$2.compareTo(q.$2));
  final slopes = <double>[];
  final step = math.max(1, all.length ~/ 200);
  for (var i = 0; i < all.length; i += step) {
    for (var j = all.length - 1; j > i; j -= step) {
      final d = all[j].$2 - all[i].$2;
      if (d < 70) break;
      slopes.add((all[j].$1 - all[i].$1) / d);
    }
  }
  if (middle(slopes, 20) case final fades? when fades < 0.95 && fades > 0.15) {
    final tone = middle([
      for (final (u, o) in all) (u - fades * o) / (1 - fades),
    ], 1)!;
    add(1 - fades, tone.clamp(0, 255));
  }
  return out;
}

/// [s] moved a dot or two to where its letters are on this page: there the
/// light changes along their edges the way they do.
PageStamp _fitted(Uint8List corner, PageStamp s, double? paint) {
  const by = 3;
  final light = Float32List(cornerW * cornerH);
  for (var i = 0; i < light.length; i++) {
    light[i] = _light(corner, i);
  }
  // The edges of the letters, across and down.
  final edges = <(int, double, int)>[];
  for (var y = s.t; y < s.b - 1; y++) {
    for (var x = s.l; x < s.r - 1; x++) {
      final i = y * cornerW + x;
      final a = s.shape[i + 1] - s.shape[i];
      final d = s.shape[i + cornerW] - s.shape[i];
      if (a.abs() > 0.15) edges.add((i, a, 1));
      if (d.abs() > 0.15) edges.add((i, d, cornerW));
    }
  }
  double at(int dx, int dy) {
    if (s.l + dx < 0 || s.r + dx > cornerW) return -1;
    if (s.t + dy < 0 || s.b + dy > cornerH) return -1;
    // On light places the letters darken, on dark ones they lighten.
    var sum = 0.0;
    final m = dy * cornerW + dx;
    final tone = paint ?? 128.0;
    for (final (i, e, next) in edges) {
      final p = light[i + m], q = light[i + m + next];
      // The dot the letter is thinner on is nearer to the page itself.
      final page = e > 0 ? p : q;
      final want = (tone - page) * e, is_ = q - p;
      sum += want.abs() < 4
          ? 0
          : (want * is_ > 0 ? 1 : -1) * math.min(is_.abs(), 40);
    }
    return sum;
  }

  var best = at(0, 0) * 1.05, x = 0, y = 0;
  for (var dy = -by; dy <= by; dy++) {
    for (var dx = -by; dx <= by; dx++) {
      final v = at(dx, dy);
      if (v > best) (best, x, y) = (v, dx, dy);
    }
  }
  if (x == 0 && y == 0) return s;
  final shape = Float32List(s.shape.length);
  for (var v = s.t; v < s.b; v++) {
    for (var u = s.l; u < s.r; u++) {
      shape[(v + y) * cornerW + u + x] = s.shape[v * cornerW + u];
    }
  }
  return PageStamp(
    s.right,
    shape,
    s.l + x,
    s.t + y,
    s.r + x,
    s.b + y,
    s.paints,
  );
}

/// What to lay over a page with this [corner] so that [s] is not seen; null
/// when it is not there, or would leave traces.
StampCover? coverOf(Uint8List corner, PageStamp stamp) {
  if (_onBare(corner, _fitted(corner, stamp, null)) case final c?) return c;
  StampCover? best;
  var least = double.infinity;
  for (final p in stamp.paints) {
    final got = _counted(corner, _fitted(corner, stamp, p.tone), p);
    if (got != null && got.$2 < least) (best, least) = got;
  }
  return best;
}

void _put(Uint8List out, int at, num red, num green, num blue) {
  out[at * 4] = red.round().clamp(0, 255);
  out[at * 4 + 1] = green.round().clamp(0, 255);
  out[at * 4 + 2] = blue.round().clamp(0, 255);
  out[at * 4 + 3] = 255;
}

/// The colour of the paper over the letters, when there is nothing else.
StampCover? _onBare(Uint8List corner, PageStamp s) {
  final PageStamp(:shape, :l, :t, :r, :b) = s;
  // Bare paper all around it?
  final around = <double>[];
  final sum = [0.0, 0.0, 0.0];
  var ink = 0, thick = 0;
  for (var y = t; y < b; y++) {
    for (var x = l; x < r; x++) {
      final i = y * cornerW + x;
      if (shape[i] > 0) continue;
      around.add(_light(corner, i));
      for (var k = 0; k < 3; k++) {
        sum[k] += corner[i * 4 + k];
      }
    }
  }
  if (around.length < 50) return null;
  final paper = ([...around]..sort())[around.length ~/ 2];
  for (var y = t; y < b; y++) {
    for (var x = l; x < r; x++) {
      final i = y * cornerW + x;
      if (shape[i] < 0.6) continue;
      thick++;
      if ((_light(corner, i) - paper).abs() > 14) ink++;
    }
  }
  final odd = around.where((v) => (v - paper).abs() > 14).length;
  if (odd > around.length * 0.01 || ink < thick * 0.7) return null;
  final out = Uint8List((r - l) * (b - t) * 4);
  for (var i = 0; i < out.length ~/ 4; i++) {
    _put(
      out,
      i,
      sum[0] / around.length,
      sum[1] / around.length,
      sum[2] / around.length,
    );
  }
  return (l: l, t: t, r: r, b: b, rgba: out);
}

/// The page as it was under letters painted with [p], and how much of them is
/// still to be seen; null when they were other letters.
(StampCover, double)? _counted(Uint8List corner, PageStamp s, StampPaint p) {
  final PageStamp(:shape, :l, :t, :r, :b) = s;
  final w = r - l;
  final out = Uint8List(w * (b - t) * 4);
  var spoiled = 0, touched = 0;
  final now = Float32List(shape.length);
  for (var y = t; y < b; y++) {
    for (var x = l; x < r; x++) {
      final i = y * cornerW + x;
      final a = math.min(0.9, shape[i] * p.strength);
      final c = [
        for (var k = 0; k < 3; k++) (corner[i * 4 + k] - a * p.tone) / (1 - a),
      ];
      now[i] = (c[0] * 299 + c[1] * 587 + c[2] * 114) / 1000;
      if (a > 0.1) {
        touched++;
        // No page has such dots: something else lies there.
        if (c.any((v) => v < -26 || v > 281)) spoiled++;
      }
      _put(out, (y - t) * w + x - l, c[0], c[1], c[2]);
    }
  }
  if (spoiled > touched * 0.05) return null;
  double apart(double Function(int i) light) {
    final all = _blocks(shape, l, t, r, b, light);
    if (all.isEmpty) return 0;
    return all.fold(0.0, (v, p) => v + (p.$1 - p.$2).abs()) / all.length;
  }

  // The letters have to be gone, not turned into other ones.
  final was = apart((i) => _light(corner, i)), left = apart((i) => now[i]);
  if (left >= was * 0.6) return null;
  return ((l: l, t: t, r: r, b: b, rgba: out), left);
}
