import 'dart:math' as math;

/// What is done to a sound. The file itself is never touched: a list of
/// pieces of it (and of others) one after another, what plays over them,
/// and effects on the whole. Everything is counted in samples of [soundRate].
const soundRate = 48000;

int seconds(num s) => (s * soundRate).round();

/// A stretch of a file, or silence.
class Piece {
  /// The file: '' — the one being edited, [gap] — silence, else the id of
  /// another one.
  final String src;
  static const gap = '-';

  /// What of the file, in its samples.
  final int from, to;
  final double volume, speed;

  /// Semitones up or down; the length stays.
  final double pitch;
  final bool back;

  /// How long it comes up and goes down, in samples as heard.
  final int fadeIn, fadeOut;

  const Piece(
    this.src,
    this.from,
    this.to, {
    this.volume = 1,
    this.speed = 1,
    this.pitch = 0,
    this.back = false,
    this.fadeIn = 0,
    this.fadeOut = 0,
  });

  /// As heard.
  int get length => ((to - from) / speed).round();

  bool get plainTime => speed == 1 && pitch == 0;

  Piece copyWith({
    int? from,
    int? to,
    double? volume,
    double? speed,
    double? pitch,
    bool? back,
    int? fadeIn,
    int? fadeOut,
  }) => Piece(
    src,
    from ?? this.from,
    to ?? this.to,
    volume: volume ?? this.volume,
    speed: speed ?? this.speed,
    pitch: pitch ?? this.pitch,
    back: back ?? this.back,
    fadeIn: fadeIn ?? this.fadeIn,
    fadeOut: fadeOut ?? this.fadeOut,
  );

  /// Cut in two [at] samples from its start, as heard.
  (Piece, Piece) split(int at) {
    final d = (at * speed).round().clamp(0, to - from);
    final m = back ? to - d : from + d;
    final a = back ? copyWith(from: m) : copyWith(to: m);
    final b = back ? copyWith(to: m) : copyWith(from: m);
    return (
      a.copyWith(fadeOut: 0, fadeIn: math.min(fadeIn, a.length)),
      b.copyWith(fadeIn: 0, fadeOut: math.min(fadeOut, b.length)),
    );
  }

  /// Whether [next] goes on in the file exactly where this one ends.
  bool goesInto(Piece next) =>
      src != gap &&
      src == next.src &&
      back == next.back &&
      speed == next.speed &&
      pitch == next.pitch &&
      (back ? from == next.to : to == next.from);

  Map<String, dynamic> toJson() => {
    's': src,
    'a': from,
    'b': to,
    if (volume != 1) 'v': volume,
    if (speed != 1) 'x': speed,
    if (pitch != 0) 'p': pitch,
    if (back) 'r': true,
    if (fadeIn > 0) 'i': fadeIn,
    if (fadeOut > 0) 'o': fadeOut,
  };

  static Piece fromJson(Map j) => Piece(
    j['s'] as String,
    j['a'] as int,
    j['b'] as int,
    volume: (j['v'] as num?)?.toDouble() ?? 1,
    speed: (j['x'] as num?)?.toDouble() ?? 1,
    pitch: (j['p'] as num?)?.toDouble() ?? 0,
    back: j['r'] == true,
    fadeIn: j['i'] as int? ?? 0,
    fadeOut: j['o'] as int? ?? 0,
  );
}

/// A sound that plays over the others from [at].
class Over {
  final Piece piece;
  final int at;
  final String name;
  const Over(this.piece, this.at, this.name);

  int get end => at + piece.length;

  Over copyWith({Piece? piece, int? at}) =>
      Over(piece ?? this.piece, at ?? this.at, name);

  Map<String, dynamic> toJson() => {...piece.toJson(), 'at': at, 'n': name};
  static Over fromJson(Map j) =>
      Over(Piece.fromJson(j), j['at'] as int, j['n'] as String? ?? '');
}

/// Middles of the equalizer's bands, Hz.
const eqBands = [60, 150, 400, 1000, 2400, 6000, 12000];

/// Ready equalizers, dB for each band.
const eqReady = <String, List<double>>{
  'Голос чётче': [-9, -4, -2, 1, 5, 4, 0],
  'Больше баса': [8, 6, 1, 0, 0, 0, 0],
  'Ярче': [0, 0, -1, 0, 2, 5, 6],
  'Теплее': [2, 4, 2, 0, -2, -4, -5],
  'Музыка': [5, 3, -1, -2, 0, 3, 5],
  'Телефон': [-18, -18, -4, 6, 5, -18, -18],
};

