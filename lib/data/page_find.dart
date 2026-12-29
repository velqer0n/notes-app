/// Finds the page a crop, a screenshot or another version of a page came
/// from. Pages are kept as tiny grey copies [lookWide] points wide; the
/// likeliest are then laid under the crop in more detail. By the drawing
/// alone: words, colour and packing may differ.
library;

import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'photo_look.dart';

const lookWide = 48;
const _firstWide = 32;

/// Where the crop lies: how sure (−1…1), how wide it is and where its left
/// upper corner is, in shares of the page's width.
typedef Lain = ({double sure, double wide, double x, double y});
const _nowhere = (sure: -1.0, wide: 0.0, x: 0.0, y: 0.0);

/// The page made grey, [wide] points across.
Grey pageLook(Pixels p, {Box? box, int wide = lookWide}) {
  final b = box ?? Box(0, 0, p.w.toDouble(), p.h.toDouble());
  return Grey.of(
    p,
    box: b,
    to: math.max(4, (wide * math.max(1.0, b.h / b.w)).round()),
  );
}

/// Sums over any rectangle of a picture at once.
class _Sums {
  final Grey g;
  final Int32List s, q;
  _Sums(this.g)
    : s = Int32List((g.w + 1) * (g.h + 1)),
      q = Int32List((g.w + 1) * (g.h + 1)) {
    final w = g.w + 1;
    for (var y = 0; y < g.h; y++) {
      var a = 0, b = 0;
      for (var x = 0; x < g.w; x++) {
        final v = g.px[y * g.w + x];
        a += v;
        b += v * v;
        final o = (y + 1) * w + x + 1;
        s[o] = s[o - w] + a;
        // Wraps around on long strips; the difference still comes right.
        q[o] = q[o - w] + b;
      }
    }
  }

  int _of(Int32List t, int x, int y, int w, int h) {
    final k = g.w + 1;
    return (t[(y + h) * k + x + w] -
            t[y * k + x + w] -
            t[(y + h) * k + x] +
            t[y * k + x])
        .toSigned(32);
  }
}

/// [t] over every place of [p] within the given bounds.
(double, int, int) _over(_Sums p, Grey t, int x0, int x1, int y0, int y1) {
  final n = t.px.length, w = t.w, h = t.h, big = p.g.px, bw = p.g.w;
  final px = t.px;
  var st = 0, qt = 0;
  for (final v in px) {
    st += v;
    qt += v * v;
  }
  final dt = n * qt - st * st;
  // An even spot fits everywhere and says nothing.
  if (dt < 64 * n * n) return (-1, 0, 0);
  var best = -1.0, bx = 0, by = 0;
  for (var oy = math.max(0, y0); oy <= math.min(p.g.h - h, y1); oy++) {
    for (var ox = math.max(0, x0); ox <= math.min(bw - w, x1); ox++) {
      final s = p._of(p.s, ox, oy, w, h);
      final d = n * p._of(p.q, ox, oy, w, h) - s * s;
      if (d < 16 * n * n) continue;
      var m = 0, i = 0;
      for (var y = 0; y < h; y++) {
        var o = (oy + y) * bw + ox;
        for (final e = i + w; i < e; i++, o++) {
          m += big[o] * px[i];
        }
      }
      final c = (n * m - s * st) / math.sqrt(d.toDouble() * dt);
      if (c > best) {
        best = c;
        bx = ox;
        by = oy;
      }
    }
  }
  return (best, bx, by);
}

/// The crop [k] of the page's width across, no longer than the page.
Grey? _fit(Grey q, Grey page, double k) {
  final w = (page.w * k).round();
  var h = (q.h * w / q.w).round();
  if (w < 5 || h < 5 || w * h < 30 || h > page.h * 1.06) return null;
  final t = q.sized(w, h);
  if (h <= page.h) return t;
  h = page.h;
  return Grey(Uint8List.sublistView(t.px, 0, w * h), w, h);
}

