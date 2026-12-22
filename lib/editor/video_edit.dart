import 'dart:math' as math;
import 'dart:ui';

import 'photo_edit.dart';
import 'sound_edit.dart';

/// What is done to a video: clips and photos one after another, what lies
/// over them for a time, and music. The files themselves are never touched.
/// Times are counted in samples of [soundRate], like in a [SoundEdit], so
/// picture and sound cannot drift apart.

/// How a clip comes after the one before it.
enum Transit {
  none('Без перехода'),
  black('Через чёрный'),
  white('Вспышка'),
  melt('Растворение'),
  slide('Сдвиг');

  final String label;
  const Transit(this.label);
}

/// The shape of the frame.
enum FrameShape {
  own('Как у видео', null),
  wide('16:9', 16 / 9),
  tall('9:16', 9 / 16),
  square('1:1', 1),
  post('4:5', 4 / 5),
  tv('4:3', 4 / 3),
  cinema('21:9', 21 / 9);

  final String label;
  final double? ratio;
  const FrameShape(this.label, this.ratio);
}

const _wholeFrame = Rect.fromLTRB(0, 0, 1, 1);

class Clip {
  /// '' — the file being edited, else the id of another one.
  final String src;

  /// A picture shown for a while: [from] is 0, [to] how long.
  final bool photo;

  /// What of the file.
  final int from, to;

  /// The speed changes evenly from [speed] to [speedTo].
  final double speed;
  final double? speedTo;
  final bool back;
  final double volume;

  /// What is kept of the turned frame, 0…1.
  final Rect crop;

  /// Quarter turns clockwise; the mirror comes after them.
  final int turns;
  final bool flip;
  final Look look;

  /// Fills the frame, its edges cut off, instead of standing whole in it.
  final bool fill;
  final Transit transit;

  const Clip(
    this.src,
    this.from,
    this.to, {
    this.photo = false,
    this.speed = 1,
    this.speedTo,
    this.back = false,
    this.volume = 1,
    this.crop = _wholeFrame,
    this.turns = 0,
    this.flip = false,
    this.look = const Look(),
    this.fill = false,
    this.transit = Transit.none,
  });

  static const _steps = 8;

  /// Stretches of one speed each: where in the file they are, and how fast.
  /// An even change is made of eight.
  List<({int from, int to, double speed})> get stretches {
    final end = speedTo;
    if (photo || end == null || end == speed) {
      return [(from: from, to: to, speed: photo ? 1 : speed)];
    }
    int edge(int i) => (to - from) * i ~/ _steps;
    return [
      for (var i = 0; i < _steps; i++)
        (
          from: back ? to - edge(i + 1) : from + edge(i),
          to: back ? to - edge(i) : from + edge(i + 1),
          speed: speed + (end - speed) * (i + 0.5) / _steps,
        ),
    ];
  }

  /// As seen.
  int get length =>
      stretches.fold(0, (s, p) => s + ((p.to - p.from) / p.speed).round());

  /// The place in the file seen [t] samples from the start, and the speed.
  ({int at, double speed}) seen(int t) {
    var done = 0;
    final all = stretches;
    for (final (i, p) in all.indexed) {
      final len = ((p.to - p.from) / p.speed).round();
      if (t < done + len || i == all.length - 1) {
        final d = ((t - done) * p.speed).round().clamp(0, p.to - p.from);
        return (at: back ? p.to - d : p.from + d, speed: p.speed);
      }
      done += len;
    }
    return (at: from, speed: speed);
  }

  Clip copyWith({
    int? from,
    int? to,
    double? speed,
    double? Function()? speedTo,
    bool? back,
    double? volume,
    Rect? crop,
    int? turns,
    bool? flip,
    Look? look,
    bool? fill,
    Transit? transit,
  }) => Clip(
    src,
    from ?? this.from,
    to ?? this.to,
    photo: photo,
    speed: speed ?? this.speed,
    speedTo: speedTo == null ? this.speedTo : speedTo(),
    back: back ?? this.back,
    volume: volume ?? this.volume,
    crop: crop ?? this.crop,
    turns: turns ?? this.turns,
    flip: flip ?? this.flip,
    look: look ?? this.look,
    fill: fill ?? this.fill,
    transit: transit ?? this.transit,
  );

