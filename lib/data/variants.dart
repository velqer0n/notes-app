/// Variants of one drawing: which pictures are the same frame with a detail
/// changed, and where the change is. By the lines of the drawing: light,
/// colours and a small shift of the frame do not matter.
library;

import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../core/avif.dart';

/// A picture made small, grey, without the even bars around it.
class FrameLook {
  final int w, h;
  final Uint8List grey;

  /// How much of each colour is in it.
  final Float32List colours;

  /// Where the drawing itself is, 0…1 of the whole picture.
  final double left, top, right, bottom;
  FrameLook._(
    this.w,
    this.h,
    this.grey,
    this.colours,
    this.left,
    this.top,
    this.right,
    this.bottom,
  );

  static const side = 144;

  /// How many times finer the whole must be looked at so that bars around
  /// the drawing cost nothing. In steps: variants come out the same.
  double get finer {
    final part =
        math.max(w, h) / math.max(w / (right - left), h / (bottom - top));
    return part > 0.75
        ? 1
        : part > 0.5
        ? 1.5
        : 2.5;
  }

  /// How big it was with the bars.
  (int, int) get _whole =>
      ((w / (right - left)).round(), (h / (bottom - top)).round());

  static Future<FrameLook?> of(Uint8List bytes) async {
    final p = await smallPixels(bytes, side);
    return p == null ? null : FrameLook.from(p.rgba, p.w, p.h);
  }

  factory FrameLook.from(Uint8List p, int w, int h) {
    final (l, t, r, b) = _drawing(p, w, h);
    final nw = r - l, nh = b - t;
    final grey = Uint8List(nw * nh);
    final colours = Float32List(12 * 4 * 4);
    for (var y = 0; y < nh; y++) {
      for (var x = 0; x < nw; x++) {
        final i = ((y + t) * w + x + l) * 4;
        grey[y * nw + x] = _grey(p, i).round();
        colours[_colour(p[i], p[i + 1], p[i + 2])] += 1;
      }
    }
    for (var i = 0; i < colours.length; i++) {
      colours[i] = math.sqrt(colours[i] / (nw * nh));
    }
    return FrameLook._(nw, nh, grey, colours, l / w, t / h, r / w, b / h);
  }

  late final _Lines _own = _linesOf(this, 1);
  final _scaled = <int, _Lines>{};

  /// The lines, as many times bigger as step [k] of [_steps] says.
  _Lines _at(int k) => _scaled[k] ??= _linesOf(this, _scale(k));

  /// The bigger ones are kept only while a picture is being compared.
  void forget() => _scaled.clear();
}

double _grey(Uint8List p, int i) => (p[i] * 3 + p[i + 1] * 6 + p[i + 2]) / 10;

int _colour(int r, int g, int b) {
  final most = math.max(r, math.max(g, b)), least = math.min(r, math.min(g, b));
  final d = most - least;
  var hue = 0.0;
  if (d > 0) {
    hue = most == r
        ? (g - b) / d % 6
        : most == g
        ? (b - r) / d + 2
        : (r - g) / d + 4;
  }
  final sat = most == 0 ? 0 : d * 255 ~/ most;
  return (hue * 2).floor().clamp(0, 11) * 16 + sat ~/ 64 * 4 + most ~/ 64;
}

/// The picture without bars of one colour: a screenshot is as good as the
/// file itself.
(int, int, int, int) _drawing(Uint8List p, int w, int h) {
  bool even(int from, int step, int n) {
    for (var c = 0; c < 3; c++) {
      var lo = 255, hi = 0;
      for (var i = 0; i < n; i++) {
        final v = p[(from + i * step) * 4 + c];
        if (v < lo) lo = v;
        if (v > hi) hi = v;
      }
      if (hi - lo > 14) return false;
    }
    return true;
  }

  var t = 0, b = h, l = 0, r = w;
  while (t < h && even(t * w, 1, w)) {
    t++;
  }
  while (b > t && even((b - 1) * w, 1, w)) {
    b--;
  }
  while (l < w && even(l, w, h)) {
    l++;
  }
  while (r > l && even(r - 1, w, h)) {
    r--;
  }
  // Next to nothing would be left: such is the drawing.
  return b - t < h / 5 || r - l < w / 5 ? (0, 0, w, h) : (l, t, r, b);
}

class _Lines {
  final int w, h;
  final Float32List v;
  const _Lines(this.w, this.h, this.v);
}

/// Longer side of what is laid one over the other.
const _side = 40;
const _steps = 7;
double _scale(int k) => 1 + k * 0.035;

_Lines _linesOf(FrameLook l, double scale) {
  final k = _side * scale / math.max(l.w, l.h);
  final w = math.max(4, (l.w * k).round()), h = math.max(4, (l.h * k).round());
  final small = Float32List(w * h);
  // Mean over what falls into each point.
  for (var y = 0; y < h; y++) {
    final y0 = y * l.h ~/ h, y1 = math.max(y0 + 1, (y + 1) * l.h ~/ h);
    for (var x = 0; x < w; x++) {
      final x0 = x * l.w ~/ w, x1 = math.max(x0 + 1, (x + 1) * l.w ~/ w);
      var s = 0.0;
      for (var yy = y0; yy < y1; yy++) {
        for (var xx = x0; xx < x1; xx++) {
          s += l.grey[yy * l.w + xx];
        }
      }
      small[y * w + x] = s / ((y1 - y0) * (x1 - x0));
    }
  }
  return _Lines(w, h, _edges(small, w, h));
}

