import 'dart:math' as math;
import 'dart:typed_data';

/// Cutting a figure out of a picture by a rough outline, on the phone, with
/// no network: colours inside the outline are told from those around it
/// (two mixtures of Gaussians) and the border is laid along the strongest
/// edges (a minimum cut), a few rounds in turn, as GrabCut does.
///
/// Everything here is plain Dart on bytes, so it runs in an isolate.

/// A mask of [w]×[h], 0…255.
class CutMask {
  final int w, h;
  final Uint8List a;
  CutMask(this.w, this.h, [Uint8List? a]) : a = a ?? Uint8List(w * h);

  CutMask copy() => CutMask(w, h, Uint8List.fromList(a));

  bool get isEmpty => !a.any((v) => v > 127);

  /// The box of what is kept, as left, top, right, bottom (exclusive).
  (int, int, int, int)? get bounds {
    var l = w, t = h, r = 0, b = 0;
    for (var y = 0, i = 0; y < h; y++) {
      for (var x = 0; x < w; x++, i++) {
        if (a[i] > 8) {
          if (x < l) l = x;
          if (x >= r) r = x + 1;
          if (y < t) t = y;
          b = y + 1;
        }
      }
    }
    return r <= l ? null : (l, t, r, b);
  }
}

/// Fills a closed line of points (in the mask's pixels), even-odd.
void fillPolygon(CutMask m, List<(double, double)> p, [int value = 255]) {
  if (p.length < 3) return;
  final xs = <double>[];
  for (var y = 0; y < m.h; y++) {
    final cy = y + 0.5;
    xs.clear();
    for (var i = 0, j = p.length - 1; i < p.length; j = i++) {
      final (x1, y1) = p[i];
      final (x2, y2) = p[j];
      if ((y1 > cy) != (y2 > cy)) {
        xs.add(x1 + (cy - y1) / (y2 - y1) * (x2 - x1));
      }
    }
    xs.sort();
    for (var k = 0; k + 1 < xs.length; k += 2) {
      final a = math.max(0, (xs[k] - 0.5).ceil());
      final b = math.min(m.w - 1, (xs[k + 1] - 0.5).floor());
      for (var x = a; x <= b; x++) {
        m.a[y * m.w + x] = value;
      }
    }
  }
}

/// A round brush over the mask between two points; [soft] is how much of
/// the radius fades.
void strokeMask(
  CutMask m,
  double x1,
  double y1,
  double x2,
  double y2,
  double r, {
  required bool add,
  double soft = 0.25,
}) {
  final dx = x2 - x1, dy = y2 - y1, len2 = dx * dx + dy * dy;
  final l = math.max(0, (math.min(x1, x2) - r).floor());
  final t = math.max(0, (math.min(y1, y2) - r).floor());
  final rr = math.min(m.w - 1, (math.max(x1, x2) + r).ceil());
  final b = math.min(m.h - 1, (math.max(y1, y2) + r).ceil());
  final edge = math.max(1.0, r * soft);
  for (var y = t; y <= b; y++) {
    for (var x = l; x <= rr; x++) {
      final px = x + 0.5, py = y + 0.5;
      final k = len2 == 0
          ? 0.0
          : (((px - x1) * dx + (py - y1) * dy) / len2).clamp(0.0, 1.0);
      final ex = px - x1 - k * dx, ey = py - y1 - k * dy;
      final d = math.sqrt(ex * ex + ey * ey);
      if (d >= r) continue;
      final v = (255 * ((r - d) / edge).clamp(0.0, 1.0)).round();
      final i = y * m.w + x;
      if (add) {
        if (v > m.a[i]) m.a[i] = v;
      } else {
        if (255 - v < m.a[i]) m.a[i] = 255 - v;
      }
    }
  }
}