  /// Cut in two [t] samples from its start, as seen.
  (Clip, Clip) split(int t) {
    if (photo) {
      return (copyWith(to: t), copyWith(to: to - t, transit: Transit.none));
    }
    final m = seen(t).at;
    final end = speedTo;
    // Each half keeps its part of the change of speed.
    final mid = end == null
        ? null
        : speed + (end - speed) * (back ? to - m : m - from) / (to - from);
    final a = back ? copyWith(from: m) : copyWith(to: m);
    final b = back ? copyWith(to: m) : copyWith(from: m);
    return (
      a.copyWith(speedTo: () => mid),
      b.copyWith(speed: mid, transit: Transit.none),
    );
  }

  /// Whether [next] goes on in the file exactly where this one ends.
  bool goesInto(Clip next) =>
      !photo &&
      !next.photo &&
      src == next.src &&
      back == next.back &&
      (back ? from == next.to : to == next.from);

  /// The size of what is seen of a frame of [size].
  Size shown(Size size) {
    final s = turns.isOdd ? size.flipped : size;
    return Size(s.width * crop.width, s.height * crop.height);
  }

  /// Where that goes in a frame [out].
  Rect placed(Size size, Size out) {
    final s = shown(size);
    final kx = out.width / s.width, ky = out.height / s.height;
    final k = fill ? math.max(kx, ky) : math.min(kx, ky);
    return Rect.fromCenter(
      center: out.center(Offset.zero),
      width: s.width * k,
      height: s.height * k,
    );
  }

  Map<String, dynamic> toJson() => {
    's': src,
    'a': from,
    'b': to,
    if (photo) 'photo': true,
    if (speed != 1) 'x': speed,
    if (speedTo != null) 'xx': speedTo,
    if (back) 'r': true,
    if (volume != 1) 'v': volume,
    if (crop != _wholeFrame)
      'crop': [crop.left, crop.top, crop.right, crop.bottom],
    if (turns != 0) 'turns': turns,
    if (flip) 'flip': true,
    if (!look.isPlain) 'look': look.toJson(),
    if (fill) 'fill': true,
    if (transit != Transit.none) 'go': transit.name,
  };

  static Clip fromJson(Map j) {
    final c = [
      for (final v in j['crop'] as List? ?? const []) (v as num).toDouble(),
    ];
    return Clip(
      j['s'] as String,
      j['a'] as int,
      j['b'] as int,
      photo: j['photo'] == true,
      speed: (j['x'] as num?)?.toDouble() ?? 1,
      speedTo: (j['xx'] as num?)?.toDouble(),
      back: j['r'] == true,
      volume: (j['v'] as num?)?.toDouble() ?? 1,
      crop: c.length == 4 ? Rect.fromLTRB(c[0], c[1], c[2], c[3]) : _wholeFrame,
      turns: j['turns'] as int? ?? 0,
      flip: j['flip'] == true,
      look: j['look'] is Map ? Look.fromJson(j['look'] as Map) : const Look(),
      fill: j['fill'] == true,
      transit: Transit.values.asNameMap()[j['go']] ?? Transit.none,
    );
  }
}

/// A text or picture over the video for a time. Places are parts of the
/// width of the frame.
class Caption {
  final Layer layer;
  final int from, to;

  /// Comes up and goes away softly.
  final bool soft;
  const Caption(this.layer, this.from, this.to, {this.soft = true});

  static const fade = soundRate * 3 ~/ 10;

  /// How much of it is seen at [t].
  double seen(int t) {
    if (t < from || t >= to) return 0;
    if (!soft) return 1;
    final f = math.min(fade, (to - from) ~/ 2);
    return math.min(1, math.min(t - from, to - t) / math.max(1, f));
  }

  Caption copyWith({Layer? layer, int? from, int? to, bool? soft}) => Caption(
    layer ?? this.layer,
    from ?? this.from,
    to ?? this.to,
    soft: soft ?? this.soft,
  );

  Map<String, dynamic> toJson() => {
    'layer': layer.toJson(),
    'a': from,
    'b': to,
    if (!soft) 'hard': true,
  };
  static Caption fromJson(Map j) => Caption(
    Layer.fromJson(j['layer'] as Map),
    j['a'] as int,
    j['b'] as int,
    soft: j['hard'] != true,
  );
}