Float32List _edges(Float32List g, int w, int h) {
  final out = Float32List(w * h);
  for (var y = 1; y < h - 1; y++) {
    for (var x = 1; x < w - 1; x++) {
      final i = y * w + x;
      final dx =
          g[i + 1 - w] -
          g[i - 1 - w] +
          2 * (g[i + 1] - g[i - 1]) +
          g[i + 1 + w] -
          g[i - 1 + w];
      final dy =
          g[i + w - 1] -
          g[i - w - 1] +
          2 * (g[i + w] - g[i - w]) +
          g[i + w + 1] -
          g[i - w + 1];
      out[i] = math.min(200, math.sqrt(dx * dx + dy * dy));
    }
  }
  return out;
}

/// −1…1 for [b] laid over [a] at ([dx], [dy]).
double _laid(_Lines a, _Lines b, int dx, int dy) {
  final x0 = math.max(0, dx), y0 = math.max(0, dy);
  final x1 = math.min(a.w, dx + b.w), y1 = math.min(a.h, dy + b.h);
  final n = (x1 - x0) * (y1 - y0);
  if (x1 <= x0 || y1 <= y0 || n < 0.7 * math.min(a.v.length, b.v.length)) {
    return -1;
  }
  var sa = 0.0, sb = 0.0, saa = 0.0, sbb = 0.0, sab = 0.0;
  for (var y = y0; y < y1; y++) {
    var i = y * a.w + x0, j = (y - dy) * b.w + x0 - dx;
    for (var x = x0; x < x1; x++, i++, j++) {
      final p = a.v[i], q = b.v[j];
      sa += p;
      sb += q;
      saa += p * p;
      sbb += q * q;
      sab += p * q;
    }
  }
  final va = saa - sa * sa / n, vb = sbb - sb * sb / n;
  // Next to nothing is drawn: it tells nothing.
  if (va < n * 9 || vb < n * 9) return 0;
  return (sab - sa * sb / n) / math.sqrt(va * vb);
}

/// How well two pictures lie one over the other, and how: a point x of the
/// first is `x * scale + dx` of the second (in parts of the first's longer
/// side, both without bars).
typedef Laid = ({double score, double scale, double dx, double dy});

/// As they are, not moved.
double alikeInPlace(FrameLook a, FrameLook b) {
  final p = a._own, q = b._own;
  if ((p.w - q.w).abs() > 2 || (p.h - q.h).abs() > 2) return -1;
  var best = _laid(p, q, 0, 0);
  // Bars cut off a point sooner or later in a smaller copy.
  if (best > 0.55 && best < 0.95) {
    for (var dy = -1; dy <= 1; dy++) {
      for (var dx = -1; dx <= 1; dx++) {
        best = math.max(best, _laid(p, q, dx, dy));
      }
    }
  }
  return best;
}

/// The best way to lay them, one being up to a quarter bigger and moved.
Laid layOver(FrameLook a, FrameLook b) {
  var best = (score: -1.0, k: 0, dx: 0, dy: 0);
  void at(int k, int dx, int dy) {
    final p = k < 0 ? a._at(-k) : a._own, q = k > 0 ? b._at(k) : b._own;
    final s = k < 0 ? _laid(q, p, dx, dy) : _laid(p, q, dx, dy);
    if (s > best.score) best = (score: s, k: k, dx: dx, dy: dy);
  }

  // Every other place first, then all around the best of them.
  const far = _side ~/ 6;
  for (var k = -_steps; k <= _steps; k++) {
    for (var dy = -far - k.abs(); dy <= far; dy += 2) {
      for (var dx = -far - k.abs(); dx <= far; dx += 2) {
        at(k, dx, dy);
      }
    }
  }
  for (var turn = 0; turn < 3; turn++) {
    final was = best;
    for (var k = -1; k <= 1; k++) {
      if ((was.k + k).abs() > _steps) continue;
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          at(was.k + k, was.dx + dx, was.dy + dy);
        }
      }
    }
    if (best == was) break;
  }
  final k = _scale(best.k.abs());
  return best.k < 0
      // The first was the bigger one and lay over the second.
      ? (score: best.score, scale: k, dx: best.dx / _side, dy: best.dy / _side)
      : (
          score: best.score,
          scale: 1 / k,
          dx: -best.dx / _side / k,
          dy: -best.dy / _side / k,
        );
}

/// One frame with a detail changed: 0,93 and more.
const sameFrame = 0.86;

/// One drawing, but the pose or the camera is another: 0,75–0,84. Other
/// drawings of the same people lie at 0,4.
const sameDrawing = 0.62;

/// The same people in the same place, seen another way.
const sameScene = 0.88;

double coloursAlike(FrameLook a, FrameLook b) {
  var s = 0.0;
  for (var i = 0; i < a.colours.length; i++) {
    s += a.colours[i] * b.colours[i];
  }
  return s;
}

