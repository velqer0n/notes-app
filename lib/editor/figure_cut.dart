import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import '../services/extra_part.dart';
import 'smart_cut.dart';

/// Cutting a figure out with a small neural network that knows what a thing
/// is (MobileSAM), on the phone and with no internet. Colours alone
/// ([smartCut]) cannot tell a white hat from a white sky.
///
/// The network looks at a picture once (slow, a second or so) and then is
/// asked about it many times (fast): «what is it at this point?».

/// The side of what the network sees and of what it answers.
const _eye = 1024, _grid = 256;

/// The two halves of the network.
abstract class FigureNet {
  /// Looks at 3×1024×1024 numbers; the result is given to [ask].
  Future<Object> look(Float32List pixels);

  /// Three guesses, 256×256 each, > 0 where the thing is, and how sure the
  /// network is of each. [labels]: 1 the thing, 0 not it, 2 and 3 corners
  /// of a box around it.
  Future<(Float32List, List<double>)> ask(
    Object seen,
    Float32List points,
    List<int> labels,
  );

  Future<void> forget(Object seen);
  Future<void> close();
}

class OnnxFigureNet implements FigureNet {
  /// Where its two files are; else where [ExtraPart.cut] keeps them.
  final Directory? dir;
  OnnxFigureNet([this.dir]);
  OrtSession? _look, _ask;

  Future<OrtSession> _open(String name) => OnnxRuntime().createSession(
    '${(dir ?? ExtraPart.cut.dir)!.path}/$name.onnx',
    // A big arena would stay taken after the first look.
    options: OrtSessionOptions(intraOpNumThreads: 4, useArena: false),
  );

  @override
  Future<Object> look(Float32List pixels) async {
    final s = _look ??= await _open('look');
    final x = await OrtValue.fromList(pixels, [1, 3, _eye, _eye]);
    try {
      return await s.run({'pixel_values': x});
    } finally {
      await x.dispose();
    }
  }

  @override
  Future<(Float32List, List<double>)> ask(
    Object seen,
    Float32List points,
    List<int> labels,
  ) async {
    final s = _ask ??= await _open('ask');
    final n = labels.length;
    final p = await OrtValue.fromList(points, [1, 1, n, 2]);
    final l = await OrtValue.fromList(Int64List.fromList(labels), [1, 1, n]);
    Map<String, OrtValue>? r;
    try {
      r = await s.run({
        ...seen as Map<String, OrtValue>,
        'input_points': p,
        'input_labels': l,
      });
      final m = await r['pred_masks']!.asFlattenedList();
      final q = await r['iou_scores']!.asFlattenedList();
      return (
        m is Float32List ? m : Float32List.fromList(m.cast<double>()),
        q.cast<double>().toList(),
      );
    } finally {
      for (final v in [p, l, ...?r?.values]) {
        await v.dispose();
      }
    }
  }

  @override
  Future<void> forget(Object seen) async {
    for (final v in (seen as Map<String, OrtValue>).values) {
      await v.dispose();
    }
  }

  @override
  Future<void> close() async {
    await _look?.close();
    await _ask?.close();
    _look = _ask = null;
  }
}

/// A part of the picture the network has looked at, in the mask's pixels.
class _Seen {
  final Object data;
  final int x, y, w, h;

  /// Cells of the answer that are on the picture (the rest is padding).
  final int gw, gh;
  _Seen(this.data, this.x, this.y, this.w, this.h, this.gw, this.gh);

  bool holds(double px, double py) =>
      px >= x && py >= y && px < x + w && py < y + h;
}

class _Guess {
  final Float32List m;
  final double sure;

  /// How little the border moves when asked more or less strictly.
  final double firm;
  _Guess(this.m, this.sure, this.firm);
  double get worth => sure * firm;
}

class FigureCutter {
  final FigureNet net;
  final Uint8List rgba;
  final int w, h;
  _Seen? _seen;

  /// [rgba] is the photo at the size of the mask, [w]×[h].
  FigureCutter(this.net, this.rgba, this.w, this.h);

  /// One thing at a time: the network must not be closed under a question.
  Future<void> _last = Future.value();
  Future<T> _turn<T>(Future<T> Function() f) {
    final r = _last.then((_) => f());
    _last = r.then((_) {}, onError: (Object _) {});
    return r;
  }

  Future<void> close() => _turn(() async {
    final s = _seen;
    _seen = null;
    if (s != null) await net.forget(s.data);
    await net.close();
  });