/// How long a change between clips lasts.
const transitTime = soundRate * 6 ~/ 10;

class VideoEdit {
  final List<Clip> line;
  final List<Caption> captions;
  final List<Over> music;
  final FrameShape shape;

  /// Out of black at the start, into black at the end.
  final bool fadeIn, fadeOut;

  /// For the whole sound.
  final double noise, even;

  const VideoEdit({
    required this.line,
    this.captions = const [],
    this.music = const [],
    this.shape = FrameShape.own,
    this.fadeIn = false,
    this.fadeOut = false,
    this.noise = 0,
    this.even = 0,
  });

  VideoEdit copyWith({
    List<Clip>? line,
    List<Caption>? captions,
    List<Over>? music,
    FrameShape? shape,
    bool? fadeIn,
    bool? fadeOut,
    double? noise,
    double? even,
  }) => VideoEdit(
    line: line ?? this.line,
    captions: captions ?? this.captions,
    music: music ?? this.music,
    shape: shape ?? this.shape,
    fadeIn: fadeIn ?? this.fadeIn,
    fadeOut: fadeOut ?? this.fadeOut,
    noise: noise ?? this.noise,
    even: even ?? this.even,
  );

  /// Nothing shorter is left as a clip of its own.
  static const least = soundRate ~/ 15;

  int get length => line.fold(0, (s, c) => s + c.length);

  /// Where each clip begins, and the end.
  List<int> get starts {
    final out = [0];
    for (final c in line) {
      out.add(out.last + c.length);
    }
    return out;
  }

  /// The clip seen at [t].
  int clipAt(int t) {
    var end = 0;
    for (final (i, c) in line.indexed) {
      end += c.length;
      if (t < end) return i;
    }
    return line.length - 1;
  }

  /// Files it takes besides its own.
  Set<String> get files => {
    for (final c in line)
      if (c.src.isNotEmpty) c.src,
    for (final t in captions)
      if (t.layer.photo.isNotEmpty) t.layer.photo,
    for (final m in music)
      if (m.piece.src.isNotEmpty) m.piece.src,
  };

  /// Whether it is the whole file as it was.
  bool isPlain(int whole) =>
      captions.isEmpty &&
      music.isEmpty &&
      shape == FrameShape.own &&
      !fadeIn &&
      !fadeOut &&
      noise == 0 &&
      even == 0 &&
      line.length == 1 &&
      line.first.src.isEmpty &&
      line.first.toJson().length == 3 &&
      line.first.from == 0 &&
      line.first.to == whole;

  /// The clips changed; what is over them moves by [move].
  VideoEdit _moved(List<Clip> now, int Function(int t) move) => copyWith(
    line: now,
    captions: [
      for (final t in captions)
        if (move(t.to) - move(t.from) >= least)
          t.copyWith(from: move(t.from), to: move(t.to)),
    ],
    music: [for (final m in music) m.copyWith(at: math.max(0, move(m.at)))],
  );

  VideoEdit splitAt(int t) {
    final i = clipAt(t), at = t - starts[i];
    if (at < least || line[i].length - at < least) return this;
    final (a, b) = line[i].split(at);
    return copyWith(line: [...line]..replaceRange(i, i + 1, [a, b]));
  }

  bool canSplit(int t) => !identical(splitAt(t), this);

  /// Clips between [a] and [b], cut there.
  List<Clip> _slice(int a, int b) {
    final out = <Clip>[];
    var at = 0;
    for (final c in line) {
      final len = c.length;
      final from = math.max(a - at, 0), to = math.min(b - at, len);
      if (to - from >= least || (from == 0 && to == len)) {
        var x = c;
        if (to < len) x = x.split(to).$1;
        if (from > 0) x = x.split(from).$2;
        out.add(x);
      }
      at += len;
    }
    return out;
  }

  /// Takes [a]…[b] out.
  VideoEdit cut(int a, int b) {
    final head = _slice(0, a), tail = _slice(b, length);
    final from = head.fold(0, (s, c) => s + c.length);
    return _moved(
      [...head, ...tail],
      (t) => t >= b
          ? t - b + from
          : t > a
          ? from
          : t,
    );
  }