/// [looks] (in their order; null = not opened) parted into frames: lists of
/// numbers. [known] = frames there are already: they stay, new ones may join.
/// `links`: a frame → an earlier one of the same drawing, with another pose
/// or camera. [near]: how many frames back a moved one is looked for.
({List<List<int>> frames, Map<int, int> links}) framesOf(
  List<FrameLook?> looks, {
  List<List<int>> known = const [],
  Set<int> alone = const {},
  int near = 8,
}) {
  final out = [
    for (final k in known) [...k],
  ];
  final links = <int, int>{};
  final had = {for (final k in known) ...k};

  /// The first, the last and one between stand for all.
  Iterable<int> some(List<int> f) => {f.first, f[f.length ~/ 2], f.last};

  for (var i = 0; i < looks.length; i++) {
    if (had.contains(i)) continue;
    final l = looks[i];
    if (l == null || alone.contains(i)) {
      out.add([i]);
      continue;
    }
    int? home;
    var best = sameDrawing;
    bool open(List<int> f) => !alone.contains(f.first);
    for (final (n, f) in out.indexed) {
      if (!open(f)) continue;
      for (final j in some(f)) {
        final o = looks[j];
        if (o == null) continue;
        final s = alikeInPlace(l, o);
        if (s > best) {
          best = s;
          home = n;
        }
      }
    }
    if (best < sameFrame) {
      // Moved a little or drawn closer: slower, so only among neighbours.
      final by = [
        for (final (n, f) in out.indexed)
          if (open(f) && f.any((j) => (j - i).abs() <= near * 8)) n,
      ];
      for (final n in by.skip(math.max(0, by.length - near))) {
        final o = looks[out[n].last];
        if (o == null || coloursAlike(l, o) < 0.7) continue;
        final s = layOver(l, o).score;
        if (s > best) {
          best = s;
          home = n;
        }
      }
      l.forget();
    }
    if (home != null && best >= sameFrame) {
      out[home].add(i);
    } else {
      if (home != null) links[out.length] = home;
      out.add([i]);
    }
  }
  for (final l in looks) {
    l?.forget();
  }
  return (frames: out, links: links);
}

/// Pages of a comic among [frames] (of [framesOf]): other drawings lying
/// close by, of the same colours. Two such may be chance, three hardly.
/// Pictures put in between the pages come along when not too unlike.
List<List<int>> pagesOf(
  List<FrameLook?> looks,
  List<List<int>> frames,
  Set<int> alone,
) {
  final order = [
    for (var n = 0; n < frames.length; n++)
      if (looks[frames[n].first] != null && !alone.contains(frames[n].first)) n,
  ]..sort((a, b) => frames[a].first.compareTo(frames[b].first));
  double like(int a, int b) => coloursAlike(
    looks[frames[order[a]].first]!,
    looks[frames[order[b]].first]!,
  );
  final to = [for (var i = 0; i < order.length; i++) i];
  int root(int i) {
    while (to[i] != i) {
      i = to[i];
    }
    return i;
  }

  for (var i = 1; i < order.length; i++) {
    for (var j = math.max(0, i - 3); j < i; j++) {
      if (like(i, j) >= 0.9) to[root(i)] = root(j);
    }
  }
  final by = <int, Set<int>>{};
  for (var i = 0; i < order.length; i++) {
    (by[root(i)] ??= {}).add(i);
  }
  final cores = [
    for (final c in by.values)
      if (c.length > 2) c,
  ];
  final taken = {for (final c in cores) ...c};
  for (final c in cores) {
    final first = c.reduce(math.min), last = c.reduce(math.max);
    final pages = [...c];
    for (var i = math.max(0, first - 1); i <= last + 1; i++) {
      if (i >= order.length || taken.contains(i)) continue;
      final least = i < first || i > last ? 0.86 : 0.8;
      if (pages.any((p) => like(i, p) >= least)) {
        c.add(i);
        taken.add(i);
      }
    }
  }
  return [
    for (final c in cores) [for (final i in c.toList()..sort()) order[i]],
  ];
}

/// `stories`: numbers of frames that belong together, all of them as they
/// stand in the album.
typedef Stories = ({List<List<int>> frames, List<List<int>> stories});

/// [looks] parted into frames, and frames into stories. [scenes]: which
/// story each of the [known] frames is in.
Stories storiesOf(
  List<FrameLook?> looks, {
  List<List<int>> known = const [],
  Set<int> alone = const {},
  List<String?> scenes = const [],
}) {
  final (:frames, :links) = framesOf(looks, known: known, alone: alone);
  final to = [for (var i = 0; i < frames.length; i++) i];
  int root(int i) {
    while (to[i] != i) {
      i = to[i];
    }
    return i;
  }

  void join(int a, int b) {
    // Two put apart by hand stay so.
    if (a < known.length && b < known.length && scenes[a] != scenes[b]) {
      return;
    }
    to[root(a)] = root(b);
  }

  for (var a = 0; a < known.length; a++) {
    for (var b = 0; b < a; b++) {
      if (scenes[a] != null && scenes[a] == scenes[b]) join(a, b);
    }
  }
  links.forEach(join);
  for (final (a, b) in _kin(looks, frames, alone, known.length)) {
    if (root(a) != root(b)) join(a, b);
  }
  // Drawings standing side by side, of the same colours: one story.
  final many = [
    for (var i = 0; i < frames.length; i++)
      if (frames[i].length > 1) i,
  ]..sort((a, b) => frames[a].first.compareTo(frames[b].first));
  for (final story in pagesOf(looks, frames, alone)) {
    for (final n in story.skip(1)) {
      join(n, story.first);
    }
  }
  for (var i = 1; i < many.length; i++) {
    final a = many[i - 1], b = many[i];
    if (a < known.length && b < known.length) continue;
    final p = looks[frames[a].last], q = looks[frames[b].first];
    if (p != null && q != null && coloursAlike(p, q) >= sameScene) {
      join(b, a);
    }
  }
  final order = [for (var i = 0; i < frames.length; i++) i]
    ..sort((a, b) {
      // What is in order already keeps it.
      final p = a < known.length, q = b < known.length;
      if (p && q && scenes[a] != null && scenes[a] == scenes[b]) return a - b;
      return frames[a].first.compareTo(frames[b].first);
    });
  final stories = <int, List<int>>{};
  for (final i in order) {
    (stories[root(i)] ??= []).add(i);
  }
  return (frames: frames, stories: [...stories.values]);
}

