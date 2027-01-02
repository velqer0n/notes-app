/// Speech into words, all but the network itself: the sound in slices cut
/// where nobody speaks, what the network looks at, and the letters it names.
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// A sentence or so, and when it was said.
class Spoken {
  final String text;
  final Duration at, to;
  const Spoken(this.text, this.at, this.to);
}

const speechRate = 16000;
const _hop = 160, _window = 320, _bands = 64;

/// One step of the network's answer: four columns of 10 ms.
const _step = Duration(milliseconds: 40);

/// How the 16-bit samples of a file lie.
class RawSound {
  final String path;
  final int rate, channels, frames;
  const RawSound(this.path, this.rate, this.channels, this.frames);

  static RawSound of(File f, int rate, int channels) =>
      RawSound(f.path, rate, channels, f.lengthSync() ~/ (2 * channels));

  /// Samples as the network hears them.
  int get length => frames * speechRate ~/ rate;

  /// [count] samples of 16 kHz, one channel, from sample [from].
  Float32List read(int from, int count) {
    final n = math.min(count, length - from);
    if (n <= 0) return Float32List(0);
    final k = rate / speechRate;
    // Everything above 8 kHz is taken away first, or it would come back as
    // noise lower down.
    final cut = math.min(1.0, 1 / k);
    final half = (12 / cut).ceil();
    final first = math.max(0, (from * k).floor() - half);
    final last = math.min(frames, ((from + n) * k).ceil() + half + 1);
    final f = File(path).openSync();
    final Uint8List bytes;
    try {
      f.setPositionSync(first * 2 * channels);
      bytes = f.readSync((last - first) * 2 * channels);
    } finally {
      f.closeSync();
    }
    final data = ByteData.sublistView(bytes);
    final got = bytes.length ~/ (2 * channels);
    final mono = Float32List(got);
    for (var i = 0; i < got; i++) {
      var s = 0;
      for (var c = 0; c < channels; c++) {
        s += data.getInt16((i * channels + c) * 2, Endian.little);
      }
      mono[i] = s / channels / 32768;
    }
    if (rate == speechRate) {
      return Float32List.sublistView(mono, from - first, from - first + n);
    }
    final out = Float32List(n);
    for (var i = 0; i < n; i++) {
      final at = (from + i) * k - first;
      final a = math.max(0, at.floor() - half + 1);
      final b = math.min(got - 1, at.floor() + half);
      var sum = 0.0, weight = 0.0;
      for (var j = a; j <= b; j++) {
        final d = j - at;
        final x = math.pi * d * cut;
        final w =
            (d.abs() < 1e-9 ? 1 : math.sin(x) / x) *
            (0.5 + 0.5 * math.cos(math.pi * d / half));
        sum += mono[j] * w;
        weight += w;
      }
      out[i] = weight == 0 ? 0 : sum / weight;
    }
    return out;
  }
}

final _hann = Float64List.fromList([
  for (var i = 0; i < _window; i++)
    0.5 - 0.5 * math.cos(2 * math.pi * i / _window),
]);
final _cos = Float64List.fromList([
  for (var i = 0; i < _window; i++) math.cos(2 * math.pi * i / _window),
]);
final _sin = Float64List.fromList([
  for (var i = 0; i < _window; i++) math.sin(2 * math.pi * i / _window),
]);

/// For each band: its first bin and the weights from there.
final _mel = () {
  double hz(double m) => 700 * (math.pow(10, m / 2595) - 1).toDouble();
  final top = 2595 * math.log(1 + 8000 / 700) / math.ln10;
  final p = [for (var i = 0; i < _bands + 2; i++) hz(top * i / (_bands + 1))];
  return [
    for (var b = 0; b < _bands; b++)
      () {
        final w = <double>[];
        var first = -1;
        for (var k = 0; k <= _window ~/ 2; k++) {
          final f = k * 8000 / (_window ~/ 2);
          final v = math.min(
            (f - p[b]) / (p[b + 1] - p[b]),
            (p[b + 2] - f) / (p[b + 2] - p[b + 1]),
          );
          if (v <= 0) continue;
          if (first < 0) first = k;
          w.add(v);
        }
        return (first < 0 ? 0 : first, w);
      }(),
  ];
}();

