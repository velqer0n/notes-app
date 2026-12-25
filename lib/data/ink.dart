/// A signature as bare ink: how dark it is at every point, no paper and no
/// colour. Taken from a photo or drawn, then straightened, made thicker,
/// cleaned.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

class Ink {
  final int width, height;

  /// 0 is paper, 255 ink.
  final Uint8List a;
  Ink(this.width, this.height, this.a) : assert(a.length == width * height);
  Ink.empty(this.width, this.height) : a = Uint8List(width * height);

  bool get isBlank => !a.any((v) => v > 60);

  Map<String, dynamic> toJson() => {
    'w': width,
    'h': height,
    'a': base64Encode(zlib.encode(a)),
  };
  static Ink fromJson(Map<String, dynamic> m) => Ink(
    m['w'] as int,
    m['h'] as int,
    Uint8List.fromList(zlib.decode(base64Decode(m['a'] as String))),
  );

  double _at(double x, double y) {
    final x0 = x.floor(), y0 = y.floor();
    double v(int x, int y) => x < 0 || y < 0 || x >= width || y >= height
        ? 0
        : a[y * width + x].toDouble();
    final fx = x - x0, fy = y - y0;
    return (v(x0, y0) * (1 - fx) + v(x0 + 1, y0) * fx) * (1 - fy) +
        (v(x0, y0 + 1) * (1 - fx) + v(x0 + 1, y0 + 1) * fx) * fy;
  }

  /// Pixels of one colour, as the screen wants them (premultiplied RGBA).
  Uint8List rgba(int rgb) {
    final out = Uint8List(a.length * 4);
    final r = rgb >> 16 & 255, g = rgb >> 8 & 255, b = rgb & 255;
    for (var i = 0; i < a.length; i++) {
      final v = a[i];
      if (v == 0) continue;
      out[i * 4] = r * v ~/ 255;
      out[i * 4 + 1] = g * v ~/ 255;
      out[i * 4 + 2] = b * v ~/ 255;
      out[i * 4 + 3] = v;
    }
    return out;
  }