/// Pairs of frames with enough of the drawing left the same, wherever they
/// lie: someone stands before it, a cage, a window with a detail.
Iterable<(int, int)> _kin(
  List<FrameLook?> looks,
  List<List<int>> frames,
  Set<int> alone,
  int known,
) sync* {
  for (var a = math.max(1, known); a < frames.length; a++) {
    for (var b = 0; b < a; b++) {
      final f = frames[a], g = frames[b];
      if (alone.contains(f.first) || alone.contains(g.first)) continue;
      // The first and the last of each stand for all.
      pair:
      for (final i in {f.first, f.last}) {
        for (final j in {g.first, g.last}) {
          final p = looks[i], q = looks[j];
          if (p == null || q == null || coloursAlike(p, q) < 0.7) continue;
          if (fieldsAlike(p, q) > sameFields) {
            yield (a, b);
            break pair;
          }
        }
      }
    }
  }
}

/// One drawing, however much of it is covered: 0,24 and more. Another pose
/// or another drawing: up to 0,1.
const sameFields = 0.18;

/// What part of the small fields with something drawn is the same in both.
/// Unlike [alikeInPlace] one big change does not spoil the rest.
double fieldsAlike(FrameLook a, FrameLook b) {
  var best = 0.0;
  // Of one canvas: where they were on it. What is drawn at the very edge
  // changes how much of an even background counts as bars.
  final (w, h) = a._whole;
  if (b._whole == (w, h)) {
    best = _fields(
      a,
      b,
      ((a.left - b.left) * w).round(),
      ((a.top - b.top) * h).round(),
    );
  }
  if (best > 0.5 ||
      (a.w - b.w).abs() > 4 ||
      (a.h - b.h).abs() > 4 ||
      alikeInPlace(a, b) < 0.4) {
    return best;
  }
  // Bars may be cut off a point sooner or later.
  for (var dy = -1; dy <= 1; dy++) {
    for (var dx = -1; dx <= 1; dx++) {
      best = math.max(best, _fields(a, b, dx, dy));
    }
  }
  return best;
}

/// A point x of [a] is x + [dx] of [b].
double _fields(FrameLook a, FrameLook b, int dx, int dy) {
  const n = 8, m = n * n;
  final x1 = math.min(a.w, b.w - dx) - 2, y1 = math.min(a.h, b.h - dy) - 2;
  var all = 0, same = 0;
  for (var ty = math.max(0, -dy) + 2; ty + n <= y1; ty += n) {
    for (var tx = math.max(0, -dx) + 2; tx + n <= x1; tx += n) {
      var sa = 0, sb = 0, saa = 0, sbb = 0, sab = 0;
      for (var y = ty; y < ty + n; y++) {
        var i = y * a.w + tx, j = (y + dy) * b.w + tx + dx;
        for (var x = 0; x < n; x++, i++, j++) {
          final p = a.grey[i], q = b.grey[j];
          sa += p;
          sb += q;
          saa += p * p;
          sbb += q * q;
          sab += p * q;
        }
      }
      final va = saa - sa * sa / m, vb = sbb - sb * sb / m;
      if (va < m * 64 && vb < m * 64) continue;
      all++;
      // Lighter or darker as a whole is still the same.
      if (va + vb - 2 * (sab - sa * sb / m) < 0.05 * (va + vb)) same++;
    }
  }
  // A few fields may meet by chance.
  return all > 11 ? same / all : 0;
}

// ------------------------------------------------------- what has changed

/// A place where two variants differ, in parts of the first picture and, the
/// same place, of the second.
typedef Change = ({ui.Rect a, ui.Rect b});

class Changes {
  /// The biggest first.
  final List<Change> places;

  /// How much of the picture they take, 0…1.
  final double share;

  /// The frames had to be moved one over the other.
  final bool moved;

  /// They are not one drawing at all.
  final bool other;
  const Changes(
    this.places, {
    this.share = 0,
    this.moved = false,
    this.other = false,
  });
}

typedef SmallPicture = ({Uint8List rgba, int w, int h});

/// The longer side in points, 0 = does not open.
Future<int> longSide(Uint8List bytes) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(
      await drawable(bytes),
    );
    final about = await ui.ImageDescriptor.encoded(buffer);
    final n = math.max(about.width, about.height);
    about.dispose();
    buffer.dispose();
    return n;
  } catch (_) {
    return 0;
  }
}

