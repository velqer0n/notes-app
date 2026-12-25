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
  Duration start = Duration.zero,
}) {
  final v = letters.length, blank = v - 1;
  final out = <Spoken>[];
  final b = StringBuffer();
  int? from;
  var last = 0, before = -1;
  void end() {
    final t = b.toString().replaceAll('▁', ' ').trim();
    if (RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(t)) {
      out.add(Spoken(t, start + _step * (from ?? 0), start + _step * last));
    }
    b.clear();
    from = null;
  }

  for (var t = 0; t < p.length ~/ v; t++) {
    var best = 0;
    for (var i = 1; i < v; i++) {
      if (p[t * v + i] > p[t * v + best]) best = i;
    }
    if (best != blank && best != before) {
      final l = letters[best];
      if (l != '<unk>') {
        final word = l.startsWith('▁');
        final said = b.toString();
        if (word &&
            (RegExp(r'[.!?…]$').hasMatch(said) ||
                t - last > 40 && from != null)) {
          end();
        }
        from ??= t;
        b.write(l);
        last = t + 1;
      }
    }
    before = best;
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