/// How loud each of 64 bands is every 10 ms, band after band.
({Float32List data, int columns}) speechFeatures(Float32List x) {
  final n = x.length < _window ? 0 : 1 + (x.length - _window) ~/ _hop;
  final out = Float32List(n * _bands);
  final power = Float64List(_window ~/ 2 + 1);
  final even = Float64List(_window ~/ 2), odd = Float64List(_window ~/ 2);
  const h = _window ~/ 2;
  for (var t = 0; t < n; t++) {
    // The halves folded together: even bins from the sum, odd ones from the
    // difference, half the work each.
    for (var i = 0; i < h; i++) {
      final a = x[t * _hop + i] * _hann[i];
      final b = x[t * _hop + i + h] * _hann[i + h];
      even[i] = a + b;
      odd[i] = a - b;
    }
    for (var k = 0; k <= h; k++) {
      final from = k.isEven ? even : odd;
      var re = 0.0, im = 0.0, at = 0;
      for (var i = 0; i < h; i++) {
        re += from[i] * _cos[at];
        im += from[i] * _sin[at];
        at += k;
        if (at >= _window) at -= _window;
      }
      power[k] = re * re + im * im;
    }
    for (var b = 0; b < _bands; b++) {
      final (first, w) = _mel[b];
      var s = 0.0;
      for (var i = 0; i < w.length; i++) {
        s += power[first + i] * w[i];
      }
      out[b * n + t] = math.log(s.clamp(1e-9, 1e9));
    }
  }
  return (data: out, columns: n);
}

// ------------------------------------------- the one that hears other tongues

const _fft = 512, _long = 400, _many = 80, _stack = 7, _every = 6;

/// One step of its answer.
const foreignStep = Duration(milliseconds: 60);

/// Before the words it names the language, the mood and the like.
const foreignSkip = 4;

double _ofHz(double f) => 1127 * math.log(1 + f / 700);

/// Triangles of 80 bands from 20 Hz, over the bins.
final _bank = () {
  final a = _ofHz(20), b = _ofHz(speechRate / 2), d = (b - a) / (_many + 1);
  return [
    for (var i = 0; i < _many; i++)
      () {
        final l = a + i * d, c = l + d, r = c + d;
        final w = <double>[];
        var first = 0;
        for (var k = 0; k < _fft ~/ 2; k++) {
          final m = _ofHz(k * speechRate / _fft);
          if (m <= l || m >= r) continue;
          if (w.isEmpty) first = k;
          w.add(m <= c ? (m - l) / d : (r - m) / d);
        }
        return (first, w);
      }(),
  ];
}();

/// In place, [re] and [im] of [_fft] numbers.
void _turn(Float64List re, Float64List im) {
  for (var i = 1, j = 0; i < _fft; i++) {
    var bit = _fft >> 1;
    for (; j & bit != 0; bit >>= 1) {
      j ^= bit;
    }
    j ^= bit;
    if (i < j) {
      final a = re[i], b = im[i];
      re[i] = re[j];
      im[i] = im[j];
      re[j] = a;
      im[j] = b;
    }
  }
  for (var n = 2; n <= _fft; n <<= 1) {
    final h = n >> 1;
    for (var k = 0; k < h; k++) {
      final c = math.cos(2 * math.pi * k / n),
          s = -math.sin(2 * math.pi * k / n);
      for (var i = k; i < _fft; i += n) {
        final x = re[i + h] * c - im[i + h] * s;
        final y = re[i + h] * s + im[i + h] * c;
        re[i + h] = re[i] - x;
        im[i + h] = im[i] - y;
        re[i] += x;
        im[i] += y;
      }
    }
  }
}

/// What the network of other tongues looks at: 80 bands every 10 ms, seven
/// such columns together at every sixth, made even by [norm] (two lines of
/// 560 numbers: what to add and what to multiply by). Row after row.
({Float32List data, int columns}) foreignFeatures(Float32List x, String norm) {
  final n = x.length < _long ? 0 : 1 + (x.length - _long) ~/ _hop;
  if (n == 0) return (data: Float32List(0), columns: 0);
  final window = [
    for (var i = 0; i < _long; i++)
      0.54 - 0.46 * math.cos(2 * math.pi * i / (_long - 1)),
  ];
  final bands = Float32List(n * _many);
  final re = Float64List(_fft), im = Float64List(_fft);
  for (var t = 0; t < n; t++) {
    var mean = 0.0;
    for (var i = 0; i < _long; i++) {
      mean += x[t * _hop + i];
    }
    mean /= _long;
    re.fillRange(0, _fft, 0);
    im.fillRange(0, _fft, 0);
    for (var i = 0; i < _long; i++) {
      final v = x[t * _hop + i] - mean;
      final before = x[t * _hop + math.max(0, i - 1)] - mean;
      re[i] = (v - 0.97 * before) * 32768 * window[i];
    }
    _turn(re, im);
    for (final (b, (first, w)) in _bank.indexed) {
      var s = 0.0;
      for (final (i, v) in w.indexed) {
        final k = first + i;
        s += v * (re[k] * re[k] + im[k] * im[k]);
      }
      bands[t * _many + b] = math.log(math.max(s, 1.1920929e-7));
    }
  }
  final [add, by] = [
    for (final l in norm.trim().split('\n'))
      [for (final v in l.split(',')) double.parse(v)],
  ];
  const left = _stack ~/ 2, row = _stack * _many;
  final rows = (n / _every).ceil();
  final out = Float32List(rows * row);
  for (var r = 0; r < rows; r++) {
    for (var c = 0; c < _stack; c++) {
      final t = (r * _every + c - left).clamp(0, n - 1);
      for (var b = 0; b < _many; b++) {
        final i = c * _many + b;
        out[r * row + i] = (bands[t * _many + b] + add[i]) * by[i];
      }
    }
  }
  return (data: out, columns: rows);
}

