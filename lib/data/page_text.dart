/// Words on a picture: where lines of text stand, and their bubbles. The
/// networks themselves (PP-OCR) are in services/text_eyes.dart; here is all
/// that goes into them and comes out.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'photo_look.dart' show Pixels;

/// A line on a picture: its corners (left top, right top, right bottom, left
/// bottom) in points of the picture. It may be tilted, or stand upright.
class LineBox {
  final List<double> at;
  const LineBox(this.at);

  double get l => math.min(math.min(at[0], at[2]), math.min(at[4], at[6]));
  double get t => math.min(math.min(at[1], at[3]), math.min(at[5], at[7]));
  double get r => math.max(math.max(at[0], at[2]), math.max(at[4], at[6]));
  double get b => math.max(math.max(at[1], at[3]), math.max(at[5], at[7]));
  double get w => _far(at[0], at[1], at[2], at[3]);
  double get h => _far(at[0], at[1], at[6], at[7]);

  /// A column of signs, read from the top down.
  bool get upright => h >= w * 1.5;

  /// How large the letters are.
  double get size => upright ? w : h;
}

double _far(double x, double y, double a, double b) =>
    math.sqrt((x - a) * (x - a) + (y - b) * (y - b));

class TextLine {
  final LineBox box;
  final String text;

  /// How sure the network is, 0…1.
  final double sure;
  const TextLine(this.box, this.text, this.sure);
}

/// Lines that are said together: a bubble, a sign.
class TextBlock {
  final List<TextLine> lines;
  final String text;
  const TextBlock(this.lines, this.text);

  double get l => lines.map((x) => x.box.l).reduce(math.min);
  double get t => lines.map((x) => x.box.t).reduce(math.min);
  double get r => lines.map((x) => x.box.r).reduce(math.max);
  double get b => lines.map((x) => x.box.b).reduce(math.max);
  bool get upright => lines.first.box.upright;
  double get size => lines.fold(0.0, (a, x) => a + x.box.size) / lines.length;
  double get sure => lines.map((x) => x.sure).reduce(math.min);
}

/// In what size a [w]×[h] piece is searched: sides of whole 32s.
(int, int) findSize(int w, int h) {
  var k = 1.0;
  if (math.min(w, h) < 736) k = 736 / math.min(w, h);
  if (math.max(w, h) * k > 1600) k = 1600 / math.max(w, h);
  int side(int x) => math.max(1, (x * k / 32).round()) * 32;
  return (side(w), side(h));
}

/// Pieces a picture is searched by: a long strip of a webtoon would become
/// too small as a whole. Each is (top, height), and they overlap.
List<(int, int)> findPieces(int w, int h) {
  if (h <= w * 2.4) return [(0, h)];
  final step = (w * 1.5).round(), over = (w * 0.4).round();
  final out = <(int, int)>[];
  for (var t = 0; ; t += step) {
    if (t + step + over >= h) {
      out.add((t, h - t));
      return out;
    }
    out.add((t, step + over));
  }
}

/// The part of [p] from [top], [high] points of it, as 3×[h]×[w] numbers for
/// the network that finds lines.
Float32List findPlanes(Pixels p, int top, int high, int w, int h) {
  final out = Float32List(3 * w * h);
  final kx = p.w / w, ky = high / h;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      _sample(
        p,
        (x + 0.5) * kx - 0.5,
        top + (y + 0.5) * ky - 0.5,
        kx,
        0,
        0,
        ky,
        out,
        y * w + x,
        w * h,
      );
    }
  }
  return out;
}

/// The mean of [p] around ([x], [y]) in a cell of sides (ax, ay) and
/// (bx, by), put into three planes as blue, green, red, −1…1.
void _sample(
  Pixels p,
  double x,
  double y,
  double ax,
  double ay,
  double bx,
  double by,
  Float32List out,
  int i,
  int plane,
) {
  final n = math.max(1, _far(0, 0, ax, ay).round());
  final m = math.max(1, _far(0, 0, bx, by).round());
  var r = 0.0, g = 0.0, b = 0.0;
  for (var v = 0; v < m; v++) {
    final fv = (v + 0.5) / m - 0.5;
    for (var u = 0; u < n; u++) {
      final fu = (u + 0.5) / n - 0.5;
      final sx = (x + ax * fu + bx * fv).clamp(0.0, p.w - 1.0);
      final sy = (y + ay * fu + by * fv).clamp(0.0, p.h - 1.0);
      final x0 = sx.floor(), y0 = sy.floor();
      final x1 = math.min(x0 + 1, p.w - 1), y1 = math.min(y0 + 1, p.h - 1);
      final dx = sx - x0, dy = sy - y0;
      final a = (y0 * p.w + x0) * 4, c = (y0 * p.w + x1) * 4;
      final d = (y1 * p.w + x0) * 4, e = (y1 * p.w + x1) * 4;
      double at(int k) =>
          (p.rgba[a + k] * (1 - dx) + p.rgba[c + k] * dx) * (1 - dy) +
          (p.rgba[d + k] * (1 - dx) + p.rgba[e + k] * dx) * dy;
      r += at(0);
      g += at(1);
      b += at(2);
    }
  }
  final k = 2 / 255 / (n * m);
  out[i] = b * k - 1;
  out[i + plane] = g * k - 1;
  out[i + plane * 2] = r * k - 1;
}

