import 'dart:math' as math;
import 'dart:typed_data';

/// Numbers behind «Кто на фото» and «Поиск по фото»: pictures made small,
/// compared with one another. Nothing here knows of notes or screens.

/// A picture as RGBA bytes.
class Pixels {
  final Uint8List rgba;
  final int w, h;
  const Pixels(this.rgba, this.w, this.h);
}

/// A part of a picture, in its pixels.
class Box {
  final double l, t, r, b;
  const Box(this.l, this.t, this.r, this.b);
  double get w => r - l;
  double get h => b - t;

  double overlap(Box o) {
    final i =
        math.max(0.0, math.min(r, o.r) - math.max(l, o.l)) *
        math.max(0.0, math.min(b, o.b) - math.max(t, o.t));
    return i / (w * h + o.w * o.h - i);
  }
}

/// For each of [to] points: the first of the [from] points it is made of
/// and their shares (a soft triangle, as wide as the shrinking asks).
List<(int, Float64List)> _shares(int from, double a, double b, int to) {
  final k = (b - a) / to;
  final reach = math.max(1.0, k);
  return [
    for (var i = 0; i < to; i++)
      () {
        final c = a + (i + 0.5) * k;
        final lo = math.max(0, (c - reach).floor());
        final hi = math.min(from, (c + reach).ceil());
        final s = Float64List(math.max(1, hi - lo));
        var sum = 0.0;
        for (var x = lo; x < hi; x++) {
          sum += s[x - lo] = math.max(0, 1 - (x + 0.5 - c).abs() / reach);
        }
        if (sum == 0) {
          s[0] = sum = 1;
        }
        for (var x = 0; x < s.length; x++) {
          s[x] /= sum;
        }
        return (math.min(lo, from - 1), s);
      }(),
  ];
}

/// The part [box] of [p] as 3×[h]×[w] numbers (all red, all green, all
/// blue), each `(value / 255 − mean) / spread`.
Float32List planes(
  Pixels p,
  Box box,
  int w,
  int h, {
  List<double> mean = const [0, 0, 0],
  List<double> spread = const [1, 1, 1],
}) {
  final xs = _shares(p.w, box.l, box.r, w), ys = _shares(p.h, box.t, box.b, h);
  final y0 = ys.first.$1, y1 = ys.last.$1 + ys.last.$2.length;
  final rows = Float32List((y1 - y0) * w * 3);
  final src = p.rgba;
  for (var y = y0; y < y1; y++) {
    var o = (y - y0) * w * 3;
    for (final (from, s) in xs) {
      var r = 0.0, g = 0.0, b = 0.0;
      var i = (y * p.w + from) * 4;
      for (var k = 0; k < s.length; k++, i += 4) {
        final q = s[k];
        r += src[i] * q;
        g += src[i + 1] * q;
        b += src[i + 2] * q;
      }
      rows[o++] = r;
      rows[o++] = g;
      rows[o++] = b;
    }
  }
  final out = Float32List(3 * w * h);
  for (var y = 0; y < h; y++) {
    final (from, s) = ys[y];
    for (var x = 0; x < w; x++) {
      for (var c = 0; c < 3; c++) {
        var v = 0.0;
        var i = ((from - y0) * w + x) * 3 + c;
        for (var k = 0; k < s.length; k++, i += w * 3) {
          v += rows[i] * s[k];
        }
        out[(c * h + y) * w + x] = (v / 255 - mean[c]) / spread[c];
      }
    }
  }
  return out;
}

/// A tiny grey copy of a picture, by which a frame is found again.
class Grey {
  final Uint8List px;
  final int w, h;
  const Grey(this.px, this.w, this.h);

  static const side = 48;

  /// [box] of [p], its longer side [to] points.
  factory Grey.of(Pixels p, {Box? box, int to = side}) {
    final b = box ?? Box(0, 0, p.w.toDouble(), p.h.toDouble());
    final k = to / math.max(b.w, b.h);
    final w = math.max(4, (b.w * k).round()),
        h = math.max(4, (b.h * k).round());
    final c = planes(p, b, w, h);
    final n = w * h;
    return Grey(
      Uint8List.fromList([
        for (var i = 0; i < n; i++)
          ((c[i] * 3 + c[n + i] * 6 + c[2 * n + i]) * 25.5).round().clamp(
            0,
            255,
          ),
      ]),
      w,
      h,
    );
  }

  /// The same picture [nw]×[nh].
  Grey sized(int nw, int nh) {
    if (nw == w && nh == h) return this;
    final xs = _shares(w, 0, w.toDouble(), nw);
    final ys = _shares(h, 0, h.toDouble(), nh);
    final out = Uint8List(nw * nh);
    for (var y = 0; y < nh; y++) {
      final (fy, sy) = ys[y];
      for (var x = 0; x < nw; x++) {
        final (fx, sx) = xs[x];
        var v = 0.0;
        for (var j = 0; j < sy.length; j++) {
          for (var i = 0; i < sx.length; i++) {
            v += px[(fy + j) * w + fx + i] * sy[j] * sx[i];
          }
        }
        out[y * nw + x] = v.round();
      }
    }
    return Grey(out, nw, nh);
  }