/// How far each pixel is from the nearest one with [m] > 127 being [inside]
/// (chamfer distance, good to a few per cent). With [edges] what is beyond
/// the picture counts as such too.
Float32List distanceTo(CutMask m, {required bool inside, bool edges = false}) {
  final w = m.w, h = m.h;
  final d = Float32List(w * h);
  for (var i = 0; i < d.length; i++) {
    final x = i % w, y = i ~/ w;
    d[i] = (m.a[i] > 127) == inside
        ? 0
        : edges && (x == 0 || y == 0 || x == w - 1 || y == h - 1)
        ? 1
        : 1e9;
  }
  void take(int i, int j, double c) {
    final v = d[j] + c;
    if (v < d[i]) d[i] = v;
  }

  const q = 1.4142;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      if (x > 0) take(i, i - 1, 1);
      if (y > 0) {
        take(i, i - w, 1);
        if (x > 0) take(i, i - w - 1, q);
        if (x < w - 1) take(i, i - w + 1, q);
      }
    }
  }
  for (var y = h - 1; y >= 0; y--) {
    for (var x = w - 1; x >= 0; x--) {
      final i = y * w + x;
      if (x < w - 1) take(i, i + 1, 1);
      if (y < h - 1) {
        take(i, i + w, 1);
        if (x < w - 1) take(i, i + w + 1, q);
        if (x > 0) take(i, i + w - 1, q);
      }
    }
  }
  return d;
}

/// A few Gaussians in RGB.
class _Mix {
  static const k = 6;
  final mean = Float64List(k * 3);
  final inv = Float64List(k * 9);

  /// −log of weight / sqrt(det): what the exponent is added to.
  final base = Float64List(k);
  final used = List.filled(k, false);

  void learn(Uint8List rgba, List<int> px) {
    used.fillRange(0, k, false);
    if (px.isEmpty) return;
    // Seeds far apart (k-means++ without chance: the farthest next).
    final c = Float64List(k * 3);
    final near = Float64List(px.length)..fillRange(0, px.length, 1e18);
    var at = px[px.length ~/ 2];
    for (var j = 0; j < k; j++) {
      for (var q = 0; q < 3; q++) {
        c[j * 3 + q] = rgba[at * 4 + q].toDouble();
      }
      var best = -1.0;
      for (var n = 0; n < px.length; n++) {
        final i = px[n] * 4;
        var d = 0.0;
        for (var q = 0; q < 3; q++) {
          final e = rgba[i + q] - c[j * 3 + q];
          d += e * e;
        }
        if (d < near[n]) near[n] = d;
        if (near[n] > best) {
          best = near[n];
          at = px[n];
        }
      }
    }
    final own = Uint8List(px.length);
    final sum = Float64List(k * 3);
    final cnt = Float64List(k);
    for (var round = 0; round < 8; round++) {
      sum.fillRange(0, sum.length, 0);
      cnt.fillRange(0, k, 0);
      for (var n = 0; n < px.length; n++) {
        final i = px[n] * 4;
        var best = 1e18, bj = 0;
        for (var j = 0; j < k; j++) {
          final a = rgba[i] - c[j * 3];
          final b = rgba[i + 1] - c[j * 3 + 1];
          final e = rgba[i + 2] - c[j * 3 + 2];
          final d = a * a + b * b + e * e;
          if (d < best) {
            best = d;
            bj = j;
          }
        }
        own[n] = bj;
        cnt[bj]++;
        sum[bj * 3] += rgba[i];
        sum[bj * 3 + 1] += rgba[i + 1];
        sum[bj * 3 + 2] += rgba[i + 2];
      }
      for (var j = 0; j < k; j++) {
        if (cnt[j] == 0) continue;
        for (var q = 0; q < 3; q++) {
          c[j * 3 + q] = sum[j * 3 + q] / cnt[j];
        }
      }
    }
    final cov = Float64List(k * 9);
    for (var n = 0; n < px.length; n++) {
      final i = px[n] * 4, j = own[n];
      for (var p = 0; p < 3; p++) {
        final a = rgba[i + p] - c[j * 3 + p];
        for (var q = p; q < 3; q++) {
          cov[j * 9 + p * 3 + q] += a * (rgba[i + q] - c[j * 3 + q]);
        }
      }
    }
    for (var j = 0; j < k; j++) {
      if (cnt[j] < 4) continue;
      double v(int p, int q) =>
          cov[j * 9 + math.min(p, q) * 3 + math.max(p, q)] / cnt[j] +
          (p == q ? 12.0 : 0.0);
      final a = v(0, 0), b = v(0, 1), e = v(0, 2);
      final f = v(1, 1), g = v(1, 2), h = v(2, 2);
      final det =
          a * (f * h - g * g) - b * (b * h - g * e) + e * (b * g - f * e);
      if (det <= 0) continue;
      final o = j * 9;
      inv[o] = (f * h - g * g) / det;
      inv[o + 1] = inv[o + 3] = (e * g - b * h) / det;
      inv[o + 2] = inv[o + 6] = (b * g - e * f) / det;
      inv[o + 4] = (a * h - e * e) / det;
      inv[o + 5] = inv[o + 7] = (b * e - a * g) / det;
      inv[o + 8] = (a * f - b * b) / det;
      base[j] = -math.log(cnt[j] / px.length) + 0.5 * math.log(det);
      for (var q = 0; q < 3; q++) {
        mean[j * 3 + q] = c[j * 3 + q];
      }
      used[j] = true;
    }
  }

