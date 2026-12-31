/// Two pictures side by side in numbers: where the drawing differs, which of
/// them is sharper.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../core/avif.dart';
import 'page_fix.dart';
import 'variants.dart' show Change, FrameLook, changesOf;

/// What came of laying one picture over the other.
class PictureDiff {
  /// Fields the pictures were cut into, and how far apart each is, 0…255.
  final int across, down;
  final Uint8List fields;

  /// How many times sharper the first is; below 1 — the second.
  final double sharper;

  /// The frames are of another shape: they do not lie one on the other.
  final bool shape;

  /// One is coloured, the other black and white: only the lines were laid
  /// one on the other.
  final bool byLines;

  /// Byte for byte the same file.
  final bool same;

  /// A small detail differs, seen only when looked at closely.
  final bool detail;
  const PictureDiff({
    required this.across,
    required this.down,
    required this.fields,
    required this.sharper,
    this.shape = false,
    this.same = false,
    this.byLines = false,
    this.detail = false,
  });

  /// Farther apart than packing alone makes them.
  static const far = 24;

  /// One field this far apart is already a changed detail, however small:
  /// a picture saved smaller or packed harder strays by some 30.
  static const sure = 60;

  /// The same, with these places (parts of the picture) told of even when
  /// they are faint.
  PictureDiff withPlaces(List<ui.Rect> places) {
    if (places.isEmpty) return this;
    final f = Uint8List.fromList(fields);
    for (final p in places) {
      final r = math.min(across, (p.right * across).ceil());
      final b = math.min(down, (p.bottom * down).ceil());
      for (var y = (p.top * down).floor(); y < b; y++) {
        for (var x = (p.left * across).floor(); x < r; x++) {
          final i = y * across + x;
          if (f[i] >= 4) f[i] = math.max(f[i], far + 12);
        }
      }
    }
    return PictureDiff(
      across: across,
      down: down,
      fields: f,
      sharper: sharper,
      shape: shape,
      byLines: byLines,
      detail: true,
    );
  }

  double get share =>
      fields.isEmpty ? 0 : fields.where((x) => x > far).length / fields.length;

  // Shades drawn in place of colours are not another drawing yet.
  bool get other => share > (byLines ? 0.55 : 0.4);
  bool get partly =>
      !other &&
      (share > (byLines ? 0.02 : 0.002) ||
          detail ||
          !byLines && fields.any((x) => x > sure));
  bool get alike => !other && !partly;

  /// Which is sharper for the eye: 1 or 2, 0 = the same.
  int get clearer => other || byLines
      ? 0
      : sharper > 1.08
      ? 1
      : sharper < 1 / 1.08
      ? 2
      : 0;
}

/// [a] and [b] are pictures of [w]×[h] points, RGBA.
PictureDiff diffPixels(
  Uint8List a,
  Uint8List b,
  int w,
  int h, {
  int field = 16,
  bool shape = false,
}) {
  final across = (w / field).ceil(), down = (h / field).ceil();
  final sums = [Float64List(across * down * 3), Float64List(across * down * 3)];
  final counts = Int32List(across * down);
  final edge = [0.0, 0.0], mean = [Float64List(3), Float64List(3)];
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      counts[y ~/ field * across + x ~/ field]++;
    }
  }
  for (final (k, p) in [a, b].indexed) {
    final s = sums[k], m = mean[k];
    var e = 0.0;
    var before = Int32List(w), now = Int32List(w);
    for (var y = 0; y < h; y++) {
      final row = y ~/ field * across;
      for (var x = 0; x < w; x++) {
        final i = (y * w + x) * 4;
        final r = p[i], g = p[i + 1], bl = p[i + 2];
        final f = (row + x ~/ field) * 3;
        s[f] += r;
        s[f + 1] += g;
        s[f + 2] += bl;
        m[0] += r;
        m[1] += g;
        m[2] += bl;
        final grey = now[x] = (r * 3 + g * 6 + bl) ~/ 10;
        // Squares: real edges weigh, the dust of packing hardly does.
        if (x > 0) {
          final d = grey - now[x - 1];
          e += d * d;
        }
        if (y > 0) {
          final d = grey - before[x];
          e += d * d;
        }
      }
      final t = before;
      before = now;
      now = t;
    }
    edge[k] = e;
  }
  final all = math.max(1, w * h);
  // Another tint of the whole is not a change in the drawing.
  final tint = [for (var c = 0; c < 3; c++) (mean[0][c] - mean[1][c]) / all];
  final out = Uint8List(across * down);
  for (var i = 0; i < out.length; i++) {
    var most = 0.0;
    for (var c = 0; c < 3; c++) {
      final d = (sums[0][i * 3 + c] - sums[1][i * 3 + c]) / counts[i];
      most = math.max(most, math.min(d.abs(), (d - tint[c]).abs()));
    }
    out[i] = most.round().clamp(0, 255);
  }
  return PictureDiff(
    across: across,
    down: down,
    fields: out,
    sharper: edge[0] == edge[1]
        ? 1
        : math.sqrt((edge[0] + all) / (edge[1] + all)),
    shape: shape,
  );
}

