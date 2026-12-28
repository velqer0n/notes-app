/// Two pictures side by side in numbers: where the drawing differs, which of
/// them is sharper.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'page_fix.dart';

/// What came of laying one picture over the other.
class PictureDiff {
  /// Fields the pictures were cut into, and how far apart each is, 0…255.
  final int across, down;
  final Uint8List fields;

  /// How many times sharper the first is; below 1 — the second.
  final double sharper;

  /// The frames are of another shape: they do not lie one on the other.
  final bool shape;

  /// Byte for byte the same file.
  final bool same;
  const PictureDiff({
    required this.across,
    required this.down,
    required this.fields,
    required this.sharper,
    this.shape = false,
    this.same = false,
  });

  /// Farther apart than packing alone makes them.
  static const far = 24;

  double get share =>
      fields.isEmpty ? 0 : fields.where((x) => x > far).length / fields.length;

  bool get other => share > 0.4;
  bool get partly => !other && share > 0.002;
  bool get alike => !other && !partly;

  /// Which is sharper for the eye: 1 or 2, 0 = the same.
  int get clearer => other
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

Future<Uint8List> _pixels(Uint8List bytes, int w, int h) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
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
    return diffPixels(
      pa,
      pb,
      w,
      h,
      field: math.max(4, math.max(w, h) ~/ 90),
      shape: ra / rb > 1.03 || rb / ra > 1.03,
    );
  } catch (_) {
    return null;
  }
}