Future<SmallPicture?> smallPixels(Uint8List bytes, int side) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(
      await drawable(bytes),
    );
    final about = await ui.ImageDescriptor.encoded(buffer);
    final k = side / math.max(about.width, about.height);
    final codec = await about.instantiateCodec(
      targetWidth: math.max(1, (about.width * k).round()),
      targetHeight: math.max(1, (about.height * k).round()),
    );
    final f = await codec.getNextFrame();
    final d = await f.image.toByteData();
    final r = d == null
        ? null
        : (rgba: d.buffer.asUint8List(), w: f.image.width, h: f.image.height);
    f.image.dispose();
    codec.dispose();
    about.dispose();
    buffer.dispose();
    return r;
  } catch (_) {
    return null;
  }
}

/// The drawing without its bars is looked at this long.
const changeSide = 768;

/// Two pictures small enough to be compared by [findChanges]; null = one
/// does not open. Bars around the drawing (a screenshot) take nothing off
/// how closely it is looked at.
Future<(SmallPicture, SmallPicture)?> changePixels(
  Uint8List a,
  Uint8List b,
) async {
  final la = await FrameLook.of(a), lb = await FrameLook.of(b);
  if (la == null || lb == null) return null;
  // The same for both, or they would not lie in place.
  // No finer than the smaller one is: a blur is no change.
  final side = math.min(
    (changeSide * math.max(la.finer, lb.finer)).round(),
    math.max(240, math.min(await longSide(a), await longSide(b))),
  );
  final p = await smallPixels(a, side), q = await smallPixels(b, side);
  return p == null || q == null ? null : (p, q);
}

/// What differs in two pictures, away from the screen's thread; null = one
/// does not open.
Future<Changes?> changesOf(Uint8List a, Uint8List b) async {
  final both = await changePixels(a, b);
  if (both == null) return null;
  final c = await _apart(both.$1, both.$2);
  if (c.other || c.moved || c.places.isNotEmpty) return c;
  // Made small they are alike: a spot of a few points may still differ.
  final la = await longSide(a);
  if (la <= math.max(both.$1.w, both.$1.h) || la != await longSide(b)) return c;
  final side = math.min(la, 2560);
  final p = await smallPixels(a, side), q = await smallPixels(b, side);
  if (p == null || q == null || p.w != q.w || p.h != q.h) return c;
  final spots = await _spotsOf(p, q);
  return spots.isEmpty
      ? c
      : Changes([for (final r in spots) (a: r, b: r)], share: c.share);
}

Future<List<ui.Rect>> _spotsOf(SmallPicture p, SmallPicture q) =>
    Isolate.run(() => findSpots(p, q));

/// Small places where two pictures of one size differ, whatever the packing
/// and the light. Means of 4×4 points: another packing moves such a mean by
/// 11 at most, a line drawn anew by 50 and more.
List<ui.Rect> findSpots(SmallPicture a, SmallPicture b) {
  const n = 4;
  final w = a.w ~/ n, h = a.h ~/ n;
  Float64List means(SmallPicture p) {
    final out = Float64List(w * h);
    for (var y = 0; y < h * n; y++) {
      for (var x = 0; x < w * n; x++) {
        out[y ~/ n * w + x ~/ n] += _grey(p.rgba, (y * p.w + x) * 4) / (n * n);
      }
    }
    return out;
  }

  final p = means(a), q = means(b);
  // The light of the whole: q is about p * k + m.
  var sp = 0.0, sq = 0.0, spp = 0.0, spq = 0.0;
  for (var i = 0; i < p.length; i++) {
    sp += p[i];
    sq += q[i];
    spp += p[i] * p[i];
    spq += p[i] * q[i];
  }
  final c = p.length, vp = spp - sp * sp / c;
  final k = vp < 1 ? 1.0 : (spq - sp * sq / c) / vp, m = (sq - k * sp) / c;
  final off = <int>{
    for (var i = 0; i < c; i++)
      if ((q[i] - p[i] * k - m).abs() > 20) i,
  };
  // All over the picture: sharpened or drawn with other curves, no spot.
  if (off.length > c / 200) return const [];
  final out = <ui.Rect>[];
  while (off.isNotEmpty) {
    final near = [off.first];
    off.remove(near.first);
    for (var i = 0; i < near.length; i++) {
      final x = near[i] % w, y = near[i] ~/ w;
      for (var yy = math.max(0, y - 3); yy <= math.min(h - 1, y + 3); yy++) {
        for (var xx = math.max(0, x - 3); xx <= math.min(w - 1, x + 3); xx++) {
          if (off.remove(yy * w + xx)) near.add(yy * w + xx);
        }
      }
    }
    if (near.length < 3) continue;
    final xs = near.map((i) => i % w), ys = near.map((i) => i ~/ w);
    out.add(
      ui.Rect.fromLTRB(
        math.max(0, xs.reduce(math.min) - 1) / w,
        math.max(0, ys.reduce(math.min) - 1) / h,
        math.min(w, xs.reduce(math.max) + 2) / w,
        math.min(h, ys.reduce(math.max) + 2) / h,
      ),
    );
  }
  return out;
}

Future<Changes> _apart(SmallPicture p, SmallPicture q) =>
    Isolate.run(() => findChanges(p, q));