  /// Leaves only [a]…[b].
  VideoEdit keep(int a, int b) {
    final now = _slice(a, b);
    final len = now.fold(0, (s, c) => s + c.length);
    return _moved(now, (t) => (t - a).clamp(0, len));
  }

  VideoEdit removeAt(int i) {
    final s = starts;
    return cut(s[i], s[i + 1]);
  }

  /// Puts [what] before the clip [i].
  VideoEdit insert(int i, List<Clip> what) {
    final at = starts[i];
    final len = what.fold(0, (s, c) => s + c.length);
    return _moved(
      [...line]..insertAll(i, what),
      (t) => t >= at && t > 0 ? t + len : t,
    );
  }

  /// The clip [i] made into [now]; what is over it goes along with its
  /// speed, and what is after with its end.
  VideoEdit change(int i, Clip now) {
    final a = starts[i], len = line[i].length, l = now.length;
    return _moved(
      [...line]..[i] = now,
      (t) => t <= a
          ? t
          : t >= a + len
          ? t + l - len
          : a + (t - a) * l ~/ len,
    );
  }

  /// Another start or end of the clip [i] in its file.
  VideoEdit trim(int i, {int? from, int? to}) {
    final c = line[i];
    final now = c.copyWith(from: from, to: to);
    final a = starts[i], d = now.length - c.length;
    // The edge moved is the one seen first?
    final first = (from != null) != c.back;
    return _moved(
      [...line]..[i] = now,
      (t) => first
          ? (t <= a ? t : math.max(a, t + d))
          : (t >= a + c.length ? t + d : math.min(t, a + now.length)),
    );
  }

  /// The clip [i] to the place [j]; what is over it goes with it.
  VideoEdit move(int i, int j) {
    final order = [for (var k = 0; k < line.length; k++) k];
    order.insert(j, order.removeAt(i));
    final was = starts, now = List.filled(line.length, 0);
    var at = 0;
    for (final k in order) {
      now[k] = at;
      at += line[k].length;
    }
    int by(int from, int to) {
      final k = clipAt((from + to) ~/ 2);
      return now[k] - was[k];
    }

    return copyWith(
      line: [for (final k in order) line[k]],
      captions: [
        for (final t in captions)
          t.copyWith(
            from: math.max(0, t.from + by(t.from, t.to)),
            to: t.to + by(t.from, t.to),
          ),
      ],
    );
  }

  /// The sound that goes with it. [heard]: whether a file has any.
  SoundEdit sound(bool Function(String src) heard) {
    final out = <Piece>[];
    for (final (i, c) in line.indexed) {
      final dim = c.transit == Transit.black || c.transit == Transit.white;
      final next = i + 1 < line.length ? line[i + 1].transit : Transit.none;
      final dims = next == Transit.black || next == Transit.white;
      final first = out.length;
      if (c.photo || c.volume == 0 || !heard(c.src)) {
        out.add(Piece(Piece.gap, 0, c.length));
        continue;
      }
      for (final p in c.stretches) {
        out.add(
          Piece(
            c.src,
            p.from,
            p.to,
            speed: p.speed,
            volume: c.volume,
            back: c.back,
          ),
        );
      }
      // Changes of speed and cuts must not click.
      const soft = soundRate ~/ 200;
      int up(Piece p, int want) => math.min(want, p.length ~/ 2);
      final joined = i > 0 && line[i - 1].goesInto(c) && !dim;
      final a = out[first];
      out[first] = a.copyWith(
        fadeIn: up(
          a,
          dim || (i == 0 && fadeIn)
              ? transitTime ~/ 2
              : joined
              ? 0
              : soft,
        ),
      );
      final goes = i + 1 < line.length && c.goesInto(line[i + 1]) && !dims;
      final z = out.last;
      out.last = z.copyWith(
        fadeOut: up(
          z,
          dims || (i == line.length - 1 && fadeOut)
              ? transitTime ~/ 2
              : goes
              ? 0
              : soft,
        ),
      );
    }
    return SoundEdit(line: out, over: music, noise: noise, even: even);
  }