  Future<_Seen> _look(int x, int y, int cw, int ch) async {
    final old = _seen;
    if (old != null) {
      if (old.x == x && old.y == y && old.w == cw && old.h == ch) return old;
      _seen = null;
      await net.forget(old.data);
    }
    final src = rgba, sw = w;
    final (px, ew, eh) = await Isolate.run(
      () => netPixels(src, sw, x, y, cw, ch),
    );
    final gw = math.max(1, (ew * _grid / _eye).round());
    final gh = math.max(1, (eh * _grid / _eye).round());
    return _seen = _Seen(await net.look(px), x, y, cw, ch, gw, gh);
  }

  /// [pts] are cells of the grid.
  Future<List<_Guess>> _ask(
    _Seen s,
    List<(double, double)> pts,
    List<int> labels,
  ) async {
    const k = _eye / _grid;
    final p = Float32List(pts.length * 2);
    for (var i = 0; i < pts.length; i++) {
      p[i * 2] = pts[i].$1 * k;
      p[i * 2 + 1] = pts[i].$2 * k;
    }
    final (all, sure) = await net.ask(s.data, p, labels);
    const n = _grid * _grid;
    return [
      for (var q = 0; q < sure.length; q++)
        () {
          final m = Float32List.sublistView(all, q * n, (q + 1) * n);
          var strict = 0, loose = 0;
          for (var y = 0; y < s.gh; y++) {
            for (var x = 0; x < s.gw; x++) {
              final v = m[y * _grid + x];
              if (v > 1) strict++;
              if (v > -1) loose++;
            }
          }
          return _Guess(m, sure[q], loose == 0 ? 0 : strict / loose);
        }(),
    ];
  }

  /// The figure inside the line [outline] (0…1 of the picture's sides).
  Future<CutMask> outline(List<(double, double)> outline) =>
      _turn(() => _outline(outline));

  Future<CutMask> _outline(List<(double, double)> outline) async {
    var l = 1.0, t = 1.0, r = 0.0, b = 0.0;
    for (final (x, y) in outline) {
      l = math.min(l, x);
      t = math.min(t, y);
      r = math.max(r, x);
      b = math.max(b, y);
    }
    final rough = CutMask(w, h);
    fillPolygon(rough, [for (final (x, y) in outline) (x * w, y * h)]);
    final area = rough.a.where((v) => v > 127).length;
    if (area < 64) return CutMask(w, h);
    // With what is around it the figure is understood better.
    final m = math.sqrt(area) * 0.6;
    final x0 = math.max(0, (l * w - m).floor());
    final y0 = math.max(0, (t * h - m).floor());
    final x1 = math.min(w, (r * w + m).ceil());
    final y1 = math.min(h, (b * h + m).ceil());
    final s = await _look(x0, y0, x1 - x0, y1 - y0);

    final line = CutMask(s.gw, s.gh);
    fillPolygon(line, [
      for (final (x, y) in outline)
        ((x * w - s.x) * s.gw / s.w, (y * h - s.y) * s.gh / s.h),
    ]);
    final cells = line.a.where((v) => v > 127).length;
    if (cells < 16) return CutMask(w, h);
    final size = math.sqrt(cells);
    final deep = distanceTo(line, inside: false, edges: true);
    final away = distanceTo(line, inside: true);
    // A finger is not exact: a little outside the line is allowed too.
    final slack = size * 0.05;

    final box = line.bounds!;
    final corners = [
      (box.$1 + 0.0, box.$2 + 0.0),
      (box.$3 - 1.0, box.$4 - 1.0),
    ];
    final sum = Float64List(line.a.length);
    var weight = 0.0;
    // The same question put in several ways: the answers are weighed.
    for (final (yes, no) in const [(1, 0), (3, 0), (3, 6), (5, 0), (5, 10)]) {
      final ins = _inner(line, deep, yes), outs = _outer(line, away, size, no);
      final got = await _ask(
        s,
        [...ins, ...outs, ...corners],
        [for (final _ in ins) 1, for (final _ in outs) 0, 2, 3],
      );
      _Guess? best;
      var top = -1.0, tidy = 0.0;
      for (final g in got) {
        var all = 0, within = 0;
        for (var y = 0, i = 0; y < s.gh; y++) {
          for (var x = 0; x < s.gw; x++, i++) {
            if (g.m[y * _grid + x] <= 0) continue;
            all++;
            if (line.a[i] > 127) within++;
          }
        }
        if (all == 0) continue;
        final own = within / all;
        final v = g.sure + own + 0.5 * math.min(within / cells, 0.5);
        if (v > top) {
          top = v;
          best = g;
          tidy = own;
        }
      }
      if (best == null) continue;
      final k = math.pow(best.worth * tidy, 2).toDouble();
      weight += k;
      for (var y = 0, i = 0; y < s.gh; y++) {
        for (var x = 0; x < s.gw; x++, i++) {
          sum[i] += k * _soft(best.m[y * _grid + x]);
        }
      }
    }
    if (weight <= 0) return CutMask(w, h);
    final fig = Float32List(sum.length);
    for (var i = 0; i < fig.length; i++) {
      fig[i] = away[i] < slack ? sum[i] / weight : -1;
    }
    await _dropStrangers(s, fig, deep, away, size, slack);
    return _paint(s, fig);
  }