/// Anywhere on the page, from its whole width down to a fifth.
Lain layAnywhere(Grey page, Grey q, {double step = 0.9}) {
  final p = _Sums(page);
  var best = _nowhere;
  for (var k = 1.0; k > 0.18; k *= step) {
    final t = _fit(q, page, k);
    if (t == null) continue;
    final (c, x, y) = _over(p, t, 0, page.w, 0, page.h);
    if (c > best.sure) {
      best = (sure: c, wide: k, x: x / page.w, y: y / page.w);
    }
  }
  return best;
}

/// In detail, about where it was found before.
Lain layAt(Grey page, Grey q, Lain at) {
  final p = _Sums(page);
  final r = (page.w / lookWide * 2).ceil();
  var best = _nowhere;
  for (final j in const [0.9, 0.925, 0.95, 0.975, 1.0, 1.025, 1.05, 1.08]) {
    final k = at.wide * j;
    if (k > 1.001) continue;
    final t = _fit(q, page, k);
    if (t == null) continue;
    // It grows and shrinks about its middle.
    final x = ((at.x + (at.wide - k) / 2) * page.w).round();
    final y = ((at.y + (at.wide - k) / 2 * q.h / q.w) * page.w).round();
    final (c, ox, oy) = _over(p, t, x - r, x + r, y - r, y + r);
    if (c > best.sure) {
      best = (sure: c, wide: k, x: ox / page.w, y: oy / page.w);
    }
  }
  return best;
}

/// The likeliest of [all], the best first: to be looked at in detail.
List<(String, Lain)> likelyPages(Grey q, Map<String, Grey> all) {
  final first = <(String, Lain)>[
    for (final e in all.entries)
      (
        e.key,
        layAnywhere(
          e.value.sized(
            _firstWide,
            math.max(4, (e.value.h * _firstWide / e.value.w).round()),
          ),
          q,
        ),
      ),
  ]..sort((a, b) => b.$2.sure.compareTo(a.$2.sure));
  return [for (final (id, at) in first.take(60)) (id, layAt(all[id]!, q, at))]
    ..sort((a, b) => b.$2.sure.compareTo(a.$2.sure));
}

/// How wide the page is to be for [layAt]: the crop about a hundred points
/// across, or the page itself no more than 480.
int wideFor(Lain at) => (110 / at.wide).round().clamp(160, 480);

/// From here on it is surely the page: other pages come up to 0,94 with a
/// small crop.
const surePage = 0.95;

/// Which of [sure] (the best first) are worth showing. A crop with other
/// words in it (a translation) fits its page by 0,73 and more, but then
/// stands clear of the rest.
int worthShowing(List<double> sure) {
  if (sure.isEmpty) return 0;
  final best = sure.first;
  if (best >= 0.9) {
    return sure.where((s) => s >= math.max(0.9, best - 0.04)).length;
  }
  final next = sure.length > 1 ? sure[1] : 0.0;
  return best >= 0.72 && best - next >= 0.06 ? 1 : 0;
}

/// [likelyPages] off the screen's thread, on three of them.
Future<List<(String, Lain)>> likelyPagesApart(
  Grey q,
  Map<String, Grey> all,
) async {
  final parts = [for (var i = 0; i < 3; i++) <String, Grey>{}];
  var i = 0;
  for (final e in all.entries) {
    parts[i++ % 3][e.key] = e.value;
  }
  return [
    for (final l in await Future.wait([
      for (final m in parts)
        if (m.isNotEmpty) _likely(q, m),
    ]))
      ...l,
  ]..sort((a, b) => b.$2.sure.compareTo(a.$2.sure));
}

Future<List<(String, Lain)>> _likely(Grey q, Map<String, Grey> m) =>
    Isolate.run(() => likelyPages(q, m));

/// [layAt] for a page just opened.
Future<Lain> layOpened(Pixels page, Grey q, Lain at) =>
    Isolate.run(() => layAt(pageLook(page, wide: wideFor(at)), q, at));