  Grey fitted(int to) {
    final k = to / math.max(w, h);
    return sized(math.max(3, (w * k).round()), math.max(3, (h * k).round()));
  }
}

/// The picture without the even strips around it (a screenshot of a photo
/// has black ones above and below).
Box insideOf(Pixels p) {
  bool even(int from, int step, int n) {
    var lo = 255, hi = 0, odd = 0;
    final every = math.max(1, n ~/ 200);
    var i = from * 4;
    final first = p.rgba[i] + p.rgba[i + 1] + p.rgba[i + 2];
    for (var k = 0; k < n; k += every, i += step * every * 4) {
      final v = p.rgba[i] + p.rgba[i + 1] + p.rgba[i + 2];
      if ((v - first).abs() > 36) odd++;
      lo = math.min(lo, v ~/ 3);
      hi = math.max(hi, v ~/ 3);
    }
    // A clock or a line in the strip does not make it a picture.
    return hi - lo < 12 || odd * every < n * 0.02;
  }

  var t = 0, b = p.h, l = 0, r = p.w;
  while (t < b - 1 && even(t * p.w, 1, p.w)) {
    t++;
  }
  while (b > t + 1 && even((b - 1) * p.w, 1, p.w)) {
    b--;
  }
  while (l < r - 1 && even(t * p.w + l, p.w, b - t)) {
    l++;
  }
  while (r > l + 1 && even(t * p.w + r - 1, p.w, b - t)) {
    r--;
  }
  if (r - l < p.w * 0.2 || b - t < p.h * 0.15) {
    return Box(0, 0, p.w.toDouble(), p.h.toDouble());
  }
  return Box(l.toDouble(), t.toDouble(), r.toDouble(), b.toDouble());
}

/// How well [small] fits some place of [big], −1…1. Both are the same
/// scale; [small] is not bigger.
double _slide(Grey big, Grey small) {
  final n = small.px.length;
  var sum = 0.0;
  for (final v in small.px) {
    sum += v;
  }
  final mean = sum / n;
  final z = Float64List(n);
  var dev = 0.0;
  for (var i = 0; i < n; i++) {
    z[i] = small.px[i] - mean;
    dev += z[i] * z[i];
  }
  // An even spot fits everywhere and says nothing.
  if (dev < n * 60) return -1;
  var best = -1.0;
  for (var oy = 0; oy <= big.h - small.h; oy++) {
    for (var ox = 0; ox <= big.w - small.w; ox++) {
      var s = 0, q = 0;
      var m = 0.0;
      var i = 0;
      for (var y = 0; y < small.h; y++) {
        var o = (oy + y) * big.w + ox;
        for (var x = 0; x < small.w; x++, i++, o++) {
          final v = big.px[o];
          s += v;
          q += v * v;
          m += v * z[i];
        }
      }
      final d = q - s * s / n;
      if (d < n * 60) continue;
      final c = m / math.sqrt(d * dev);
      if (c > best) best = c;
    }
  }
  return best;
}

double _inside(Grey big, Grey small, int side, double from, double step) {
  final b = big.fitted(side);
  final fit = math.min(b.w / small.w, b.h / small.h);
  var best = -1.0;
  for (var k = 1.0; k >= from; k *= step) {
    final w = (small.w * fit * k).round(), h = (small.h * fit * k).round();
    if (w < 5 || h < 5) break;
    final c = _slide(b, small.sized(math.min(w, b.w), math.min(h, b.h)));
    if (c > best) best = c;
  }
  return best;
}

/// How surely [a] and [b] are one frame — whole, a part of the other, or
/// with something around it. 1: the same.
double sameFrame(
  Grey a,
  Grey b, {
  int side = Grey.side,
  double from = 0.35,
  double step = 0.92,
}) =>
    math.max(_inside(a, b, side, from, step), _inside(b, a, side, from, step));

/// A quick look at one part of many: the likeliest of [all].
List<(String, double)> roughFrames(Grey q, Map<String, Grey> all) => ([
  for (final e in all.entries)
    (e.key, sameFrame(q, e.value, side: 16, from: 0.4, step: 0.86)),
]..sort((a, b) => b.$2.compareTo(a.$2))).take(60).toList();

/// Those of [all] that show the frame [q], the surest first.
List<(String, double)> findFrame(
  Grey q,
  Map<String, Grey> all, {
  double sure = 0.87,
  List<(String, double)>? rough,
}) {
  final likely = rough ?? roughFrames(q, all);
  return [
    for (final (id, c) in likely.take(60))
      if (c > 0.62) (id, sameFrame(q, all[id]!)),
  ].where((e) => e.$2 >= sure).toList()..sort((a, b) => b.$2.compareTo(a.$2));
}

// ---------------------------------------------------------------- heads