  /// Only the part with ink, a little air around.
  Ink trimmed({int air = 6}) {
    var l = width, t = height, r = -1, b = -1;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        if (a[y * width + x] < 40) continue;
        l = math.min(l, x);
        r = math.max(r, x);
        t = math.min(t, y);
        b = math.max(b, y);
      }
    }
    if (r < 0) return this;
    l -= air;
    t -= air;
    final w = r + air + 1 - l, h = b + air + 1 - t;
    final out = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      final sy = y + t;
      if (sy < 0 || sy >= height) continue;
      for (var x = 0; x < w; x++) {
        final sx = x + l;
        if (sx >= 0 && sx < width) out[y * w + x] = a[sy * width + sx];
      }
    }
    return Ink(w, h, out);
  }

  /// Its corners pulled to [to] (left top, right top, right bottom, left
  /// bottom; 0..1 of the frame, may go beyond it): a crooked one is made
  /// straight. The frame grows to hold all of it.
  Ink pulled(List<Offset> to) {
    final pts = [for (final o in to) Offset(o.dx * width, o.dy * height)];
    final l = pts.map((o) => o.dx).reduce(math.min);
    final t = pts.map((o) => o.dy).reduce(math.min);
    final w = math.max(1, (pts.map((o) => o.dx).reduce(math.max) - l).round());
    final h = math.max(1, (pts.map((o) => o.dy).reduce(math.max) - t).round());
    final m = Homography.between([
      for (final o in pts) o - Offset(l, t),
    ], _corners(width.toDouble(), height.toDouble()));
    if (m == null) return this;
    final out = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final s = m.map(x + .5, y + .5);
        out[y * w + x] = _at(s.dx - .5, s.dy - .5).round();
      }
    }
    return Ink(w, h, out);
  }

  /// Lines thicker ([k] above 0) or thinner (below), -1..1.
  Ink thicker(double k) {
    if (k.abs() < .02) return this;
    final r = math.max(1, (_pen() * .35).round());
    // The frame stays: what was rubbed out keeps its place.
    final w = width, h = height;
    var b = Float32List(w * h);
    for (var i = 0; i < b.length; i++) {
      b[i] = a[i] / 255;
    }
    final sharp = b;
    b = _blur(_blur(b, w, h, r), w, h, r);
    final out = Uint8List(w * h);
    final n = k.abs();
    for (var i = 0; i < b.length; i++) {
      // A spread line cut low is a thick one, cut high a thin one.
      final cut = k > 0 ? .55 - .47 * n : .5 + .35 * n;
      final v = ((b[i] - cut) * 6 + .5).clamp(0.0, 1.0);
      final to = k > 0 ? math.max(v, sharp[i]) : math.min(v, sharp[i]);
      out[i] = ((sharp[i] + (to - sharp[i]) * math.min(1, n * 3)) * 255)
          .round();
    }
    return Ink(w, h, out);
  }

  /// How wide its lines are, about: the area over half the outline.
  double _pen() {
    var area = 0, edge = 0;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final i = y * width + x;
        if (a[i] < 128) continue;
        area++;
        if (x == 0 || a[i - 1] < 128) edge++;
        if (x == width - 1 || a[i + 1] < 128) edge++;
        if (y == 0 || a[i - width] < 128) edge++;
        if (y == height - 1 || a[i + width] < 128) edge++;
      }
    }
    return edge == 0 ? 1 : 2 * area / edge;
  }

  /// Rubbed out along [line] (points 0..1), [size] of the width across.
  Ink erased(List<Offset> line, double size) {
    final out = Uint8List.fromList(a);
    final r = math.max(1.0, size * width / 2);
    void dot(double cx, double cy) {
      for (
        var y = math.max(0, (cy - r).floor());
        y <= math.min(height - 1, cy + r);
        y++
      ) {
        for (
          var x = math.max(0, (cx - r).floor());
          x <= math.min(width - 1, cx + r);
          x++
        ) {
          final d = (x - cx) * (x - cx) + (y - cy) * (y - cy);
          if (d <= r * r) out[y * width + x] = 0;
        }
      }
    }

    for (var i = 0; i < line.length; i++) {
      final p = Offset(line[i].dx * width, line[i].dy * height);
      final q = i == 0
          ? p
          : Offset(line[i - 1].dx * width, line[i - 1].dy * height);
      final n = math.max(1, ((p - q).distance / r * 2).ceil());
      for (var k = 0; k <= n; k++) {
        final o = Offset.lerp(q, p, k / n)!;
        dot(o.dx, o.dy);
      }
    }
    return Ink(width, height, out);
  }

  /// Without specks: spots much smaller than the signature itself.
  Ink clean() {
    final seen = Uint8List(a.length);
    final spots = <List<int>>[];
    for (var i = 0; i < a.length; i++) {
      if (seen[i] != 0 || a[i] < 30) continue;
      final spot = <int>[i];
      seen[i] = 1;
      for (var k = 0; k < spot.length; k++) {
        final x = spot[k] % width, y = spot[k] ~/ width;
        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            final nx = x + dx, ny = y + dy;
            if (nx < 0 || ny < 0 || nx >= width || ny >= height) continue;
            final j = ny * width + nx;
            if (seen[j] != 0 || a[j] < 30) continue;
            seen[j] = 1;
            spot.add(j);
          }
        }
      }
      spots.add(spot);
    }
    if (spots.isEmpty) return this;
    final big = spots.map((s) => s.length).reduce(math.max);
    final out = Uint8List(a.length);
    for (final s in spots) {
      if (s.length < math.max(8, big * .01)) continue;
      for (final i in s) {
        out[i] = a[i];
      }
    }
    return Ink(width, height, out);
  }
}

List<Offset> _corners(double w, double h) => [
  Offset.zero,
  Offset(w, 0),
  Offset(w, h),
  Offset(0, h),
];

/// The part of a photo inside [corners] (left top, right top, right bottom,
/// left bottom; 0..1), seen straight on, with only the ink left. [keep]
/// 0..1: more of it keeps pale lines, and the paper's pattern too.
Ink inkFromPhoto(
  Uint8List rgba,
  int w,
  int h,
  List<Offset> corners, {
  double keep = .5,
  int side = 1100,
}) {
  final c = [for (final o in corners) Offset(o.dx * w, o.dy * h)];
  final long = math.max((c[1] - c[0]).distance, (c[2] - c[3]).distance);
  final high = math.max((c[3] - c[0]).distance, (c[2] - c[1]).distance);
  final k = math.min(2.0, side / math.max(long, high));
  final ow = math.max(8, (long * k).round());
  final oh = math.max(8, (high * k).round());
  final m = Homography.between(_corners(ow.toDouble(), oh.toDouble()), c);
  if (m == null) return Ink.empty(ow, oh);
  // The darkest of the three: blue and black ink alike stand out.
  final v = Float32List(ow * oh);
  double px(int x, int y) {
    final i = (y.clamp(0, h - 1) * w + x.clamp(0, w - 1)) * 4;
    return math.min(rgba[i], math.min(rgba[i + 1], rgba[i + 2])).toDouble();
  }

  for (var y = 0; y < oh; y++) {
    for (var x = 0; x < ow; x++) {
      final s = m.map(x + .5, y + .5) - const Offset(.5, .5);
      final x0 = s.dx.floor(), y0 = s.dy.floor();
      final fx = s.dx - x0, fy = s.dy - y0;
      v[y * ow + x] =
          (px(x0, y0) * (1 - fx) + px(x0 + 1, y0) * fx) * (1 - fy) +
          (px(x0, y0 + 1) * (1 - fx) + px(x0 + 1, y0 + 1) * fx) * fy;
    }
  }
  // The paper around each point, shadows and all: the bright ones near it.
  final r = math.max(8, math.min(ow, oh) ~/ 6);
  final mean = _blur(v, ow, oh, r);
  final up = Float32List(v.length), n = Float32List(v.length);
  for (var i = 0; i < v.length; i++) {
    if (v[i] >= mean[i] * .97) {
      up[i] = v[i];
      n[i] = 1;
    }
  }
  final sum = _blur(up, ow, oh, r), cnt = _blur(n, ow, oh, r);
  final cut = .46 - .36 * keep.clamp(0.0, 1.0);
  final out = Uint8List(v.length);
  for (var i = 0; i < v.length; i++) {
    final paper = cnt[i] < 1e-4 ? mean[i] : sum[i] / cnt[i];
    if (paper < 8) continue;
    final dark = 1 - v[i] / paper;
    out[i] = (((dark - cut) / .16 + .5).clamp(0.0, 1.0) * 255).round();
  }
  return Ink(ow, oh, out).clean();
}