  /// How unlikely the colour is, −log.
  double cost(int r, int g, int b) {
    var best = 1e9;
    for (var j = 0; j < k; j++) {
      if (!used[j]) continue;
      final x = r - mean[j * 3],
          y = g - mean[j * 3 + 1],
          z = b - mean[j * 3 + 2];
      final o = j * 9;
      final e =
          base[j] +
          0.5 *
              (x * (x * inv[o] + 2 * y * inv[o + 1] + 2 * z * inv[o + 2]) +
                  y * (y * inv[o + 4] + 2 * z * inv[o + 5]) +
                  z * z * inv[o + 8]);
      if (e < best) best = e;
    }
    return best;
  }
}

/// Minimum cut of a grid of pixels, each tied to its eight neighbours
/// (Boykov–Kolmogorov: two trees grown towards each other, kept between
/// rounds).
class _GridCut {
  final int w, h;
  final Float64List cap; // 8 per pixel
  final Float64List tr; // > 0: from the source, < 0: to the sink
  late final List<int> off;
  static const _dx = [1, -1, 0, 0, 1, -1, -1, 1];
  static const _dy = [0, 0, 1, -1, 1, -1, 1, -1];

  _GridCut(this.w, this.h)
    : cap = Float64List(w * h * 8),
      tr = Float64List(w * h) {
    off = [for (var d = 0; d < 8; d++) _dy[d] * w + _dx[d]];
  }

  static const _none = -1, _terminal = -2, _orphan = -3;