Float32List _grey(Uint8List p, int n) {
  final g = Float32List(n);
  for (var i = 0; i < n; i++) {
    g[i] = (p[i * 4] * 3 + p[i * 4 + 1] * 6 + p[i * 4 + 2]) / 10;
  }
  return g;
}

/// How strongly lines go through each point: paint laid between them, of
/// whatever colour, changes it little.
Float32List _lines(Float32List g, int w, int h) {
  final out = Float32List(g.length);
  for (var y = 1; y < h - 1; y++) {
    for (var x = 1; x < w - 1; x++) {
      final i = y * w + x;
      final dx = g[i + 1] - g[i - 1], dy = g[i + w] - g[i - w];
      // Beyond a clear line it does not matter how clear.
      out[i] = math.min(80, math.sqrt(dx * dx + dy * dy));
    }
  }
  return out;
}

/// Mean over (2[r]+1)² points.
Float32List _soft(Float32List a, int w, int h, int r) {
  final t = Float32List(a.length), out = Float32List(a.length);
  for (var y = 0; y < h; y++) {
    var s = 0.0;
    for (var x = -r; x < w; x++) {
      if (x + r < w) s += a[y * w + x + r];
      if (x - r - 1 >= 0) s -= a[y * w + x - r - 1];
      if (x >= 0) t[y * w + x] = s / (2 * r + 1);
    }
  }
  for (var x = 0; x < w; x++) {
    var s = 0.0;
    for (var y = -r; y < h; y++) {
      if (y + r < h) s += t[(y + r) * w + x];
      if (y - r - 1 >= 0) s -= t[(y - r - 1) * w + x];
      if (y >= 0) out[y * w + x] = s / (2 * r + 1);
    }
  }
  return out;
}

double _together(Float32List a, Float32List b, Iterable<int> at) {
  var n = 0;
  var sa = 0.0, sb = 0.0, saa = 0.0, sbb = 0.0, sab = 0.0;
  for (final i in at) {
    n++;
    sa += a[i];
    sb += b[i];
    saa += a[i] * a[i];
    sbb += b[i] * b[i];
    sab += a[i] * b[i];
  }
  final va = saa - sa * sa / n, vb = sbb - sb * sb / n;
  return va <= 1e-3 || vb <= 1e-3
      ? 0
      : (sab - sa * sb / n) / math.sqrt(va * vb);
}