class SoundEdit {
  final List<Piece> line;
  final List<Over> over;

  /// How much noise is taken away, 0…1.
  final double noise;

  /// dB for each of [eqBands]; empty: untouched.
  final List<double> eq;

  /// Quiet places louder and loud ones quieter, 0…1.
  final double even;
  final double echo, hall;

  const SoundEdit({
    required this.line,
    this.over = const [],
    this.noise = 0,
    this.eq = const [],
    this.even = 0,
    this.echo = 0,
    this.hall = 0,
  });

  SoundEdit.whole(int length) : this(line: [Piece('', 0, length)]);

  int get length => line.fold(0, (s, p) => s + p.length);

  /// Files it takes besides its own.
  Set<String> get files => {
    for (final p in [...line, ...over.map((o) => o.piece)])
      if (p.src.isNotEmpty && p.src != Piece.gap) p.src,
  };

  SoundEdit copyWith({
    List<Piece>? line,
    List<Over>? over,
    double? noise,
    List<double>? eq,
    double? even,
    double? echo,
    double? hall,
  }) => SoundEdit(
    line: line ?? this.line,
    over: over ?? this.over,
    noise: noise ?? this.noise,
    eq: eq ?? this.eq,
    even: even ?? this.even,
    echo: echo ?? this.echo,
    hall: hall ?? this.hall,
  );

  /// Whether it is the whole file as it was.
  bool isPlain(int length) =>
      over.isEmpty &&
      noise == 0 &&
      eq.every((v) => v == 0) &&
      even == 0 &&
      echo == 0 &&
      hall == 0 &&
      line.length == 1 &&
      line.first.src.isEmpty &&
      line.first.from == 0 &&
      line.first.to == length &&
      line.first.volume == 1 &&
      line.first.plainTime &&
      !line.first.back &&
      line.first.fadeIn == 0 &&
      line.first.fadeOut == 0;

  /// Where each piece begins, and the end.
  List<int> get starts {
    final out = [0];
    for (final p in line) {
      out.add(out.last + p.length);
    }
    return out;
  }

  /// Nothing shorter than this is left as a piece of its own.
  static const least = 96;

  /// The pieces with a cut at each of [marks].
  static List<Piece> _cutAt(List<Piece> line, Iterable<int> marks) {
    final out = <Piece>[];
    var at = 0;
    for (final p in line) {
      final here = marks.where((m) => m > at && m < at + p.length).toList()
        ..sort();
      var rest = p, done = 0;
      for (final m in here) {
        final (a, b) = rest.split(m - at - done);
        if (a.length < least || b.length < least) continue;
        out.add(a);
        done += a.length;
        rest = b;
      }
      out.add(rest);
      at += p.length;
    }
    return out;
  }

  /// The pieces between [a] and [b].
  List<Piece> slice(int a, int b) {
    final cut = _cutAt(line, [a, b]);
    final out = <Piece>[];
    var at = 0;
    for (final p in cut) {
      final mid = at + p.length ~/ 2;
      if (mid >= a && mid < b) out.add(p);
      at += p.length;
    }
    return out;
  }

  SoundEdit splitAt(int t) => copyWith(line: _cutAt(line, [t]));

  /// Takes [a]…[b] out; what is over moves along.
  SoundEdit cut(int a, int b) => copyWith(
    line: [...slice(0, a), ...slice(b, length)],
    over: [
      for (final o in over)
        o.copyWith(
          at: o.at >= b
              ? o.at - (b - a)
              : o.at > a
              ? a
              : o.at,
        ),
    ],
  );

  /// Leaves only [a]…[b].
  SoundEdit keep(int a, int b) => copyWith(
    line: slice(a, b),
    over: [
      for (final o in over)
        if (o.at < b && o.end > a)
          if (o.at >= a)
            o.copyWith(at: o.at - a)
          else
            o.copyWith(at: 0, piece: o.piece.split(a - o.at).$2),
    ],
  );

  SoundEdit insert(int t, List<Piece> what) {
    final len = what.fold(0, (s, p) => s + p.length);
    return copyWith(
      line: [...slice(0, t), ...what, ...slice(t, length)],
      over: [
        for (final o in over)
          o.at >= t && t > 0 ? o.copyWith(at: o.at + len) : o,
      ],
    );
  }

  /// Changes the pieces between [a] and [b]; the end of the change, as its
  /// length may be another one, is the second value.
  (SoundEdit, int) change(int a, int b, Piece Function(Piece p) f) {
    final now = slice(a, b).map(f).toList();
    final len = now.fold(0, (s, p) => s + p.length);
    return (
      copyWith(line: [...slice(0, a), ...now, ...slice(b, length)]),
      a + len,
    );
  }