/// Lines on the map of the network ([w]×[h], how surely a point is of a
/// line), in points of a [toW]×[toH] piece whose top is at [top].
List<LineBox> linesFrom(
  Float32List map,
  int w,
  int h,
  int toW,
  int toH, {
  int top = 0,
}) {
  const on = 0.3, enough = 0.5, wider = 1.6;
  // Points near one another are joined, as the network is meant to be used.
  final mask = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (map[y * w + x] <= on) continue;
      for (var b = 0; b < 2; b++) {
        for (var a = 0; a < 2; a++) {
          if (x + a < w && y + b < h) mask[(y + b) * w + x + a] = 1;
        }
      }
    }
  }
  final out = <LineBox>[];
  final todo = <int>[];
  for (var s = 0; s < mask.length; s++) {
    if (mask[s] != 1) continue;
    mask[s] = 2;
    todo.add(s);
    // Only the ends of rows matter for the frame around.
    final ends = <int, (int, int)>{};
    while (todo.isNotEmpty) {
      final i = todo.removeLast();
      final x = i % w, y = i ~/ w;
      final e = ends[y];
      ends[y] = e == null ? (x, x) : (math.min(e.$1, x), math.max(e.$2, x));
      for (var b = -1; b <= 1; b++) {
        for (var a = -1; a <= 1; a++) {
          final nx = x + a, ny = y + b;
          if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
          final j = ny * w + nx;
          if (mask[j] == 1) {
            mask[j] = 2;
            todo.add(j);
          }
        }
      }
    }
    final f = _frame([
      for (final MapEntry(key: y, value: (a, b)) in ends.entries) ...[
        (a.toDouble(), y.toDouble()),
        if (b != a) (b.toDouble(), y.toDouble()),
      ],
    ]);
    if (f == null || math.min(f.w, f.h) < 3) continue;
    if (_mean(map, w, h, f) < enough) continue;
    final d = f.w * f.h * wider / (2 * (f.w + f.h));
    final c = f.wider(d);
    final kx = toW / w, ky = toH / h;
    final q = [
      for (final (x, y) in c)
        ((x * kx).clamp(0.0, toW - 1.0), (y * ky).clamp(0.0, toH - 1.0) + top),
    ];
    final box = _ordered(q);
    if (box.w > 3 && box.h > 3) out.add(box);
  }
  return out;
}

class _Frame {
  /// The middle, the direction of [w], the sides.
  final double x, y, ux, uy, w, h;
  const _Frame(this.x, this.y, this.ux, this.uy, this.w, this.h);

  List<(double, double)> wider(double d) {
    final a = w / 2 + d, b = h / 2 + d;
    return [
      for (final (i, j) in const [(-1, -1), (1, -1), (1, 1), (-1, 1)])
        (x + ux * a * i - uy * b * j, y + uy * a * i + ux * b * j),
    ];
  }
}

/// The least frame around [pts], turned as they are.
_Frame? _frame(List<(double, double)> pts) {
  final p = [
    ...pts,
  ]..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
  if (p.length < 3) return null;
  double turn((double, double) o, (double, double) a, (double, double) b) =>
      (a.$1 - o.$1) * (b.$2 - o.$2) - (a.$2 - o.$2) * (b.$1 - o.$1);
  List<(double, double)> half(Iterable<(double, double)> l) {
    final o = <(double, double)>[];
    for (final x in l) {
      while (o.length > 1 && turn(o[o.length - 2], o.last, x) <= 0) {
        o.removeLast();
      }
      o.add(x);
    }
    return o..removeLast();
  }

  final hull = [...half(p), ...half(p.reversed)];
  _Frame? best;
  for (var i = 0; i < hull.length; i++) {
    final a = hull[i], b = hull[(i + 1) % hull.length];
    final n = _far(a.$1, a.$2, b.$1, b.$2);
    if (n == 0) continue;
    final ux = (b.$1 - a.$1) / n, uy = (b.$2 - a.$2) / n;
    var l = double.infinity, r = -l, t = l, d = -l;
    for (final (x, y) in hull) {
      final u = x * ux + y * uy, v = y * ux - x * uy;
      l = math.min(l, u);
      r = math.max(r, u);
      t = math.min(t, v);
      d = math.max(d, v);
    }
    if (best != null && (r - l) * (d - t) >= best.w * best.h) continue;
    final u = (l + r) / 2, v = (t + d) / 2;
    best = _Frame(u * ux - v * uy, u * uy + v * ux, ux, uy, r - l, d - t);
  }
  return best;
}