  /// Things that reach into the outline but lie mostly outside of it are
  /// not of the figure.
  Future<void> _dropStrangers(
    _Seen s,
    Float32List fig,
    Float32List deep,
    Float32List away,
    double size,
    double slack,
  ) async {
    final tried = CutMask(s.gw, s.gh);
    for (var probe = 0; probe < 12; probe++) {
      var whole = 0;
      final left = CutMask(s.gw, s.gh);
      for (var i = 0; i < fig.length; i++) {
        if (fig[i] <= 0) continue;
        whole++;
        if (deep[i] < size * 0.12 && tried.a[i] == 0) left.a[i] = 255;
      }
      final room = distanceTo(left, inside: false, edges: true);
      var at = 0;
      for (var i = 1; i < room.length; i++) {
        if (room[i] > room[at]) at = i;
      }
      if (room[at] < math.max(1.5, size * 0.008)) return;
      final x = at % s.gw + 0.5, y = at ~/ s.gw + 0.5;
      strokeMask(tried, x, y, x, y, size * 0.06, add: true, soft: 0);
      final got = await _ask(s, [(x, y)], [1])
        ..sort((a, b) => b.worth.compareTo(a.worth));
      for (final g in got) {
        if (g.worth < 0.55 || g.m[(at ~/ s.gw) * _grid + at % s.gw] <= 0) {
          continue;
        }
        var all = 0, out = 0, part = 0;
        for (var yy = 0, i = 0; yy < s.gh; yy++) {
          for (var xx = 0; xx < s.gw; xx++, i++) {
            if (g.m[yy * _grid + xx] <= 0) continue;
            all++;
            if (away[i] >= slack) out++;
            if (fig[i] > 0) part++;
          }
        }
        if (all < size * size * 0.002) continue;
        if (out > all * 0.4 && part < whole * 0.3) {
          _subtract(s, fig, g.m);
          break;
        }
      }
    }
  }

  static void _subtract(_Seen s, Float32List fig, Float32List m) {
    for (var y = 0, i = 0; y < s.gh; y++) {
      for (var x = 0; x < s.gw; x++, i++) {
        fig[i] = math.min(fig[i], -_soft(m[y * _grid + x]));
      }
    }
  }

  /// The thing under a finger at ([x], [y]) (0…1): taken away from [now]
  /// when it is there, added when it is not. Null: nothing clear is there.
  Future<CutMask?> tap(double x, double y, CutMask now) =>
      _turn(() => _tap(x, y, now));

  Future<CutMask?> _tap(double x, double y, CutMask now) async {
    final px = x * w, py = y * h;
    var s = _seen;
    if (s == null || !s.holds(px, py)) s = await _look(0, 0, w, h);
    final at = py.floor().clamp(0, h - 1) * w + px.floor().clamp(0, w - 1);
    final add = now.a[at] <= 127;
    final got = await _ask(
      s,
      [((px - s.x) * s.gw / s.w, (py - s.y) * s.gh / s.h)],
      [1],
    );
    var had = 0;
    for (final v in now.a) {
      if (v > 127) had++;
    }
    CutMask? best;
    var top = 0.0;
    for (final g in got) {
      final fig = Float32List(s.gw * s.gh);
      for (var yy = 0, i = 0; yy < s.gh; yy++) {
        for (var xx = 0; xx < s.gw; xx++, i++) {
          fig[i] = _soft(g.m[yy * _grid + xx]);
        }
      }
      final m = await _paint(s, fig, tidy: false);
      if (m.a[at] <= 127) continue;
      var part = 0;
      for (var i = 0; i < m.a.length; i++) {
        if (m.a[i] <= 127) continue;
        if ((now.a[i] > 127) != add) part++;
      }
      // Never more than half of what is there at once: that is a miss.
      if (part > had * (add ? 1.0 : 0.5) || part == 0) continue;
      final v = g.sure + g.firm;
      if (v > top) {
        top = v;
        best = m;
      }
    }
    if (best == null || top < 0.9) return null;
    final r = now.copy();
    for (var i = 0; i < r.a.length; i++) {
      r.a[i] = add
          ? math.max(r.a[i], best.a[i])
          : math.min(r.a[i], 255 - best.a[i]);
    }
    return r;
  }

