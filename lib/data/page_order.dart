/// In what order the phrases of a comic page are said: the frames first, as
/// the comic is read, and the bubbles inside each of them.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'photo_look.dart';

/// How a comic is read: a manga from the right, a comic from the left, a
/// strip from the top down.
enum ReadWay { right, left, down }

/// Frames of [p] in the order they are read, in shares of its width. Found
/// by the empty lanes between them; a page without lanes is one frame.
List<Box> framesOf(Pixels p, ReadWay way) {
  final whole = Box(0, 0, 1, p.h / p.w);
  if (way == ReadWay.down) return [whole];
  // Small is enough, and specks do not close a lane.
  final w = math.min(240, p.w), h = math.max(1, (p.h * w / p.w).round());
  final g = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final y0 = y * p.h ~/ h, y1 = math.max(y0 + 1, (y + 1) * p.h ~/ h);
    for (var x = 0; x < w; x++) {
      final x0 = x * p.w ~/ w, x1 = math.max(x0 + 1, (x + 1) * p.w ~/ w);
      var s = 0, n = 0;
      for (var b = y0; b < y1; b++) {
        for (var a = x0; a < x1; a++) {
          final o = (b * p.w + a) * 4;
          s += p.rgba[o] * 3 + p.rgba[o + 1] * 6 + p.rgba[o + 2];
          n += 10;
        }
      }
      g[y * w + x] = s ~/ n;
    }
  }
  final out = <Box>[];
  void cut(int l, int t, int r, int b, int deep) {
    /// Lanes across: runs of rows (or columns) of one light or dark colour,
    /// those at the edges left out.
    List<(int, int)> lanes(bool rows) {
      final from = rows ? t : l, to = rows ? b : r;
      final a0 = rows ? l : t, a1 = rows ? r : b;
      bool empty(int i) {
        var light = 0, dark = 0;
        for (var j = a0; j < a1; j++) {
          final v = g[rows ? i * w + j : j * w + i];
          if (v > 232) light++;
          if (v < 24) dark++;
        }
        return math.max(light, dark) >= (a1 - a0) * 0.985;
      }

      final got = <(int, int)>[];
      int? since;
      for (var i = from; i <= to; i++) {
        final e = i < to && empty(i);
        if (e) since ??= i;
        if (!e && since != null) {
          if (since > from && i < to && i - since >= 2) got.add((since, i));
          since = null;
        }
      }
      return got;
    }

    /// Pieces between lanes that are large enough to be frames.
    List<(int, int)> pieces(bool rows) {
      final from = rows ? t : l, to = rows ? b : r;
      final least = (rows ? h : w) * 0.07;
      final out = <(int, int)>[];
      var at = from;
      for (final (s, e) in [...lanes(rows), (to, to)]) {
        if (s - at < least && out.isNotEmpty) {
          // A strip of a caption is of the frame before it.
          out.last = (out.last.$1, s);
        } else {
          out.add((at, s));
        }
        at = e;
      }
      if (out.length > 1 && out.first.$2 - out.first.$1 < least) {
        final first = out.removeAt(0);
        out.first = (first.$1, out.first.$2);
      }
      return out;
    }

    if (deep < 6) {
      final rows = pieces(true);
      if (rows.length > 1) {
        for (final (a, z) in rows) {
          cut(l, a, r, z, deep + 1);
        }
        return;
      }
      final cols = pieces(false);
      if (cols.length > 1) {
        for (final (a, z)
            in way == ReadWay.right ? cols.reversed.toList() : cols) {
          cut(a, t, z, b, deep + 1);
        }
        return;
      }
    }
    out.add(Box(l / w, t / w, r / w, b / w));
  }

  cut(0, 0, w, h, 0);
  return out;
}

double _shared(Box a, Box b) =>
    math.max(0, math.min(a.r, b.r) - math.max(a.l, b.l)) *
    math.max(0, math.min(a.b, b.b) - math.max(a.t, b.t));

/// The order of phrases standing at [at], as numbers of theirs: by [frames],
/// and inside a frame as the page is read.
List<int> phraseOrder(List<Box> at, List<Box> frames, ReadWay way) {
  final by = <int, List<int>>{};
  for (final (i, b) in at.indexed) {
    var best = 0, most = -1.0;
    for (final (k, f) in frames.indexed) {
      final s = _shared(b, f);
      if (s > most) (best, most) = (k, s);
    }
    (by[best] ??= []).add(i);
  }
  return [
    for (final k in by.keys.toList()..sort()) ..._inside(at, by[k]!, way),
  ];
}

/// Side by side (sharing much of their height) — by the way of reading;
/// else the upper one first.
List<int> _inside(List<Box> at, List<int> l, ReadWay way) {
  bool before(int i, int j) {
    final a = at[i], b = at[j];
    final both = math.min(a.b, b.b) - math.max(a.t, b.t);
    final beside =
        both > 0.45 * math.min(a.h, b.h) &&
        math.min(a.r, b.r) - math.max(a.l, b.l) < 0.35 * math.min(a.w, b.w);
    if (!beside) return a.t + a.h / 4 < b.t + b.h / 4;
    return way == ReadWay.right ? a.r > b.r : a.l < b.l;
  }

  final left = [...l]..sort((i, j) => at[i].t.compareTo(at[j].t));
  final out = <int>[];
  while (left.isNotEmpty) {
    // The one nothing else stands before; in a ring, the uppermost.
    final next = left.firstWhere(
      (i) => left.every((j) => j == i || !before(j, i)),
      orElse: () => left.first,
    );
    left.remove(next);
    out.add(next);
  }
  return out;
}