  /// 1 source side, 0 the other.
  Uint8List run() {
    final n = w * h;
    final tree = Int8List(n); // 1 source, -1 sink, 0 free
    final parent = Int32List(n)..fillRange(0, n, _none);
    final dist = Int32List(n), ts = Int32List(n);
    final inQueue = Uint8List(n);
    // A ring of active pixels: none is in it twice.
    final queue = Int32List(n + 1);
    var qh = 0, qt = 0, time = 0;
    void push(int i) {
      if (inQueue[i] == 1) return;
      inQueue[i] = 1;
      queue[qt] = i;
      qt = qt == n ? 0 : qt + 1;
    }

    bool has(int i, int d) {
      final x = i % w + _dx[d], y = i ~/ w + _dy[d];
      return x >= 0 && y >= 0 && x < w && y < h;
    }

    for (var i = 0; i < n; i++) {
      if (tr[i] == 0) continue;
      tree[i] = tr[i] > 0 ? 1 : -1;
      parent[i] = _terminal;
      dist[i] = 1;
      push(i);
    }
    final orphans = <int>[];
    while (true) {
      // Grow until the trees touch.
      var a = -1, link = -1, b = -1;
      while (qh != qt && link < 0) {
        final p = queue[qh];
        if (tree[p] == 0) {
          inQueue[p] = 0;
          qh = qh == n ? 0 : qh + 1;
          continue;
        }
        for (var d = 0; d < 8; d++) {
          if (!has(p, d)) continue;
          final q = p + off[d];
          final c = tree[p] == 1 ? cap[p * 8 + d] : cap[q * 8 + (d ^ 1)];
          if (c <= 1e-9) continue;
          if (tree[q] == 0) {
            tree[q] = tree[p];
            parent[q] = d ^ 1;
            dist[q] = dist[p] + 1;
            ts[q] = ts[p];
            push(q);
          } else if (tree[q] != tree[p]) {
            a = tree[p] == 1 ? p : q;
            b = tree[p] == 1 ? q : p;
            link = tree[p] == 1 ? d : d ^ 1;
            break;
          } else if (ts[q] <= ts[p] && dist[q] > dist[p] + 1) {
            parent[q] = d ^ 1;
            ts[q] = ts[p];
            dist[q] = dist[p] + 1;
          }
        }
        if (link < 0) {
          inQueue[p] = 0;
          qh = qh == n ? 0 : qh + 1;
        }
      }
      if (link < 0) break;
      time++;
      // The narrowest place of the path found.
      var f = cap[a * 8 + link];
      var i = a;
      while (parent[i] != _terminal) {
        final d = parent[i], up = i + off[d];
        f = math.min(f, cap[up * 8 + (d ^ 1)]);
        i = up;
      }
      f = math.min(f, tr[i]);
      i = b;
      while (parent[i] != _terminal) {
        final d = parent[i];
        f = math.min(f, cap[i * 8 + d]);
        i = i + off[d];
      }
      f = math.min(f, -tr[i]);
      // Send that much through.
      cap[a * 8 + link] -= f;
      cap[b * 8 + (link ^ 1)] += f;
      i = a;
      while (parent[i] != _terminal) {
        final d = parent[i], up = i + off[d];
        cap[up * 8 + (d ^ 1)] -= f;
        cap[i * 8 + d] += f;
        if (cap[up * 8 + (d ^ 1)] <= 1e-9) {
          parent[i] = _orphan;
          orphans.add(i);
        }
        i = up;
      }
      tr[i] -= f;
      if (tr[i] <= 1e-9) {
        tr[i] = 0;
        parent[i] = _orphan;
        orphans.add(i);
      }
      i = b;
      while (parent[i] != _terminal) {
        final d = parent[i], up = i + off[d];
        cap[i * 8 + d] -= f;
        cap[up * 8 + (d ^ 1)] += f;
        if (cap[i * 8 + d] <= 1e-9) {
          parent[i] = _orphan;
          orphans.add(i);
        }
        i = up;
      }
      tr[i] += f;
      if (tr[i] >= -1e-9) {
        tr[i] = 0;
        parent[i] = _orphan;
        orphans.add(i);
      }
      // Find the cut-off branches another parent.
      for (var o = 0; o < orphans.length; o++) {
        final p = orphans[o];
        final t = tree[p];
        var best = 1 << 30, bd = -1;
        for (var d = 0; d < 8; d++) {
          if (!has(p, d)) continue;
          final q = p + off[d];
          if (tree[q] != t) continue;
          final c = t == 1 ? cap[q * 8 + (d ^ 1)] : cap[p * 8 + d];
          if (c <= 1e-9) continue;
          // Is q still tied to its end?
          var j = q, len = 0;
          var ok = false;
          while (true) {
            if (ts[j] == time) {
              len += dist[j];
              ok = true;
              break;
            }
            final u = parent[j];
            len++;
            if (u == _terminal) {
              ts[j] = time;
              dist[j] = 1;
              ok = true;
              break;
            }
            if (u < 0) break;
            j += off[u];
          }
          if (!ok) continue;
          if (len < best) {
            best = len;
            bd = d;
          }
          j = q;
          while (ts[j] != time) {
            ts[j] = time;
            dist[j] = len--;
            j += off[parent[j]];
          }
        }
        if (bd >= 0) {
          parent[p] = bd;
          ts[p] = time;
          dist[p] = best + 1;
          continue;
        }
        for (var d = 0; d < 8; d++) {
          if (!has(p, d)) continue;
          final q = p + off[d];
          if (tree[q] != t) continue;
          final c = t == 1 ? cap[q * 8 + (d ^ 1)] : cap[p * 8 + d];
          if (c > 1e-9) push(q);
          if (parent[q] >= 0 && q + off[parent[q]] == p) {
            parent[q] = _orphan;
            orphans.add(q);
          }
        }
        tree[p] = 0;
        parent[p] = _none;
      }
      orphans.clear();
    }
    return Uint8List.fromList([for (final t in tree) t == 1 ? 1 : 0]);
  }
}