  /// From the grid to the mask, the border laid along the picture's lines.
  Future<CutMask> _paint(_Seen s, Float32List fig, {bool tidy = true}) {
    final src = rgba, fw = w, fh = h;
    final (x, y, cw, ch, gw, gh) = (s.x, s.y, s.w, s.h, s.gw, s.gh);
    return Isolate.run(() {
      final small = CutMask(gw, gh);
      for (var i = 0; i < fig.length; i++) {
        small.a[i] = ((fig[i] * 0.5 + 0.5) * 255).round().clamp(0, 255);
      }
      if (tidy) dropCrumbs(small);
      final big = scaleMask(small, cw, ch);
      final part = Uint8List(cw * ch * 4);
      for (var j = 0; j < ch; j++) {
        final from = ((y + j) * fw + x) * 4;
        part.setRange(j * cw * 4, (j + 1) * cw * 4, src, from);
      }
      for (var i = 0; i < big.a.length; i++) {
        big.a[i] = ((big.a[i] - 127.5) * 3 + 127.5).round().clamp(0, 255);
      }
      final fine = refineEdge(part, big, math.max(1, (0.8 * cw / gw).round()));
      final r = CutMask(fw, fh);
      for (var j = 0; j < ch; j++) {
        r.a.setRange((y + j) * fw + x, (y + j) * fw + x + cw, fine.a, j * cw);
      }
      return r;
    });
  }
}

/// −1…1 of what the network says.
double _soft(double v) {
  final e = math.exp(v.clamp(-30.0, 30.0) * 2 / 3);
  return (e - 1) / (e + 1);
}

/// [n] points well inside, far from each other.
List<(double, double)> _inner(CutMask m, Float32List deep, int n) {
  final r = <(double, double)>[];
  final most = deep.reduce(math.max);
  for (var k = 0; k < n; k++) {
    var best = -1.0, at = 0;
    for (var i = 0; i < deep.length; i++) {
      var v = deep[i];
      if (k > 0) {
        if (v <= most * 0.3) continue;
        v *= 3;
        for (final (x, y) in r) {
          final dx = i % m.w + 0.5 - x, dy = i ~/ m.w + 0.5 - y;
          v = math.min(v, math.sqrt(dx * dx + dy * dy));
        }
      }
      if (v > best) {
        best = v;
        at = i;
      }
    }
    r.add((at % m.w + 0.5, at ~/ m.w + 0.5));
  }
  return r;
}

/// [n] points around the outline, a little way off.
List<(double, double)> _outer(CutMask m, Float32List away, double size, int n) {
  if (n == 0) return const [];
  final band = [
    for (var i = 0; i < away.length; i++)
      if ((away[i] - size * 0.09).abs() < 1) i,
  ];
  if (band.isEmpty) return const [];
  return [
    for (var k = 0; k < n; k++)
      () {
        final i = band[k * (band.length - 1) ~/ math.max(1, n - 1)];
        return (i % m.w + 0.5, i ~/ m.w + 0.5);
      }(),
  ];
}

/// The part ([x], [y], [cw]×[ch]) of a picture as the network wants it: the
/// longer side is 1024, the rest is empty; and the size it takes there.
(Float32List, int, int) netPixels(
  Uint8List rgba,
  int w,
  int x,
  int y,
  int cw,
  int ch,
) {
  const mean = [0.485, 0.456, 0.406], dev = [0.229, 0.224, 0.225];
  final k = _eye / math.max(cw, ch);
  final ew = math.max(1, (cw * k).round()), eh = math.max(1, (ch * k).round());
  final out = Float32List(3 * _eye * _eye);
  for (var j = 0; j < eh; j++) {
    final fy = ((j + 0.5) * ch / eh - 0.5).clamp(0.0, ch - 1.0);
    final y0 = fy.floor(), y1 = math.min(y0 + 1, ch - 1);
    final ky = fy - y0;
    for (var i = 0; i < ew; i++) {
      final fx = ((i + 0.5) * cw / ew - 0.5).clamp(0.0, cw - 1.0);
      final x0 = fx.floor(), x1 = math.min(x0 + 1, cw - 1);
      final kx = fx - x0;
      final a = ((y + y0) * w + x + x0) * 4, b = ((y + y0) * w + x + x1) * 4;
      final c = ((y + y1) * w + x + x0) * 4, d = ((y + y1) * w + x + x1) * 4;
      for (var q = 0; q < 3; q++) {
        final v =
            (rgba[a + q] * (1 - kx) + rgba[b + q] * kx) * (1 - ky) +
            (rgba[c + q] * (1 - kx) + rgba[d + q] * kx) * ky;
        out[(q * _eye + j) * _eye + i] = (v / 255 - mean[q]) / dev[q];
      }
    }
  }
  return (out, ew, eh);
}