  /// Plays [a]…[b] backwards, whole: the pieces change places too.
  SoundEdit reversed(int a, int b) => copyWith(
    line: [
      ...slice(0, a),
      for (final p in slice(a, b).reversed)
        p.copyWith(back: !p.back, fadeIn: p.fadeOut, fadeOut: p.fadeIn),
      ...slice(b, length),
    ],
  );

  /// Comes up over the first [n] samples of [a]…[b], or goes down.
  SoundEdit fade(int a, int b, {int? up, int? down}) {
    final mid = slice(a, b);
    if (mid.isEmpty) return this;
    if (up != null) {
      mid.first = mid.first.copyWith(fadeIn: math.min(up, mid.first.length));
    }
    if (down != null) {
      mid.last = mid.last.copyWith(fadeOut: math.min(down, mid.last.length));
    }
    return copyWith(line: [...slice(0, a), ...mid, ...slice(b, length)]);
  }

  /// Pieces that go on into each other made one again.
  List<Piece> get joined {
    final out = <Piece>[];
    for (final p in line) {
      final l = out.lastOrNull;
      if (l != null &&
          l.goesInto(p) &&
          l.volume == p.volume &&
          l.fadeOut == 0 &&
          p.fadeIn == 0) {
        out.last = (l.back ? l.copyWith(from: p.from) : l.copyWith(to: p.to))
            .copyWith(fadeOut: p.fadeOut);
      } else {
        out.add(p);
      }
    }
    return out;
  }

  Map<String, dynamic> toJson() => {
    'line': [for (final p in line) p.toJson()],
    if (over.isNotEmpty) 'over': [for (final o in over) o.toJson()],
    if (noise > 0) 'noise': noise,
    if (eq.isNotEmpty) 'eq': eq,
    if (even > 0) 'even': even,
    if (echo > 0) 'echo': echo,
    if (hall > 0) 'hall': hall,
  };

  static SoundEdit fromJson(Map j) {
    double d(String k) => (j[k] as num?)?.toDouble() ?? 0;
    return SoundEdit(
      line: [for (final p in j['line'] as List) Piece.fromJson(p as Map)],
      over: [
        for (final o in j['over'] as List? ?? const []) Over.fromJson(o as Map),
      ],
      noise: d('noise'),
      eq: [for (final v in j['eq'] as List? ?? const []) (v as num).toDouble()],
      even: d('even'),
      echo: d('echo'),
      hall: d('hall'),
    );
  }
}

/// How loud each hundredth of a second of a file is, 0…255.
const peaksPerSecond = 100;
const peakStep = soundRate ~/ peaksPerSecond;

/// Quiet stretches of [edit] as (from, to), at least [least] long, quieter
/// than [under] (0…255); [peaks] of each file. A little is left at the
/// edges, so that words keep their breath.
List<(int, int)> quietPlaces(
  SoundEdit edit,
  Map<String, List<int>> peaks, {
  int under = 5,
  int? least,
  int leave = soundRate ~/ 8,
}) {
  final min = least ?? seconds(0.6);
  final out = <(int, int)>[];
  int? from;
  final len = edit.length;
  void end(int t) {
    final f = from;
    from = null;
    if (f == null || t - f < min) return;
    // The very start and end go whole.
    final a = f == 0 ? 0 : f + leave, b = t >= len ? len : t - leave;
    if (b > a) out.add((a, b));
  }

  var at = 0;
  for (final p in edit.line) {
    for (var x = 0; x < p.length; x += peakStep) {
      if (levelAt(p, x, peaks) >= under) {
        end(at + x);
      } else {
        from ??= at + x;
      }
    }
    at += p.length;
  }
  end(len);
  return out;
}

/// The loudness of [p] at [x] samples from its start, as heard.
int levelAt(Piece p, int x, Map<String, List<int>> peaks) {
  final all = peaks[p.src];
  if (all == null || all.isEmpty) return 0;
  final d = (x * p.speed).round();
  final i = (p.back ? p.to - 1 - d : p.from + d) ~/ peakStep;
  if (i < 0 || i >= all.length) return 0;
  var v = all[i] * p.volume;
  if (x < p.fadeIn) v *= x / p.fadeIn;
  final left = p.length - x;
  if (left < p.fadeOut) v *= left / p.fadeOut;
  return v.round().clamp(0, 255);
}