// --------------------------------------------- the one that hears English

/// One step of its answer.
const englishStep = Duration(milliseconds: 80);

/// The same 80 bands another way (as in NeMo): even steps up to 1 kHz, every
/// triangle of the same area.
final _even = () {
  const step = 200 / 3, knee = 1000 / step;
  final fast = math.log(6.4) / 27;
  double to(double f) => f < 1000 ? f / step : knee + math.log(f / 1000) / fast;
  double hz(double m) =>
      m < knee ? m * step : 1000 * math.exp(fast * (m - knee));
  final top = to(speechRate / 2);
  final p = [for (var i = 0; i < _many + 2; i++) hz(top * i / (_many + 1))];
  return [
    for (var b = 0; b < _many; b++)
      () {
        final w = <double>[];
        var first = 0;
        for (var k = 0; k <= _fft ~/ 2; k++) {
          final f = k * speechRate / _fft;
          if (f <= p[b] || f >= p[b + 2]) continue;
          if (w.isEmpty) first = k;
          w.add(
            math.min(
                  (f - p[b]) / (p[b + 1] - p[b]),
                  (p[b + 2] - f) / (p[b + 2] - p[b + 1]),
                ) *
                2 /
                (p[b + 2] - p[b]),
          );
        }
        return (first, w);
      }(),
  ];
}();

/// What the English network looks at: 80 bands every 10 ms, each made even
/// over the whole piece. Band after band.
({Float32List data, int columns}) englishFeatures(Float32List x) {
  final n = x.length ~/ _hop;
  if (n < 2) return (data: Float32List(0), columns: 0);
  final window = [
    for (var i = 0; i < _long; i++)
      0.5 - 0.5 * math.cos(2 * math.pi * i / (_long - 1)),
  ];
  double at(int i) =>
      i < 0 || i >= x.length ? 0 : x[i] - (i > 0 ? 0.97 * x[i - 1] : 0);
  final out = Float32List(n * _many);
  final re = Float64List(_fft), im = Float64List(_fft);
  for (var t = 0; t < n; t++) {
    re.fillRange(0, _fft, 0);
    im.fillRange(0, _fft, 0);
    for (var i = 0; i < _long; i++) {
      re[i] = at(t * _hop - _long ~/ 2 + i) * window[i];
    }
    _turn(re, im);
    for (final (b, (first, w)) in _even.indexed) {
      var s = 0.0;
      for (final (i, v) in w.indexed) {
        final k = first + i;
        s += v * (re[k] * re[k] + im[k] * im[k]);
      }
      out[b * n + t] = math.log(s + 5.960464477539063e-08);
    }
  }
  for (var b = 0; b < _many; b++) {
    var mean = 0.0, far = 0.0;
    for (var t = 0; t < n; t++) {
      mean += out[b * n + t];
    }
    mean /= n;
    for (var t = 0; t < n; t++) {
      final d = out[b * n + t] - mean;
      far += d * d;
    }
    final by = math.sqrt(far / (n - 1)) + 1e-5;
    for (var t = 0; t < n; t++) {
      out[b * n + t] = (out[b * n + t] - mean) / by;
    }
  }
  return (data: out, columns: n);
}