/// The figure the user drew [rough] around, on a picture [rgba] of the
/// mask's size (at most ~400 px: [smartCut] scales).
CutMask grabCut(Uint8List rgba, CutMask rough, {int rounds = 4}) {
  final w = rough.w, h = rough.h, n = w * h;
  final toOut = distanceTo(rough, inside: false);
  final toIn = distanceTo(rough, inside: true);
  var area = 0;
  for (final v in rough.a) {
    if (v > 127) area++;
  }
  if (area < 16 || area > n - 16) return rough.copy();
  final size = math.sqrt(area);
  // A finger is not exact: the border may be found a little outside too.
  final slack = math.max(2.0, size * 0.05);
  final hardOut = Uint8List(n);
  for (var i = 0; i < n; i++) {
    if (toIn[i] > slack) hardOut[i] = 1;
  }
  final fg = Uint8List(n);
  for (var i = 0; i < n; i++) {
    fg[i] = rough.a[i] > 127 ? 1 : 0;
  }
  // Colours that are common right outside the outline and rare deep inside
  // are not the figure's: the first guess of it is made without them.
  final inHist = Float64List(4096), outHist = Float64List(4096);
  var ins = 0.0, outs = 0.0;
  int bin(int i) =>
      (rgba[i * 4] >> 4) << 8 |
      (rgba[i * 4 + 1] >> 4) << 4 |
      rgba[i * 4 + 2] >> 4;
  for (var i = 0; i < n; i++) {
    if (toOut[i] > size * 0.12) {
      inHist[bin(i)]++;
      ins++;
    } else if (fg[i] == 0 && toIn[i] < size * 0.5) {
      outHist[bin(i)]++;
      outs++;
    }
  }
  if (ins > 0 && outs > 0) {
    var left = 0;
    final keep = Uint8List(n);
    for (var i = 0; i < n; i++) {
      if (fg[i] == 0) continue;
      final b = bin(i);
      final deep = (toOut[i] / (size * 0.3)).clamp(0.0, 1.0);
      if (outHist[b] / outs > (inHist[b] / ins) * (1.2 + 3 * deep)) continue;
      keep[i] = 1;
      left++;
    }
    if (left > area * 0.15) fg.setAll(0, keep);
  }

  var diff = 0.0, pairs = 0;
  double gap(int i, int j) {
    final a = rgba[i * 4] - rgba[j * 4];
    final b = rgba[i * 4 + 1] - rgba[j * 4 + 1];
    final c = rgba[i * 4 + 2] - rgba[j * 4 + 2];
    return (a * a + b * b + c * c).toDouble();
  }

  for (var y = 0; y < h - 1; y++) {
    for (var x = 0; x < w - 1; x++) {
      final i = y * w + x;
      diff += gap(i, i + 1) + gap(i, i + w);
      pairs += 2;
    }
  }
  final beta = diff <= 0 ? 0.0 : pairs / (2 * diff);
  const gamma = 40.0;
  final inside = _Mix(), outside = _Mix();
  for (var round = 0; round < rounds; round++) {
    final a = <int>[], b = <int>[];
    for (var i = 0; i < n; i++) {
      if (fg[i] == 1) {
        a.add(i);
      } else if (toIn[i] < size * 0.8) {
        b.add(i);
      }
    }
    if (a.length < 20 || b.length < 20) break;
    inside.learn(rgba, a);
    outside.learn(rgba, b);
    final g = _GridCut(w, h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = y * w + x;
        if (hardOut[i] == 1) {
          g.tr[i] = -1e6;
        } else {
          final r = rgba[i * 4], gg = rgba[i * 4 + 1], bb = rgba[i * 4 + 2];
          // Deep inside the outline is rather the figure, outside is not.
          final prior = toIn[i] > 0
              ? -2.0
              : 3.0 * (toOut[i] / (size * 0.25)).clamp(0.0, 1.0);
          g.tr[i] =
              (outside.cost(r, gg, bb) - inside.cost(r, gg, bb)).clamp(
                -30.0,
                30.0,
              ) +
              prior;
        }
        void tie(int d, int j, double k) {
          final c = gamma * k * math.exp(-beta * gap(i, j));
          g.cap[i * 8 + d] = c;
          g.cap[j * 8 + (d ^ 1)] = c;
        }

        if (x < w - 1) tie(0, i + 1, 1);
        if (y < h - 1) {
          tie(2, i + w, 1);
          if (x < w - 1) tie(4, i + w + 1, 0.707);
          if (x > 0) tie(6, i + w - 1, 0.707);
        }
      }
    }
    final now = g.run();
    var changed = 0;
    for (var i = 0; i < n; i++) {
      if (now[i] != fg[i]) changed++;
    }
    fg.setAll(0, now);
    if (changed < n * 0.0005) break;
  }
  final r = CutMask(w, h);
  for (var i = 0; i < n; i++) {
    r.a[i] = fg[i] == 1 ? 255 : 0;
  }
  _tidy(r, area);
  // Nothing sensible found: the outline itself is better than a scrap.
  var got = 0;
  for (final v in r.a) {
    if (v > 127) got++;
  }
  return got < area * 0.08 ? rough.copy() : r;
}