double _mean(Float32List map, int w, int h, _Frame f) {
  final c = f.wider(0);
  var l = w - 1, r = 0, t = h - 1, b = 0;
  for (final (x, y) in c) {
    l = math.min(l, x.floor());
    r = math.max(r, x.ceil());
    t = math.min(t, y.floor());
    b = math.max(b, y.ceil());
  }
  var sum = 0.0, n = 0;
  for (var y = math.max(0, t); y <= math.min(h - 1, b); y++) {
    for (var x = math.max(0, l); x <= math.min(w - 1, r); x++) {
      final dx = x - f.x, dy = y - f.y;
      if ((dx * f.ux + dy * f.uy).abs() > f.w / 2 + 0.5) continue;
      if ((dy * f.ux - dx * f.uy).abs() > f.h / 2 + 0.5) continue;
      sum += map[y * w + x];
      n++;
    }
  }
  return n == 0 ? 0 : sum / n;
}

LineBox _ordered(List<(double, double)> q) {
  final s = [...q]..sort((a, b) => a.$1.compareTo(b.$1));
  final left = s.sublist(0, 2)..sort((a, b) => a.$2.compareTo(b.$2));
  final right = s.sublist(2)..sort((a, b) => a.$2.compareTo(b.$2));
  final (tl, bl, tr, br) = (left[0], left[1], right[0], right[1]);
  return LineBox([tl.$1, tl.$2, tr.$1, tr.$2, br.$1, br.$2, bl.$1, bl.$2]);
}

/// Of lines found twice, in two pieces of a strip, the fuller one stays.
List<LineBox> withoutDoubles(List<LineBox> l) {
  final s = [...l]..sort((a, b) => (b.w * b.h).compareTo(a.w * a.h));
  final out = <LineBox>[];
  for (final x in s) {
    final own = (x.r - x.l) * (x.b - x.t);
    if (out.every((o) {
      final w = math.min(o.r, x.r) - math.max(o.l, x.l);
      final h = math.min(o.b, x.b) - math.max(o.t, x.t);
      return w <= 0 || h <= 0 || w * h < own * 0.6;
    })) {
      out.add(x);
    }
  }
  return out;
}

const readHigh = 48;

/// The line [box] of [p] laid flat, 48 points high, for the network that
/// reads, and how wide it came.
(Float32List, int) readPlanes(Pixels p, LineBox box) {
  final a = box.at;
  final up = box.upright;
  final long = up ? box.h : box.w, high = up ? box.w : box.h;
  final w = (readHigh * long / math.max(1, high)).ceil().clamp(8, 3200);
  final wide = math.max(320, w);
  final out = Float32List(3 * readHigh * wide);
  for (var y = 0; y < readHigh; y++) {
    final v = (y + 0.5) / readHigh;
    for (var x = 0; x < w; x++) {
      final u = (x + 0.5) / w;
      // A column is laid on its side: its top comes first.
      final s = up ? 1 - v : u, t = up ? u : v;
      double at(int k) =>
          (a[k] * (1 - s) + a[2 + k] * s) * (1 - t) +
          (a[6 + k] * (1 - s) + a[4 + k] * s) * t;
      final kx = box.w / (up ? readHigh : w);
      final ky = box.h / (up ? w : readHigh);
      final cx = (a[2] - a[0]) / box.w, cy = (a[3] - a[1]) / box.w;
      _sample(
        p,
        at(0) - 0.5,
        at(1) - 0.5,
        cx * kx,
        cy * kx,
        -cy * ky,
        cx * ky,
        out,
        y * wide + x,
        readHigh * wide,
      );
    }
  }
  return (out, wide);
}

/// The words by what the network said of each step: which sign (0 = none)
/// and how surely. [signs] are its own list; one past its end is a space.
(String, double) wordsFrom(Float32List best, List<String> signs) {
  final s = StringBuffer();
  var before = 0, sum = 0.0, n = 0;
  for (var i = 0; i + 1 < best.length; i += 2) {
    final k = best[i].round();
    if (k != before && k > 0) {
      s.write(k <= signs.length ? signs[k - 1] : ' ');
      sum += best[i + 1];
      n++;
    }
    before = k;
  }
  return (s.toString().trim(), n == 0 ? 0 : sum / n);
}

final _kana = RegExp(r'^[\u3040-\u30ff\u30fc\s]+$');
final _eastern = RegExp(r'[\u3040-\u30ff\u3400-\u9fff\uf900-\ufaff]');