  /// The size of the saved frame with its shorter side [side]; [size] gives
  /// the size of a file's frame.
  Size outSize(Size Function(Clip c) size, int side) {
    final s = line.first.shown(size(line.first));
    final r = shape.ratio ?? s.width / s.height;
    // Encoders want even sizes, and many of them more than that.
    int even(double v) => math.max(16, (v / 4).round() * 4);
    return r >= 1
        ? Size(even(side * r).toDouble(), even(side.toDouble()).toDouble())
        : Size(even(side.toDouble()).toDouble(), even(side / r).toDouble());
  }

  Map<String, dynamic> toJson() => {
    'clips': [for (final c in line) c.toJson()],
    if (captions.isNotEmpty) 'captions': [for (final t in captions) t.toJson()],
    if (music.isNotEmpty) 'music': [for (final m in music) m.toJson()],
    if (shape != FrameShape.own) 'shape': shape.name,
    if (fadeIn) 'in': true,
    if (fadeOut) 'out': true,
    if (noise > 0) 'noise': noise,
    if (even > 0) 'even': even,
  };

  static VideoEdit fromJson(Map j) => VideoEdit(
    line: [for (final c in j['clips'] as List) Clip.fromJson(c as Map)],
    captions: [
      for (final t in j['captions'] as List? ?? const [])
        Caption.fromJson(t as Map),
    ],
    music: [
      for (final m in j['music'] as List? ?? const []) Over.fromJson(m as Map),
    ],
    shape: FrameShape.values.asNameMap()[j['shape']] ?? FrameShape.own,
    fadeIn: j['in'] == true,
    fadeOut: j['out'] == true,
    noise: (j['noise'] as num?)?.toDouble() ?? 0,
    even: (j['even'] as num?)?.toDouble() ?? 0,
  );
}

/// Something drawn over the frame for a time: a change between clips, a
/// caption, darker corners. What is seen in the editor and what is saved are
/// both made of these.
class Cover {
  final int from, to;

  /// How long it comes up and goes away.
  final int up, down;

  /// Goes off to the left while it lasts.
  final bool slides;

  /// One of these is what it shows.
  final Color? color;

  /// The last frame of this clip.
  final int? still;
  final double vignette;
  final Caption? caption;

  const Cover(
    this.from,
    this.to, {
    this.up = 0,
    this.down = 0,
    this.slides = false,
    this.color,
    this.still,
    this.vignette = 0,
    this.caption,
  });

  double seen(int t) {
    if (t < from || t >= to) return 0;
    var v = 1.0;
    if (up > 0) v = math.min(v, (t - from) / up);
    if (down > 0) v = math.min(v, (to - t) / down);
    return v;
  }

  /// How far it has slid, in widths of the frame.
  double slid(int t) => slides ? (t - from) / (to - from) : 0;
}

/// Everything over the frames of [e], bottom first.
List<Cover> coversOf(VideoEdit e) {
  final out = <Cover>[], s = e.starts, len = e.length;
  for (final (i, c) in e.line.indexed) {
    final v = c.look.total(Tone.vignette);
    if (v != 0) out.add(Cover(s[i], s[i + 1], vignette: v));
  }
  const black = Color(0xFF000000), white = Color(0xFFFFFFFF);
  const half = transitTime ~/ 2;
  for (final (i, c) in e.line.indexed) {
    if (i == 0 || c.transit == Transit.none) continue;
    final a = math.min(half, e.line[i - 1].length),
        b = math.min(half, c.length);
    final whole = math.min(transitTime, c.length);
    out.add(switch (c.transit) {
      Transit.black || Transit.white => Cover(
        s[i] - a,
        s[i] + b,
        up: a,
        down: b,
        color: c.transit == Transit.black ? black : white,
      ),
      Transit.melt => Cover(s[i], s[i] + whole, down: whole, still: i - 1),
      _ => Cover(s[i], s[i] + whole, slides: true, still: i - 1),
    });
  }
  for (final t in e.captions) {
    if (t.from >= len) continue;
    final f = t.soft ? math.min(Caption.fade, (t.to - t.from) ~/ 2) : 0;
    out.add(Cover(t.from, t.to, up: f, down: f, caption: t));
  }
  if (e.fadeIn) {
    final n = math.min(transitTime, len);
    out.add(Cover(0, n, down: n, color: black));
  }
  if (e.fadeOut) {
    final n = math.min(transitTime, len);
    // Past the end, so that the very last frame is black already.
    out.add(Cover(len - n, len + soundRate, up: n, color: black));
  }
  return out;
}