/// Where to end the slice that begins with [x]: at the quietest place of its
/// later half, so that no word is cut in two.
int quietEnd(Float32List x, {int from = 10, int to = 20}) {
  final last = to * speechRate;
  if (x.length <= last) return x.length;
  const piece = speechRate ~/ 50; // 20 ms
  final a = from * speechRate ~/ piece, b = last ~/ piece;
  final loud = [
    for (var i = a; i < b; i++)
      () {
        var s = 0.0;
        for (var j = i * piece; j < (i + 1) * piece; j++) {
          s += x[j] * x[j];
        }
        return s;
      }(),
  ];
  // 300 ms of quiet in a row; of equal ones the later.
  const wide = 15;
  var sum = loud.take(wide).fold(0.0, (a, b) => a + b);
  var best = sum, at = 0;
  for (var i = wide; i < loud.length; i++) {
    sum += loud[i] - loud[i - wide];
    if (sum <= best) {
      best = sum;
      at = i - wide + 1;
    }
  }
  return (a + at + wide ~/ 2) * piece;
}

/// Nothing but silence: the network would only invent words.
bool isSilent(Float32List x) {
  var top = 0.0;
  for (final v in x) {
    if (v.abs() > top) top = v.abs();
  }
  return top < 0.003;
}

/// The letters by their numbers, as they lie in assets/say/speech.txt.
List<String> speechLetters(String file) {
  final out = <String>[];
  for (final l in file.split('\n')) {
    final i = l.lastIndexOf(' ');
    if (i < 0) continue;
    final n = int.tryParse(l.substring(i + 1).trim());
    if (n == null) continue;
    while (out.length <= n) {
      out.add('');
    }
    out[n] = l.substring(0, i);
  }
  return out;
}

/// The likeliest letters of [p] ([letters] numbers for every step), cut into
/// sentences: at a full stop, or where there was a long silence.
List<Spoken> readLetters(
  Float32List p,
  List<String> letters, {
  Duration step = _step,
  Duration start = Duration.zero,
}) {
  final v = letters.length;
  return readBest(
    [
      for (var t = 0; t < p.length ~/ v; t++)
        () {
          var best = 0;
          for (var i = 1; i < v; i++) {
            if (p[t * v + i] > p[t * v + best]) best = i;
          }
          return best;
        }(),
    ],
    letters,
    blank: v - 1,
    step: step,
    start: start,
  );
}

/// Spaces beside Chinese and Japanese letters, where there are none.
final _tight = RegExp(r'(?<=[\u3000-\u9fff]) +| +(?=[\u3000-\u9fff])');

/// The same of the letters [best] at every [step] already chosen.
List<Spoken> readBest(
  List<int> best,
  List<String> letters, {
  required int blank,
  Duration step = _step,
  Duration start = Duration.zero,
}) {
  final out = <Spoken>[];
  final b = StringBuffer();
  final pause = const Duration(milliseconds: 1600).inMilliseconds;
  int? from;
  var last = 0, before = -1;
  void end() {
    final t = b.toString().replaceAll('▁', ' ').replaceAll(_tight, '').trim();
    if (RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(t)) {
      out.add(Spoken(t, start + step * (from ?? 0), start + step * last));
    }
    b.clear();
    from = null;
  }

  for (final (t, x) in best.indexed) {
    if (x != blank && x != before) {
      final l = x < letters.length ? letters[x] : '<unk>';
      if (!l.startsWith('<')) {
        // Chinese and Japanese have no spaces to tell a word by.
        final word =
            l.startsWith('▁') ||
            l.isNotEmpty && l.runes.first >= 0x3040 && l.runes.first < 0xff00;
        final said = b.toString();
        if (word &&
            (RegExp(r'[.!?…。！？]$').hasMatch(said) ||
                (t - last) * step.inMilliseconds > pause && from != null)) {
          end();
        }
        from ??= t;
        b.write(l);
        last = t + 1;
      }
    }
    before = x;
  }
  end();
  return out;
}

/// As a text to read: a new line where the speaker was silent for a while.
String spokenText(List<Spoken> all) {
  final b = StringBuffer();
  for (final (i, s) in all.indexed) {
    if (i > 0) {
      b.write(
        s.at - all[i - 1].to > const Duration(milliseconds: 2500) ? '\n' : ' ',
      );
    }
    b.write(s.text);
  }
  return b.toString();
}

/// As the text of a sound, each line with its time.
String spokenLrc(List<Spoken> all) => [
  for (final s in all)
    '[${'${s.at.inMinutes}'.padLeft(2, '0')}:'
        '${(s.at.inMilliseconds % 60000 / 1000).toStringAsFixed(2).padLeft(5, '0')}]'
        '${s.text}',
].join('\n');