/// [_tidy] of a mask of any making.
void dropCrumbs(CutMask m) => _tidy(m, m.a.where((v) => v > 127).length);

/// Drops crumbs and fills pinholes.
void _tidy(CutMask m, int area) {
  final n = m.w * m.h;
  final seen = Uint8List(n);
  final stack = <int>[], part = <int>[];
  final parts = <(int, List<int>)>[];
  for (var s = 0; s < n; s++) {
    if (seen[s] == 1) continue;
    final on = m.a[s] > 127;
    stack.add(s);
    seen[s] = 1;
    part.clear();
    var edge = false;
    while (stack.isNotEmpty) {
      final i = stack.removeLast();
      part.add(i);
      final x = i % m.w, y = i ~/ m.w;
      if (x == 0 || y == 0 || x == m.w - 1 || y == m.h - 1) edge = true;
      void go(int j) {
        if (seen[j] == 0 && (m.a[j] > 127) == on) {
          seen[j] = 1;
          stack.add(j);
        }
      }

      if (x > 0) go(i - 1);
      if (x < m.w - 1) go(i + 1);
      if (y > 0) go(i - m.w);
      if (y < m.h - 1) go(i + m.w);
    }
    if (on) {
      parts.add((part.length, List.of(part)));
    } else if (!edge && part.length < area * 0.004) {
      for (final i in part) {
        m.a[i] = 255;
      }
    }
  }
  if (parts.isEmpty) return;
  final big = parts.map((p) => p.$1).reduce(math.max);
  for (final (len, list) in parts) {
    if (len < big * 0.04) {
      for (final i in list) {
        m.a[i] = 0;
      }
    }
  }
}

/// Halves and averages down to [w]×[h].
Uint8List shrinkRgba(Uint8List src, int sw, int sh, int w, int h) {
  final out = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    final y0 = y * sh ~/ h, y1 = math.max(y0 + 1, (y + 1) * sh ~/ h);
    for (var x = 0; x < w; x++) {
      final x0 = x * sw ~/ w, x1 = math.max(x0 + 1, (x + 1) * sw ~/ w);
      var r = 0, g = 0, b = 0, a = 0, c = 0;
      for (var yy = y0; yy < y1; yy++) {
        var i = (yy * sw + x0) * 4;
        for (var xx = x0; xx < x1; xx++, i += 4) {
          r += src[i];
          g += src[i + 1];
          b += src[i + 2];
          a += src[i + 3];
          c++;
        }
      }
      final o = (y * w + x) * 4;
      out[o] = r ~/ c;
      out[o + 1] = g ~/ c;
      out[o + 2] = b ~/ c;
      out[o + 3] = a ~/ c;
    }
  }
  return out;
}

/// [m] at [w]×[h], smooth between its pixels.
CutMask scaleMask(CutMask m, int w, int h) {
  if (m.w == w && m.h == h) return m.copy();
  final r = CutMask(w, h);
  for (var y = 0; y < h; y++) {
    final fy = ((y + 0.5) * m.h / h - 0.5).clamp(0.0, m.h - 1.0);
    final y0 = fy.floor(), y1 = math.min(y0 + 1, m.h - 1);
    final ky = fy - y0;
    for (var x = 0; x < w; x++) {
      final fx = ((x + 0.5) * m.w / w - 0.5).clamp(0.0, m.w - 1.0);
      final x0 = fx.floor(), x1 = math.min(x0 + 1, m.w - 1);
      final kx = fx - x0;
      final top = m.a[y0 * m.w + x0] * (1 - kx) + m.a[y0 * m.w + x1] * kx;
      final bot = m.a[y1 * m.w + x0] * (1 - kx) + m.a[y1 * m.w + x1] * kx;
      r.a[y * w + x] = (top * (1 - ky) + bot * ky).round();
    }
  }
  return r;
}