/// Lines put together into what is said at once, from the top down.
List<TextBlock> blocksOf(List<TextLine> all) {
  // How a word is read, in small kana beside it: not a line of its own.
  final l = [
    for (final x in all)
      if (x.text.isNotEmpty &&
          !(_kana.hasMatch(x.text) && all.any((o) => _beside(x.box, o.box))))
        x,
  ];
  final to = [for (var i = 0; i < l.length; i++) i];
  int root(int i) {
    while (to[i] != i) {
      i = to[i];
    }
    return i;
  }

  for (var i = 0; i < l.length; i++) {
    for (var j = 0; j < i; j++) {
      if (_together(l[i].box, l[j].box)) to[root(i)] = root(j);
    }
  }
  final by = <int, List<TextLine>>{};
  for (var i = 0; i < l.length; i++) {
    (by[root(i)] ??= []).add(l[i]);
  }
  return [for (final g in by.values) _block(g)]
    ..sort((a, b) => a.t != b.t ? a.t.compareTo(b.t) : a.l.compareTo(b.l));
}

bool _beside(LineBox a, LineBox o) {
  if (a.size > o.size * 0.62) return false;
  final gx = math.max(a.l, o.l) - math.min(a.r, o.r);
  final gy = math.max(a.t, o.t) - math.min(a.b, o.b);
  return o.upright
      ? gx < o.size * 0.35 && gy < 0 && a.l > (o.l + o.r) / 2
      : gy < o.size * 0.35 && gx < 0 && a.b < (o.t + o.b) / 2;
}

bool _together(LineBox a, LineBox b) {
  // A sign or two alone may be of either kind.
  final up = a.upright || b.upright;
  if (up && !(a.upright && b.upright)) {
    final x = a.upright ? b : a;
    if (x.w > x.h * 1.6) return false;
  }
  double size(LineBox x) => up ? x.r - x.l : x.b - x.t;
  final ha = size(a), hb = size(b), h = math.min(ha, hb);
  if (math.max(ha, hb) > 1.9 * h) return false;
  final gx = math.max(a.l, b.l) - math.min(a.r, b.r);
  final gy = math.max(a.t, b.t) - math.min(a.b, b.b);
  // «Next line» and «along the line».
  final (n, s) = up ? (gx, gy) : (gy, gx);
  final least = up
      ? math.min(a.b - a.t, b.b - b.t)
      : math.min(a.r - a.l, b.r - b.l);
  return n < 0.75 * h && s < (n < -0.4 * h ? 0.2 * h : -0.25 * least);
}

TextBlock _block(List<TextLine> g) {
  final up = g.where((x) => x.box.upright).length * 2 > g.length;
  // How far along: from the right for columns, from the top for rows.
  double from(LineBox b) => up ? -b.r : b.t;
  double till(LineBox b) => up ? -b.l : b.b;
  double along(LineBox b) => up ? b.t : b.l;
  g.sort((a, b) => from(a.box).compareTo(from(b.box)));
  final rows = <List<TextLine>>[];
  for (final x in g) {
    final f = rows.lastOrNull?.first.box;
    f != null && from(x.box) < (from(f) + till(f)) / 2
        ? rows.last.add(x)
        : rows.add([x]);
  }
  final out = <TextLine>[];
  for (final r in rows) {
    r.sort((a, b) => along(a.box).compareTo(along(b.box)));
    out.addAll(r);
  }
  return TextBlock(
    out,
    evenCapitals([for (final x in out) x.text]).fold('', joinLines),
  );
}

final _small = RegExp(r'\p{Ll}', unicode: true);
final _tall = RegExp('[АБЕРУФабеуфр]');

/// Many Russian letters look the same small and capital: a line of nothing
/// but them («КОНЧИТСЯ») among small ones is small too.
List<String> evenCapitals(List<String> l) {
  final low = l.where(_small.hasMatch).length;
  return [
    for (final s in l)
      low > 0 &&
              !_small.hasMatch(s) &&
              !_tall.hasMatch(s) &&
              RegExp('[А-ЯЁ]{4}').hasMatch(s)
          ? s.toLowerCase()
          : s,
  ];
}

/// [b] said right after [a]: «ex-» and «ample» are one word, signs of the
/// east need no space.
String joinLines(String a, String b) {
  if (a.isEmpty) return b;
  if (_eastern.hasMatch(a[a.length - 1]) || _eastern.hasMatch(b[0])) {
    return a + b;
  }
  if (RegExp(r'\p{L}-$', unicode: true).hasMatch(a) &&
      RegExp(r'^\p{L}', unicode: true).hasMatch(b)) {
    return a.substring(0, a.length - 1) + b;
  }
  return '$a $b';
}