/// Nothing differs but the size, the packing and the light of the whole.
Future<bool> samePicture(Uint8List a, Uint8List b) async {
  if (a.length == b.length) {
    var i = 0;
    while (i < a.length && a[i] == b[i]) {
      i++;
    }
    if (i == a.length) return true;
  }
  final c = await changesOf(a, b);
  return c != null && !c.other && !c.moved && c.places.isEmpty;
}

/// Both of [changePixels].
Changes findChanges(SmallPicture a, SmallPicture b) {
  final la = FrameLook.from(a.rgba, a.w, a.h);
  final lb = FrameLook.from(b.rgba, b.w, b.h);
  final inPlace = (a.w - b.w).abs() <= 1 && (a.h - b.h).abs() <= 1
      ? _whole(a, b)
      : -1.0;
  // x of the first, in points → `x * k + dx` of the second.
  var k = 1.0, dx = 0.0, dy = 0.0;
  var moved = false;
  if (inPlace < 0.9) {
    final l = layOver(la, lb);
    if (l.score < sameDrawing && inPlace < sameDrawing) {
      return const Changes([], other: true);
    }
    // From parts of a drawing without bars to points of the whole.
    final sa = math.max(la.w, la.h).toDouble();
    final sb = math.max(lb.w, lb.h).toDouble();
    k = l.scale * sb / sa;
    dx = lb.left * b.w + l.dx * sb - la.left * a.w * k;
    dy = lb.top * b.h + l.dy * sb - la.top * a.h * k;
    final ga = _soft(a), gb = _soft(b);
    final part = la.w * la.h / (a.w * a.h);
    var best = _fit(ga, gb, a, b, k, dx, dy, 4, part);
    for (final (step, every) in const [
      (12.0, 4),
      (6.0, 4),
      (3.0, 3),
      (1.5, 2),
      (0.7, 2),
      (0.35, 2),
    ]) {
      best = _fit(ga, gb, a, b, k, dx, dy, every, part);
      for (var turn = 0; turn < 12; turn++) {
        var better = false;
        // About the middle: the size changes without moving it away.
        final mx = a.w / 2, my = a.h / 2;
        for (final (ds, ex, ey) in [
          (0.0, step, 0.0),
          (0.0, -step, 0.0),
          (0.0, 0.0, step),
          (0.0, 0.0, -step),
          (step / a.w, 0.0, 0.0),
          (-step / a.w, 0.0, 0.0),
        ]) {
          final nk = k + ds;
          final nx = dx + ex - ds * mx, ny = dy + ey - ds * my;
          final s = _fit(ga, gb, a, b, nk, nx, ny, every, part);
          if (s > best + 1e-5) {
            best = s;
            k = nk;
            dx = nx;
            dy = ny;
            better = true;
          }
        }
        if (!better) break;
      }
    }
    if (inPlace >= best - 0.02) {
      k = 1;
      dx = dy = 0;
    } else {
      moved = true;
    }
  }
  return _places(a, b, k, dx, dy, moved);
}

Float32List _soft(SmallPicture p) {
  final g = Float32List(p.w * p.h);
  for (var i = 0; i < g.length; i++) {
    g[i] = _grey(p.rgba, i * 4);
  }
  return _edges(g, p.w, p.h);
}

double _whole(SmallPicture a, SmallPicture b) =>
    _fit(_soft(a), _soft(b), a, b, 1, 0, 0, 2);

/// How well the lines agree when laid so.
double _fit(
  Float32List ga,
  Float32List gb,
  SmallPicture a,
  SmallPicture b,
  double k,
  double dx,
  double dy,
  int every, [
  double part = 1,
]) {
  var n = 0;
  var sa = 0.0, sb = 0.0, saa = 0.0, sbb = 0.0, sab = 0.0;
  for (var y = 2; y < a.h - 2; y += every) {
    final v = y * k + dy;
    final yy = v.floor();
    if (yy < 1 || yy >= b.h - 2) continue;
    final fy = v - yy;
    for (var x = 2; x < a.w - 2; x += every) {
      final u = x * k + dx;
      final xx = u.floor();
      if (xx < 1 || xx >= b.w - 2) continue;
      final fx = u - xx, j = yy * b.w + xx;
      final q =
          (gb[j] * (1 - fx) + gb[j + 1] * fx) * (1 - fy) +
          (gb[j + b.w] * (1 - fx) + gb[j + b.w + 1] * fx) * fy;
      final p = ga[y * a.w + x];
      n++;
      sa += p;
      sb += q;
      saa += p * p;
      sbb += q * q;
      sab += p * q;
    }
  }
  if (n < a.w * a.h * part / every / every * 0.5) return -1;
  final va = saa - sa * sa / n, vb = sbb - sb * sb / n;
  return va <= 1 || vb <= 1 ? 0 : (sab - sa * sb / n) / math.sqrt(va * vb);
}

typedef _Box = ({int l, int t, int r, int b, double sum});

/// From here a patch of at least [faintFields] fields is a change.
const faintFrom = 9.0, faintFields = 14;

/// Added before one light is divided by another: black tells little of it.
const _black = 12.0;