/// Mean over a square of 2r+1, the edges by what is there.
Float32List _blur(Float32List v, int w, int h, int r) {
  final t = Float32List(v.length), out = Float32List(v.length);
  for (var y = 0; y < h; y++) {
    var s = 0.0;
    var n = 0;
    for (var x = 0; x < math.min(r, w); x++) {
      s += v[y * w + x];
      n++;
    }
    for (var x = 0; x < w; x++) {
      if (x + r < w) {
        s += v[y * w + x + r];
        n++;
      }
      if (x - r - 1 >= 0) {
        s -= v[y * w + x - r - 1];
        n--;
      }
      t[y * w + x] = s / n;
    }
  }
  for (var x = 0; x < w; x++) {
    var s = 0.0;
    var n = 0;
    for (var y = 0; y < math.min(r, h); y++) {
      s += t[y * w + x];
      n++;
    }
    for (var y = 0; y < h; y++) {
      if (y + r < h) {
        s += t[(y + r) * w + x];
        n++;
      }
      if (y - r - 1 >= 0) {
        s -= t[(y - r - 1) * w + x];
        n--;
      }
      out[y * w + x] = s / n;
    }
  }
  return out;
}

/// Four points onto four others, straight lines staying straight.
class Homography {
  final List<double> m;
  const Homography._(this.m);

  static Homography? between(List<Offset> from, List<Offset> to) {
    final a = <List<double>>[];
    for (var i = 0; i < 4; i++) {
      final x = from[i].dx, y = from[i].dy, u = to[i].dx, v = to[i].dy;
      a.add([x, y, 1, 0, 0, 0, -u * x, -u * y, u]);
      a.add([0, 0, 0, x, y, 1, -v * x, -v * y, v]);
    }
    for (var c = 0; c < 8; c++) {
      var p = c;
      for (var r = c + 1; r < 8; r++) {
        if (a[r][c].abs() > a[p][c].abs()) p = r;
      }
      if (a[p][c].abs() < 1e-9) return null;
      final t = a[c];
      a[c] = a[p];
      a[p] = t;
      for (var r = 0; r < 8; r++) {
        if (r == c) continue;
        final k = a[r][c] / a[c][c];
        if (k == 0) continue;
        for (var j = c; j < 9; j++) {
          a[r][j] -= k * a[c][j];
        }
      }
    }
    return Homography._([for (var i = 0; i < 8; i++) a[i][8] / a[i][i], 1]);
  }

  Offset map(double x, double y) {
    final z = m[6] * x + m[7] * y + m[8];
    return Offset(
      (m[0] * x + m[1] * y + m[2]) / z,
      (m[3] * x + m[4] * y + m[5]) / z,
    );
  }
}

/// A kept signature.
class Sign {
  final String id, name;
  final Ink ink;

  /// Its usual colour, 0xRRGGBB.
  final int color;
  const Sign(this.id, this.name, this.ink, this.color);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'color': color,
    ...ink.toJson(),
  };
  static Sign? read(Object? j) {
    try {
      final m = (j as Map).cast<String, dynamic>();
      return Sign(
        '${m['id']}',
        '${m['name']}',
        Ink.fromJson(m),
        (m['color'] as num).toInt(),
      );
    } catch (_) {
      return null;
    }
  }
}