/// Lays the border of [m] along the lines of the picture of the same size
/// (a guided filter: the mask follows the brightness near its edge).
CutMask refineEdge(Uint8List rgba, CutMask m, int radius) {
  final w = m.w, h = m.h, n = w * h;
  final p = Float32List(n), g = Float32List(n);
  for (var i = 0; i < n; i++) {
    p[i] = m.a[i] / 255;
    g[i] =
        (0.299 * rgba[i * 4] +
            0.587 * rgba[i * 4 + 1] +
            0.114 * rgba[i * 4 + 2]) /
        255;
  }
  Float32List mul(Float32List a, Float32List b) {
    final r = Float32List(n);
    for (var i = 0; i < n; i++) {
      r[i] = a[i] * b[i];
    }
    return r;
  }

  final mg = boxBlur(g, w, h, radius), mp = boxBlur(p, w, h, radius);
  final gp = boxBlur(mul(g, p), w, h, radius);
  final gg = boxBlur(mul(g, g), w, h, radius);
  final a = Float32List(n), b = Float32List(n);
  for (var i = 0; i < n; i++) {
    a[i] = (gp[i] - mg[i] * mp[i]) / (gg[i] - mg[i] * mg[i] + 1e-4);
    b[i] = mp[i] - a[i] * mg[i];
  }
  final ma = boxBlur(a, w, h, radius), mb = boxBlur(b, w, h, radius);
  final r = CutMask(w, h);
  for (var i = 0; i < n; i++) {
    final q = ma[i] * g[i] + mb[i];
    // Crisper: anime is drawn with hard lines.
    final v = ((q - 0.5) * 2.6 + 0.5).clamp(0.0, 1.0);
    r.a[i] = (v * 255).round();
  }
  return r;
}

/// Mean over a square window of [r], in time that does not depend on it.
Float32List boxBlur(Float32List src, int w, int h, int r) {
  final tmp = Float32List(src.length), out = Float32List(src.length);
  for (var y = 0; y < h; y++) {
    var s = 0.0;
    var c = 0;
    for (var x = 0; x <= math.min(r, w - 1); x++) {
      s += src[y * w + x];
      c++;
    }
    for (var x = 0; x < w; x++) {
      tmp[y * w + x] = s / c;
      if (x + r + 1 < w) {
        s += src[y * w + x + r + 1];
        c++;
      }
      if (x - r >= 0) {
        s -= src[y * w + x - r];
        c--;
      }
    }
  }
  for (var x = 0; x < w; x++) {
    var s = 0.0;
    var c = 0;
    for (var y = 0; y <= math.min(r, h - 1); y++) {
      s += tmp[y * w + x];
      c++;
    }
    for (var y = 0; y < h; y++) {
      out[y * w + x] = s / c;
      if (y + r + 1 < h) {
        s += tmp[(y + r + 1) * w + x];
        c++;
      }
      if (y - r >= 0) {
        s -= tmp[(y - r) * w + x];
        c--;
      }
    }
  }
  return out;
}

/// «Умный контур»: the figure inside the line [outline] (0…1 of the
/// picture's sides), as a mask of the picture's own size.
CutMask smartCut(
  Uint8List rgba,
  int w,
  int h,
  List<(double, double)> outline, {
  int work = 320,
}) {
  final k = math.min(1.0, work / math.max(w, h));
  final sw = math.max(8, (w * k).round()), sh = math.max(8, (h * k).round());
  final small = shrinkRgba(rgba, w, h, sw, sh);
  final rough = CutMask(sw, sh);
  fillPolygon(rough, [for (final (x, y) in outline) (x * sw, y * sh)]);
  final cut = grabCut(small, rough);
  final big = scaleMask(cut, w, h);
  return refineEdge(rgba, big, math.max(1, (0.9 / k).round()));
}