/// How many times lighter the first is around each field: by the middle of
/// what is there, so a thing changed there does not count.
Float32List _shade(Float32List own, Float32List o, int w, int h) {
  const step = 4, reach = 9;
  final out = Float32List(w * h);
  double lum(Float32List a, int f) =>
      (a[f * 3] * 3 + a[f * 3 + 1] * 6 + a[f * 3 + 2]) / 10 + _black;
  for (var y = 0; y < h; y += step) {
    for (var x = 0; x < w; x += step) {
      final l = <double>[];
      final cy = math.min(h - 1, y + step ~/ 2);
      final cx = math.min(w - 1, x + step ~/ 2);
      for (var yy = cy - reach; yy <= cy + reach; yy += 2) {
        if (yy < 0 || yy >= h) continue;
        for (var xx = cx - reach; xx <= cx + reach; xx += 2) {
          if (xx < 0 || xx >= w) continue;
          final f = yy * w + xx;
          if (!o[f * 3].isNaN) l.add(lum(own, f) / lum(o, f));
        }
      }
      l.sort();
      final mid = l.isEmpty ? 1.0 : l[l.length ~/ 2];
      for (var yy = y; yy < math.min(h, y + step); yy++) {
        for (var xx = x; xx < math.min(w, x + step); xx++) {
          out[yy * w + xx] = mid;
        }
      }
    }
  }
  return out;
}

/// How the light of the whole differs, by channels: the first is
/// `k * second + b`. By most of the fields, what has changed left out.
List<(double, double)> _light(Float32List own, Float32List o) {
  final out = <(double, double)>[];
  for (var c = 0; c < 3; c++) {
    var k = 1.0, b = 0.0;
    for (final near in const [1000.0, 40.0, 20.0, 12.0]) {
      var n = 0, sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0;
      for (var i = c; i < own.length; i += 3) {
        final x = o[i], y = own[i];
        if (x.isNaN || o[i - c].isNaN || (y - k * x - b).abs() > near) continue;
        n++;
        sx += x;
        sy += y;
        sxx += x * x;
        sxy += x * y;
      }
      final v = sxx - sx * sx / math.max(1, n);
      if (n < own.length / 3 * 0.3 || v < n * 4) break;
      k = ((sxy - sx * sy / n) / v).clamp(0.5, 2.0);
      b = (sy - k * sx) / n;
    }
    out.add((k, b));
  }
  return out;
}