/// A coloured page against a black and white one: whether the same lines go
/// through each field.
PictureDiff diffLines(
  Uint8List a,
  Uint8List b,
  int w,
  int h, {
  int field = 32,
  bool shape = false,
}) {
  Float32List of(Uint8List p) => _soft(_lines(_grey(p, w * h), w, h), w, h, 2);
  final la = of(a), lb = of(b);
  final across = (w / field).ceil(), down = (h / field).ceil();
  final out = Uint8List(across * down);
  for (var fy = 0; fy < down; fy++) {
    for (var fx = 0; fx < across; fx++) {
      final at = [
        for (var y = fy * field; y < math.min(h, (fy + 1) * field); y++)
          for (var x = fx * field; x < math.min(w, (fx + 1) * field); x++)
            y * w + x,
      ];
      double mean(Float32List l) =>
          at.fold(0.0, (s, i) => s + l[i]) / at.length;
      final (ma, mb) = (mean(la), mean(lb));
      // Next to nothing is drawn there, in either.
      if (math.max(ma, mb) < 5) continue;
      final gone = math.min(ma, mb) < math.max(ma, mb) * 0.12;
      final t = gone ? 0.0 : _together(la, lb, at);
      out[fy * across + fx] = t < 0.3 ? 128 : 0;
    }
  }
  return PictureDiff(
    across: across,
    down: down,
    fields: out,
    sharper: 1,
    shape: shape,
    byLines: true,
  );
}

/// The lines of a whole page in a few numbers, to find it again when the
/// other one is painted; null when it does not open.
Future<Float32List?> pageLines(Uint8List bytes) async {
  const w = 240, h = 320, step = 10;
  try {
    final l = _lines(_grey(await _pixels(bytes, w, h), w * h), w, h);
    final out = Float32List(w ~/ step * (h ~/ step));
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        out[y ~/ step * (w ~/ step) + x ~/ step] += l[y * w + x];
      }
    }
    return out;
  } catch (_) {
    return null;
  }
}

/// −1…1; pages of one drawing are well above 0,5.
double linesAlike(Float32List a, Float32List b) =>
    _together(a, b, Iterable.generate(a.length));

Future<Uint8List> _pixels(Uint8List bytes, int w, int h) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(await drawable(bytes));
  final about = await ui.ImageDescriptor.encoded(buffer);
  final codec = await about.instantiateCodec(targetWidth: w, targetHeight: h);
  final f = await codec.getNextFrame();
  final d = await f.image.toByteData();
  f.image.dispose();
  codec.dispose();
  about.dispose();
  buffer.dispose();
  return d!.buffer.asUint8List();
}

bool _equal(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Null when one of them does not open. Both are laid out in the size of the
/// bigger one: there it is seen what the smaller has lost.
Future<PictureDiff?> comparePictures(
  Uint8List a,
  PageFacts fa,
  Uint8List b,
  PageFacts fb, {
  int most = 1600,
}) async {
  if (!fa.measured || !fb.measured || fa.hash == null || fb.hash == null) {
    return null;
  }
  if (_equal(a, b)) {
    return PictureDiff(
      across: 0,
      down: 0,
      fields: Uint8List(0),
      sharper: 1,
      same: true,
    );
  }
  final big = fa.width * fa.height >= fb.width * fb.height ? fa : fb;
  // A long strip would come out too narrow by its height.
  final scale = math.min(
    1.0,
    math.sqrt(most * most * 0.7 / (big.width * big.height)),
  );
  final w = math.max(1, (big.width * scale).round());
  final h = math.max(1, (big.height * scale).round());
  try {
    final (pa, pb) = (await _pixels(a, w, h), await _pixels(b, w, h));
    final ra = fa.width / fa.height, rb = fb.width / fb.height;
    final shape = ra / rb > 1.03 || rb / ra > 1.03;
    if (fa.coloured != fb.coloured) {
      final d = diffLines(
        pa,
        pb,
        w,
        h,
        field: math.max(8, math.max(w, h) ~/ 45),
        shape: shape,
      );
      // A touch of colour on an almost black and white page: as usual.
      if (!d.other) return d;
    }
    // Bars around the drawing (a screenshot) must not hide a small detail.
    final finer = math.max(
      FrameLook.from(pa, w, h).finer,
      FrameLook.from(pb, w, h).finer,
    );
    final d = diffPixels(
      pa,
      pb,
      w,
      h,
      field: math.max(4, math.max(w, h) ~/ (90 * finer)),
      shape: shape,
    );
    if (shape || d.other || fa.coloured != fb.coloured) return d;
    // A slight one: another shade of a dress, a thing of a few points.
    return d.withPlaces([
      for (final c in (await changesOf(a, b))?.places ?? const <Change>[]) c.a,
    ]);
  } catch (_) {
    return null;
  }
}