/// Heads the network found: [out] is 5 rows (middle, size, sureness) of
/// [n] guesses for a picture shown to it as [w]×[h]; in shares of its sides.
List<(Box, double)> headsFrom(
  Float32List out,
  int n,
  int w,
  int h, {
  double sure = 0.37,
}) {
  final l = [
    for (var i = 0; i < n; i++)
      if (out[4 * n + i] > sure)
        (
          Box(
            (out[i] - out[2 * n + i] / 2) / w,
            (out[n + i] - out[3 * n + i] / 2) / h,
            (out[i] + out[2 * n + i] / 2) / w,
            (out[n + i] + out[3 * n + i] / 2) / h,
          ),
          out[4 * n + i],
        ),
  ]..sort((a, b) => b.$2.compareTo(a.$2));
  final kept = <(Box, double)>[];
  for (final x in l) {
    if (kept.every((k) => k.$1.overlap(x.$1) < 0.5)) kept.add(x);
  }
  return kept;
}

/// The look of a face as 768 whole numbers: its length does not matter.
Int8List packLook(Float32List v) {
  var top = 1e-9;
  for (final x in v) {
    top = math.max(top, x.abs());
  }
  return Int8List.fromList([for (final x in v) (x * 127 / top).round()]);
}

/// A look made ready for comparing many: of length 1.
Float32x4List lookOf(Int8List l) {
  var sum = 0;
  for (final x in l) {
    sum += x * x;
  }
  final k = sum == 0 ? 0.0 : 1 / math.sqrt(sum);
  final f = Float32List((l.length + 3) ~/ 4 * 4);
  for (var i = 0; i < l.length; i++) {
    f[i] = l[i] * k;
  }
  return f.buffer.asFloat32x4List();
}

/// How alike two looks are, −1…1.
double alike(Float32x4List a, Float32x4List b) {
  var s = Float32x4.zero();
  for (var i = 0; i < a.length; i++) {
    s += a[i] * b[i];
  }
  return s.x + s.y + s.z + s.w;
}

/// A drawn face on a photo.
class Face {
  final String file;
  final Box at;
  final Int8List look;
  const Face(this.file, this.at, this.look);
}

/// From here on two faces may be one character.
const maybeSame = 0.6;

/// Who may be on the photos: for each face the one of [known] it is most
/// like. [taken]: who is marked on a file already; [not]: who is not there.
/// The surest first; one name once a photo. Two names nearly as good, and
/// neither very good: nobody is named — on blurred, small and covered faces
/// that is where most mistakes are.
List<(Face, String, double)> guessWho(
  List<Face> faces,
  Map<String, List<Int8List>> known, {
  Map<String, Set<String>> taken = const {},
  Map<String, Set<String>> not = const {},
  double from = maybeSame,
  double gap = 0.06,
}) {
  final refs = {
    for (final e in known.entries) e.key: [for (final l in e.value) lookOf(l)],
  };
  final byFile = <String, List<Face>>{};
  for (final f in faces) {
    (byFile[f.file] ??= []).add(f);
  }
  final out = <(Face, String, double)>[];
  for (final e in byFile.entries) {
    final pairs = [
      for (final f in e.value)
        if (lookOf(f.look) case final look)
          for (final k in refs.entries)
            (
              f,
              k.key,
              k.value.fold(-1.0, (m, x) => math.max(m, alike(look, x))),
            ),
    ]..sort((a, b) => b.$3.compareTo(a.$3));
    final faceDone = <Face>{}, whoDone = <String>{};
    for (final (f, who, c) in pairs) {
      if (c < from) break;
      if (faceDone.contains(f) || whoDone.contains(who)) continue;
      if (not[e.key]?.contains(who) ?? false) continue;
      if (c < 0.8 &&
          pairs.any(
            (p) =>
                identical(p.$1, f) &&
                p.$2 != who &&
                p.$3 > c - gap &&
                !whoDone.contains(p.$2) &&
                !(not[e.key]?.contains(p.$2) ?? false),
          )) {
        continue;
      }
      faceDone.add(f);
      whoDone.add(who);
      if (!(taken[e.key]?.contains(who) ?? false)) out.add((f, who, c));
    }
  }
  return out..sort((a, b) => b.$3.compareTo(a.$3));
}

/// Faces that look like one another, nobody known: the biggest group first,
/// each on [least] photos or more.
List<List<Face>> groupFaces(
  List<Face> faces, {
  double from = 0.7,
  int least = 3,
}) {
  final groups = <(Float64List, List<Face>)>[];
  for (final f in faces) {
    var len = 0.0;
    for (final x in f.look) {
      len += x * x;
    }
    len = math.sqrt(math.max(1, len));
    var best = from;
    (Float64List, List<Face>)? into;
    for (final g in groups) {
      var ab = 0.0, bb = 0.0;
      final c = g.$1;
      for (var i = 0; i < c.length; i++) {
        ab += c[i] * f.look[i];
        bb += c[i] * c[i];
      }
      final a = ab / (len * math.sqrt(bb));
      if (a >= best) {
        best = a;
        into = g;
      }
    }
    if (into == null) {
      groups.add((into = (Float64List(f.look.length), [])));
    }
    for (var i = 0; i < f.look.length; i++) {
      into.$1[i] += f.look[i] / len;
    }
    into.$2.add(f);
  }
  return [
    for (final (_, l) in groups)
      if ({for (final f in l) f.file}.length >= least) l,
  ]..sort((a, b) => b.length.compareTo(a.length));
}