Changes _places(
  SmallPicture a,
  SmallPicture b,
  double k,
  double dx,
  double dy,
  bool moved,
) {
  const field = 6;
  final w = a.w ~/ field, h = a.h ~/ field;
  if (w == 0 || h == 0) return const Changes([]);

  /// The second as it lies over the first, moved by a point or not.
  Float32List over(int ox, int oy) {
    final out = Float32List(w * h * 3);
    for (var y = 0; y < h * field; y++) {
      final v = y * k + dy + oy, yy = v.floor();
      for (var x = 0; x < w * field; x++) {
        final u = x * k + dx + ox, xx = u.floor();
        final f = (y ~/ field * w + x ~/ field) * 3;
        if (xx < 0 || yy < 0 || xx >= b.w - 1 || yy >= b.h - 1) {
          // At the very edge the last point will do.
          if (moved || xx < -1 || yy < -1 || xx > b.w || yy > b.h) {
            out[f] = double.nan;
            continue;
          }
        }
        final x0 = xx.clamp(0, b.w - 1), y0 = yy.clamp(0, b.h - 1);
        final x1 = math.min(x0 + 1, b.w - 1), y1 = math.min(y0 + 1, b.h - 1);
        final fx = u - xx, fy = v - yy;
        for (var c = 0; c < 3; c++) {
          final p =
              (b.rgba[(y0 * b.w + x0) * 4 + c] * (1 - fx) +
                      b.rgba[(y0 * b.w + x1) * 4 + c] * fx) *
                  (1 - fy) +
              (b.rgba[(y1 * b.w + x0) * 4 + c] * (1 - fx) +
                      b.rgba[(y1 * b.w + x1) * 4 + c] * fx) *
                  fy;
          out[f + c] += p / (field * field);
        }
      }
    }
    return out;
  }

  final own = Float32List(w * h * 3);
  for (var y = 0; y < h * field; y++) {
    for (var x = 0; x < w * field; x++) {
      final f = (y ~/ field * w + x ~/ field) * 3, i = (y * a.w + x) * 4;
      for (var c = 0; c < 3; c++) {
        own[f + c] += a.rgba[i + c] / (field * field);
      }
    }
  }
  final far = Float32List(w * h);
  // The same with the light of each place made even: a shadow is not in it.
  final own2 = Float32List(w * h);
  for (final (n, (ox, oy)) in [
    (0, 0),
    if (moved) ...[(1, 0), (-1, 0), (0, 1), (0, -1)],
  ].indexed) {
    final o = over(ox, oy);
    final light = _light(own, o);
    final shade = _shade(own, o, w, h);
    // Another tint of the whole is no change of a place.
    final tint = List.filled(3, 0.0);
    var seen = 0;
    for (var f = 0; f < w * h; f++) {
      if (o[f * 3].isNaN) continue;
      seen++;
      for (var c = 0; c < 3; c++) {
        tint[c] += own[f * 3 + c] - o[f * 3 + c];
      }
    }
    for (var f = 0; f < w * h; f++) {
      if (o[f * 3].isNaN) {
        far[f] = own2[f] = 0;
        continue;
      }
      var most = 0.0, even = 0.0;
      for (var c = 0; c < 3; c++) {
        final d = own[f * 3 + c] - o[f * 3 + c];
        even = math.max(
          even,
          (own[f * 3 + c] + _black - shade[f] * (o[f * 3 + c] + _black)).abs(),
        );
        most = math.max(
          most,
          math.min(
            d.abs(),
            math.min(
              (d - tint[c] / math.max(1, seen)).abs(),
              (own[f * 3 + c] - light[c].$1 * o[f * 3 + c] - light[c].$2).abs(),
            ),
          ),
        );
      }
      far[f] = n == 0 ? most : math.min(far[f], most);
      even = math.min(even, most);
      own2[f] = n == 0 ? even : math.min(own2[f], even);
    }
  }

  // From what surely differs over all that seems to. The clearest first,
  // each only over what is nearly as clear: a shadow around stays apart.
  const sure = 38.0, maybe = 15.0;
  final seen = Uint8List(w * h);
  final boxes = <_Box>[], faint = <_Box>[];
  var changed = 0;
  ({_Box box, int n}) spread(Float32List far, int s, double least) {
    var l = s % w, r = l, t = s ~/ w, bt = t, n = 0, sum = 0.0;
    final todo = [s];
    seen[s] = 1;
    while (todo.isNotEmpty) {
      final f = todo.removeLast();
      final x = f % w, y = f ~/ w;
      n++;
      sum += far[f];
      l = math.min(l, x);
      r = math.max(r, x);
      t = math.min(t, y);
      bt = math.max(bt, y);
      for (var yy = math.max(0, y - 1); yy <= math.min(h - 1, y + 1); yy++) {
        for (var xx = math.max(0, x - 1); xx <= math.min(w - 1, x + 1); xx++) {
          final o = yy * w + xx;
          if (seen[o] == 0 && far[o] >= least) {
            seen[o] = 1;
            todo.add(o);
          }
        }
      }
    }
    return (box: (l: l, t: t, r: r + 1, b: bt + 1, sum: sum), n: n);
  }

  final seeds = [
    for (var f = 0; f < w * h; f++)
      if (own2[f] >= sure) f,
  ]..sort((p, q) => own2[q].compareTo(own2[p]));
  for (final s in seeds) {
    if (seen[s] != 0) continue;
    final (:box, :n) = spread(own2, s, math.max(maybe, own2[s] * 0.35));
    // One field alone is a trace of packing.
    if (n < 2) continue;
    changed += n;
    boxes.add(box);
  }
  // Another shade of a dress, a shadow: faint, but a whole patch of it.
  for (var s = 0; s < w * h; s++) {
    if (seen[s] != 0 || far[s] < faintFrom) continue;
    final (:box, :n) = spread(far, s, faintFrom);
    final full = n / ((box.r - box.l) * (box.b - box.t));
    if (n < faintFields || full < 0.3) continue;
    changed += n;
    faint.add(box);
  }
  // Pieces of one thing lie close by.
  const gap = 2;
  for (var again = true; again;) {
    again = false;
    for (var i = 0; i < boxes.length && !again; i++) {
      for (var j = i + 1; j < boxes.length; j++) {
        final p = boxes[i], q = boxes[j];
        if (p.l - gap <= q.r &&
            q.l - gap <= p.r &&
            p.t - gap <= q.b &&
            q.t - gap <= p.b) {
          boxes[i] = (
            l: math.min(p.l, q.l),
            t: math.min(p.t, q.t),
            r: math.max(p.r, q.r),
            b: math.max(p.b, q.b),
            sum: p.sum + q.sum,
          );
          boxes.removeAt(j);
          again = true;
          break;
        }
      }
    }
  }
  boxes.sort((p, q) => q.sum.compareTo(p.sum));
  faint.sort((p, q) => q.sum.compareTo(p.sum));
  for (final f in faint) {
    // The edge of what is told of already.
    final told = boxes.any(
      (x) =>
          f.l >= x.l - gap &&
          f.r <= x.r + gap &&
          f.t >= x.t - gap &&
          f.b <= x.b + gap,
    );
    if (!told) boxes.add(f);
  }
  ui.Rect part(double l, double t, double r, double bt, int pw, int ph) =>
      ui.Rect.fromLTRB(
        (l / pw).clamp(0.0, 1.0),
        (t / ph).clamp(0.0, 1.0),
        (r / pw).clamp(0.0, 1.0),
        (bt / ph).clamp(0.0, 1.0),
      );
  return Changes(
    [
      for (final x in boxes)
        () {
          final l = x.l * field - 3.0, t = x.t * field - 3.0;
          final r = x.r * field + 3.0, bt = x.b * field + 3.0;
          return (
            a: part(l, t, r, bt, a.w, a.h),
            b: part(l * k + dx, t * k + dy, r * k + dx, bt * k + dy, b.w, b.h),
          );
        }(),
    ],
    share: changed / (w * h),
    moved: moved,
  );
}

/// «слева вверху», «в середине».
String placeWords(ui.Rect r) {
  final c = r.center;
  final x = c.dx < 0.36
      ? 'слева'
      : c.dx > 0.64
      ? 'справа'
      : '';
  final y = c.dy < 0.36
      ? 'вверху'
      : c.dy > 0.64
      ? 'внизу'
      : '';
  return x.isEmpty && y.isEmpty
      ? 'в середине'
      : [x, y].where((s) => s.isNotEmpty).join(' ');
}
