import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'sound_edit.dart';

/// The sound itself: small machines that hand on samples to each other, a
/// stretch at a time, so that an hour takes no more memory than a minute.
/// Two channels side by side, −1…1.

abstract class Flow {
  /// Fills [out] with up to [n] frames; fewer only at the end.
  int read(Float32List out, int n);
  void close() {}
}

/// A file of 16-bit samples, two channels.
class FileFlow extends Flow {
  final RandomAccessFile _f;
  final int from, to;
  final bool back;
  int _done = 0;
  Uint8List _buf = Uint8List(0);
  FileFlow(String path, this.from, this.to, {this.back = false})
    : _f = File(path).openSync();

  @override
  int read(Float32List out, int n) {
    final k = math.min(n, to - from - _done);
    if (k <= 0) return 0;
    if (_buf.length < k * 4) _buf = Uint8List(k * 4);
    final at = back ? to - _done - k : from + _done;
    _f.setPositionSync(at * 4);
    final got = _f.readIntoSync(_buf, 0, k * 4);
    if (got < k * 4) _buf.fillRange(got, k * 4, 0);
    final s = Int16List.sublistView(_buf, 0, k * 4);
    if (back) {
      for (var i = 0; i < k; i++) {
        final j = (k - 1 - i) * 2;
        out[i * 2] = s[j] / 32768;
        out[i * 2 + 1] = s[j + 1] / 32768;
      }
    } else {
      for (var i = 0; i < k * 2; i++) {
        out[i] = s[i] / 32768;
      }
    }
    _done += k;
    return k;
  }

  @override
  void close() => _f.closeSync();
}

class Silence extends Flow {
  int _left;
  Silence(this._left);
  @override
  int read(Float32List out, int n) {
    final k = math.min(n, _left);
    out.fillRange(0, k * 2, 0);
    _left -= k;
    return k;
  }
}

/// Reads [src] ahead into a window that slides.
class _Ahead {
  final Flow src;
  Float32List buf = Float32List(1 << 14);

  /// [buf] holds the frames [start]…[end] of the source.
  int start = 0, end = 0;
  bool over = false;
  final _chunk = Float32List(4096 * 2);
  _Ahead(this.src);

  /// Has frames up to [to] there (silence past the end), forgets those
  /// before [from].
  void need(int from, int to) {
    if (from > start) {
      final drop = math.min(from, end) - start;
      if (drop > 0) {
        buf.setRange(0, (end - start - drop) * 2, buf, drop * 2);
        start += drop;
      }
      while (start < from) {
        // Skipped over whole.
        final k = _pull(math.min(4096, from - start));
        start += k;
        end = start;
      }
    }
    while (end < to) {
      final k = _pull(4096);
      final want = (end - start + k) * 2;
      if (buf.length < want) {
        final b = Float32List(want * 2);
        b.setRange(0, (end - start) * 2, buf);
        buf = b;
      }
      buf.setRange((end - start) * 2, want, _chunk);
      end += k;
    }
  }

  int _pull(int n) {
    final k = over ? 0 : src.read(_chunk, n);
    if (k == 0) {
      over = true;
      _chunk.fillRange(0, n * 2, 0);
      return n;
    }
    return k;
  }
}

/// Other speed at the same pitch: overlapping bits, each taken where it
/// goes on best from the one before.
class Stretch extends Flow {
  final double tempo;
  final _Ahead _in;
  static const _hop = 960, _seek = 720;
  final _tail = Float32List(_hop * 2);
  final _out = Float32List(_hop * 2);
  int _have = 0, _step = 0;
  Stretch(Flow src, this.tempo) : _in = _Ahead(src);

  void _next() {
    final want = (_step * _hop * tempo).round();
    var at = want;
    final low = math.max(0, want - _seek);
    _in.need(low, want + _seek + _hop * 2);
    final b = _in.buf, o = _in.start;
    if (_step > 0) {
      double like(int pos, int skip) {
        var s = 0.0, e = 1e-9;
        for (var i = 0; i < _hop; i += skip) {
          final x = b[(pos - o + i) * 2] + b[(pos - o + i) * 2 + 1];
          s += x * (_tail[i * 2] + _tail[i * 2 + 1]);
          e += x * x;
        }
        return s / math.sqrt(e);
      }

      var best = double.negativeInfinity;
      for (var p = low; p <= want + _seek; p += 6) {
        final v = like(p, 6);
        if (v > best) {
          best = v;
          at = p;
        }
      }
      best = double.negativeInfinity;
      final rough = at;
      for (
        var p = math.max(low, rough - 5);
        p <= math.min(want + _seek, rough + 5);
        p++
      ) {
        final v = like(p, 2);
        if (v > best) {
          best = v;
          at = p;
        }
      }
    }
    for (var i = 0; i < _hop; i++) {
      final w = _step == 0 ? 1.0 : 0.5 - 0.5 * math.cos(math.pi * i / _hop);
      for (var c = 0; c < 2; c++) {
        final k = i * 2 + c;
        _out[k] = b[(at - o) * 2 + k] * w + _tail[k] * (1 - w);
        _tail[k] = b[(at - o + _hop) * 2 + k];
      }
    }
    _step++;
    _have = _hop;
  }

  @override
  int read(Float32List out, int n) {
    var done = 0;
    while (done < n) {
      if (_have == 0) _next();
      final k = math.min(_have, n - done);
      final from = _hop - _have;
      out.setRange(done * 2, (done + k) * 2, _out, from * 2);
      _have -= k;
      done += k;
    }
    return n; // endless: [Shape] ends it
  }

  @override
  void close() => _in.src.close();
}

/// Reads [step] frames for each one it gives: another rate, or another
/// pitch together with the speed.
class Resample extends Flow {
  final double step;
  final _Ahead _in;
  double _at = 0;
  static const _half = 12, _phases = 256;
  late final Float32List _k = _kernel();
  Resample(Flow src, this.step) : _in = _Ahead(src);

  Float32List _kernel() {
    final cut = math.min(1.0, 1 / step) * 0.94;
    const taps = _half * 2;
    final k = Float32List((_phases + 1) * taps);
    for (var p = 0; p <= _phases; p++) {
      var sum = 0.0;
      for (var i = 0; i < taps; i++) {
        final x = i - _half + 1 - p / _phases;
        final s = x == 0 ? cut : math.sin(math.pi * x * cut) / (math.pi * x);
        final w = x.abs() >= _half
            ? 0.0
            : 0.5 + 0.5 * math.cos(math.pi * x / _half);
        sum += k[p * taps + i] = s * w;
      }
      for (var i = 0; i < taps; i++) {
        k[p * taps + i] /= sum;
      }
    }
    return k;
  }

  @override
  int read(Float32List out, int n) {
    const taps = _half * 2;
    var done = 0;
    while (done < n) {
      final m = math.min(2048, n - done);
      final first = _at.floor() - _half + 1;
      _in.need(math.max(0, first), (_at + m * step).ceil() + _half + 1);
      final b = _in.buf, o = _in.start;
      for (var i = 0; i < m; i++) {
        final base = _at.floor();
        final p = ((_at - base) * _phases).round() * taps;
        var l = 0.0, r = 0.0;
        for (var t = 0; t < taps; t++) {
          final j = base - _half + 1 + t;
          if (j < 0) continue;
          final k = _k[p + t];
          l += b[(j - o) * 2] * k;
          r += b[(j - o) * 2 + 1] * k;
        }
        out[(done + i) * 2] = l;
        out[(done + i) * 2 + 1] = r;
        _at += step;
      }
      done += m;
    }
    return n;
  }

  @override
  void close() => _in.src.close();
}

/// Turns about in place; [inverse] back without scaling.
class Fft {
  final int n;
  late final Float64List _cos, _sin;
  late final Uint32List _rev;
  Fft(this.n) {
    _cos = Float64List(n ~/ 2);
    _sin = Float64List(n ~/ 2);
    for (var i = 0; i < n ~/ 2; i++) {
      _cos[i] = math.cos(2 * math.pi * i / n);
      _sin[i] = math.sin(2 * math.pi * i / n);
    }
    _rev = Uint32List(n);
    for (var i = 1; i < n; i++) {
      _rev[i] = (_rev[i >> 1] >> 1) | (i.isOdd ? n >> 1 : 0);
    }
  }

  void run(Float64List re, Float64List im, {bool inverse = false}) {
    for (var i = 0; i < n; i++) {
      final j = _rev[i];
      if (j > i) {
        final a = re[i], b = im[i];
        re[i] = re[j];
        im[i] = im[j];
        re[j] = a;
        im[j] = b;
      }
    }
    final s = inverse ? 1.0 : -1.0;
    for (var half = 1; half < n; half <<= 1) {
      final step = n ~/ (half * 2);
      for (var k = 0; k < half; k++) {
        final c = _cos[k * step], d = s * _sin[k * step];
        for (var i = k; i < n; i += half * 2) {
          final j = i + half;
          final a = re[j] * c - im[j] * d, b = re[j] * d + im[j] * c;
          re[j] = re[i] - a;
          im[j] = im[i] - b;
          re[i] += a;
          im[i] += b;
        }
      }
    }
  }
}

const _fft = 2048, _fftHop = 512;
final Float64List _window = Float64List.fromList([
  for (var i = 0; i < _fft; i++)
    math.sin(math.pi * (i + 0.5) / _fft) / math.sqrt(2),
]);

/// What the quietest moments of a file sound like: its even noise, by
/// frequency. Null when it has none (digital silence).
Float64List? noiseOf(String path, int frames) {
  final f = FileFlow(path, 0, frames);
  final count = math.min(1500, frames ~/ _fft);
  if (count < 8) {
    f.close();
    return null;
  }
  final fft = Fft(_fft);
  final re = Float64List(_fft), im = Float64List(_fft);
  final all = <(double, Float64List)>[];
  final raf = f._f;
  final b = Uint8List(_fft * 4), s = Int16List.sublistView(b);
  for (var i = 0; i < count; i++) {
    raf.setPositionSync((frames - _fft) * i ~/ (count - 1) * 4);
    if (raf.readIntoSync(b) < b.length) break;
    for (var k = 0; k < _fft; k++) {
      re[k] = s[k * 2] / 32768 * _window[k];
      im[k] = s[k * 2 + 1] / 32768 * _window[k];
    }
    fft.run(re, im);
    final p = Float64List(_fft ~/ 2 + 1);
    var sum = 0.0;
    for (var k = 0; k <= _fft ~/ 2; k++) {
      final m = (_fft - k) % _fft;
      p[k] =
          (re[k] * re[k] + im[k] * im[k] + re[m] * re[m] + im[m] * im[m]) / 2;
      sum += p[k];
    }
    // Digital silence says nothing about the noise.
    if (sum > 1e-7) all.add((sum, p));
  }
  f.close();
  if (all.length < 8) return null;
  all.sort((a, b) => a.$1.compareTo(b.$1));
  final take = math.max(4, all.length ~/ 12);
  final out = Float64List(_fft ~/ 2 + 1);
  for (final (_, p) in all.take(take)) {
    for (var k = 0; k < out.length; k++) {
      out[k] += p[k] / take;
    }
  }
  return out;
}

/// Takes an even noise away: each frequency goes down where it is no
/// louder than the noise alone.
class Denoise extends Flow {
  final Flow src;
  final Float64List noise;
  final double strength;
  final _f = Fft(_fft);
  final _re = Float64List(_fft), _im = Float64List(_fft);
  final _in = Float32List(_fft * 2), _sum = Float64List(_fft * 2);
  final _out = Float32List(_fftHop * 2);
  final _chunk = Float32List(_fftHop * 2);
  final _snr = Float64List(_fft ~/ 2 + 1), _gain = Float64List(_fft ~/ 2 + 1);
  late final double _floor = math.pow(10, -(6 + 26 * strength) / 20) as double;
  int _have = 0;

  /// What comes out first is before the start of the sound.
  int _skip = _fft - _fftHop;
  Denoise(this.src, this.noise, this.strength);

  void _next() {
    _in.setRange(0, (_fft - _fftHop) * 2, _in, _fftHop * 2);
    var got = 0;
    while (got < _fftHop) {
      final k = src.read(_chunk, _fftHop - got);
      if (k == 0) break;
      _in.setRange(
        (_fft - _fftHop + got) * 2,
        (_fft - _fftHop + got + k) * 2,
        _chunk,
      );
      got += k;
    }
    _in.fillRange((_fft - _fftHop + got) * 2, _fft * 2, 0);
    for (var i = 0; i < _fft; i++) {
      _re[i] = _in[i * 2] * _window[i];
      _im[i] = _in[i * 2 + 1] * _window[i];
    }
    _f.run(_re, _im);
    final over = 1 + 1.5 * strength;
    for (var k = 0; k <= _fft ~/ 2; k++) {
      final m = (_fft - k) % _fft;
      final p =
          (_re[k] * _re[k] +
              _im[k] * _im[k] +
              _re[m] * _re[m] +
              _im[m] * _im[m]) /
          2;
      final post = p / (noise[k] * over + 1e-12);
      // Leans on the moment before: no twitter is left of the noise.
      final prior = 0.96 * _snr[k] + 0.04 * math.max(0.0, post - 1);
      final g = prior / (1 + prior);
      _snr[k] = g * g * post;
      _gain[k] = math.max(_floor, g);
    }
    for (var k = 0; k < _fft; k++) {
      final g = _gain[k <= _fft ~/ 2 ? k : _fft - k];
      _re[k] *= g;
      _im[k] *= g;
    }
    _f.run(_re, _im, inverse: true);
    for (var i = 0; i < _fft; i++) {
      final w = _window[i] / _fft;
      _sum[i * 2] += _re[i] * w;
      _sum[i * 2 + 1] += _im[i] * w;
    }
    for (var i = 0; i < _fftHop * 2; i++) {
      _out[i] = _sum[i];
    }
    _sum.setRange(0, (_fft - _fftHop) * 2, _sum, _fftHop * 2);
    _sum.fillRange((_fft - _fftHop) * 2, _fft * 2, 0);
    _have = _fftHop;
    if (_skip > 0) {
      _skip -= _fftHop;
      _have = 0;
    }
  }

  @override
  int read(Float32List out, int n) {
    var done = 0;
    while (done < n) {
      while (_have == 0) {
        _next();
      }
      final k = math.min(_have, n - done);
      final from = _fftHop - _have;
      out.setRange(done * 2, (done + k) * 2, _out, from * 2);
      _have -= k;
      done += k;
    }
    return n;
  }

  @override
  void close() => src.close();
}

/// Loudness and fades of a piece, ending it at its exact length.
class Shape extends Flow {
  final Flow src;
  final Piece p;
  final int length, soft;

  /// The loudness it comes from, for a joint in the middle of a sound.
  final double? before;
  final bool softIn, softOut;
  int _at;
  Shape(
    this.src,
    this.p, {
    int skip = 0,
    this.before,
    this.softIn = true,
    this.softOut = true,
  }) : _at = skip,
       length = p.length,
       // Without it a joint would click.
       soft = math.min(144, p.length ~/ 3);

  @override
  int read(Float32List out, int n) {
    final want = math.min(n, length - _at);
    if (want <= 0) return 0;
    final got = src.read(out, want);
    if (got < want) out.fillRange(got * 2, want * 2, 0);
    final up = math.max(p.fadeIn, softIn ? soft : 0);
    final down = math.max(p.fadeOut, softOut ? soft : 0);
    for (var i = 0; i < want; i++) {
      final t = _at + i;
      var g = p.volume;
      if (before != null && t < 480) g = before! + (g - before!) * t / 480;
      if (t < up) g *= _ease(t / up);
      final left = length - t;
      if (left < down) g *= _ease(left / down);
      out[i * 2] *= g;
      out[i * 2 + 1] *= g;
    }
    _at += want;
    return want;
  }

  static double _ease(double x) => 0.5 - 0.5 * math.cos(math.pi * x);

  @override
  void close() => src.close();
}

class _Biquad {
  double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
  double _x1 = 0, _x2 = 0, _y1 = 0, _y2 = 0, _u1 = 0, _u2 = 0, _v1 = 0, _v2 = 0;

  _Biquad.peak(double hz, double db, double q) {
    final a = math.pow(10, db / 40) as double;
    final w = 2 * math.pi * hz / soundRate, al = math.sin(w) / (2 * q);
    final a0 = 1 + al / a;
    b0 = (1 + al * a) / a0;
    b1 = a1 = -2 * math.cos(w) / a0;
    b2 = (1 - al * a) / a0;
    a2 = (1 - al / a) / a0;
  }

  /// Everything above (or below) [hz].
  _Biquad.shelf(double hz, double db, {required bool high}) {
    final a = math.pow(10, db / 40) as double;
    final w = 2 * math.pi * hz / soundRate;
    final c = math.cos(w) * (high ? -1 : 1);
    final al = math.sin(w) / 2 * math.sqrt2, r = 2 * math.sqrt(a) * al;
    final s = high ? -1.0 : 1.0;
    final a0 = (a + 1) + (a - 1) * c + r;
    b0 = a * ((a + 1) - (a - 1) * c + r) / a0;
    b1 = s * 2 * a * ((a - 1) - (a + 1) * c) / a0;
    b2 = a * ((a + 1) - (a - 1) * c - r) / a0;
    a1 = s * -2 * ((a - 1) + (a + 1) * c) / a0;
    a2 = ((a + 1) + (a - 1) * c - r) / a0;
  }

  void run(Float32List s, int n) {
    for (var i = 0; i < n * 2; i += 2) {
      final x = s[i], u = s[i + 1];
      final y = b0 * x + b1 * _x1 + b2 * _x2 - a1 * _y1 - a2 * _y2;
      final v = b0 * u + b1 * _u1 + b2 * _u2 - a1 * _v1 - a2 * _v2;
      _x2 = _x1;
      _x1 = x;
      _y2 = _y1;
      _y1 = y;
      _u2 = _u1;
      _u1 = u;
      _v2 = _v1;
      _v1 = v;
      s[i] = y;
      s[i + 1] = v;
    }
  }
}

/// A line that repeats itself fainter and fainter.
class _Delay {
  final Float32List _b;
  final double feed;
  int _i = 0;
  _Delay(int frames, this.feed) : _b = Float32List(frames * 2);
}

/// Echo and the sound of a hall.
class _Space {
  final double echo, hall;
  final _d = _Delay(seconds(0.3), 0);
  // Lengths that share no beat, so that no tone stands out.
  final _combs = [
    for (final n in const [1687, 1601, 2053, 2251]) _Delay(n, 0.8),
  ];
  final _all = [
    for (final n in const [347, 113]) _Delay(n, 0.6),
  ];
  _Space(this.echo, this.hall);

  void run(Float32List s, int n) {
    for (var i = 0; i < n * 2; i++) {
      final dry = s[i];
      var wet = dry;
      if (echo > 0) {
        final old = _d._b[_d._i];
        wet += old * echo * 0.7;
        _d._b[_d._i] = dry + old * echo * 0.55;
        if (++_d._i == _d._b.length) _d._i = 0;
      }
      if (hall > 0) {
        var h = 0.0;
        for (final c in _combs) {
          final old = c._b[c._i];
          h += old;
          c._b[c._i] = dry + old * c.feed;
          if (++c._i == c._b.length) c._i = 0;
        }
        h *= 0.25;
        for (final a in _all) {
          final old = a._b[a._i];
          final v = h + old * a.feed;
          a._b[a._i] = v;
          h = old - v * a.feed;
          if (++a._i == a._b.length) a._i = 0;
        }
        wet = wet * (1 - hall * 0.35) + h * hall * 0.8;
      }
      s[i] = wet;
    }
  }
}

/// Quiet stretches up, loud ones down, slowly; silence is let be.
class _Even {
  final double strength;
  double _level = 0, _gain = 1;
  _Even(this.strength);

  void run(Float32List s, int n) {
    const step = 240;
    for (var i = 0; i < n; i += step) {
      final k = math.min(step, n - i);
      var e = 0.0;
      for (var j = i * 2; j < (i + k) * 2; j++) {
        e += s[j] * s[j];
      }
      e /= k * 2;
      _level += (e - _level) * (e > _level ? 0.12 : 0.012);
      final db = 10 * math.log(_level + 1e-10) / math.ln10;
      final want = db < -52
          ? 0.0
          : ((-20 - db) * strength).clamp(-14.0, 18.0 * strength);
      final to = math.pow(10, want / 20) as double;
      final from = _gain;
      _gain += (to - _gain) * (to < _gain ? 0.08 : 0.01);
      for (var j = 0; j < k; j++) {
        final g = from + (_gain - from) * j / k;
        s[(i + j) * 2] *= g;
        s[(i + j) * 2 + 1] *= g;
      }
    }
  }
}

/// Never lets it clip: goes down a moment before a peak.
class _Limit {
  static const top = 0.97, _look = 240;
  final _b = Float32List(_look * 2);
  final _want = Float64List(_look)..fillRange(0, _look, 1);
  int _i = 0;
  double _g = 1;

  /// [s] comes back [_look] frames later.
  void run(Float32List s, int n) {
    for (var i = 0; i < n; i++) {
      final l = s[i * 2], r = s[i * 2 + 1];
      final peak = math.max(l.abs(), r.abs());
      final w = peak > top ? top / peak : 1.0;
      _want[_i] = w;
      if (w < 1) {
        // Down along the whole way to it.
        for (var k = 1; k < _look; k++) {
          final j = (_i - k + _look) % _look;
          final along = w + (1 - w) * k / _look;
          if (_want[j] <= along) break;
          _want[j] = along;
        }
      }
      final o = (_i + 1) % _look;
      _g = math.min(_want[o], _g + (1 - _g) * 0.0005);
      s[i * 2] = _b[o * 2] * _g;
      s[i * 2 + 1] = _b[o * 2 + 1] * _g;
      _b[_i * 2] = l;
      _b[_i * 2 + 1] = r;
      _i = o;
    }
  }
}

/// Where a file's samples lie and what its noise is.
typedef SoundSource = ({String path, int frames, Float64List? noise});

/// [edit] as one sound from [at] on.
class Mixer extends Flow {
  final SoundEdit edit;
  final Map<String, SoundSource> sources;
  late final List<Piece> _line = edit.joined;
  late final int length = edit.length;
  int _i = 0, _at;
  Flow? _now;
  int _skip = 0;
  final _over = <(Over, Flow)>[];
  late final _waiting = [...edit.over];
  late final List<_Biquad> _eq = [
    for (final (i, db) in edit.eq.indexed)
      if (db != 0)
        if (i == 0)
          _Biquad.shelf(90, db, high: false)
        else if (i == eqBands.length - 1)
          _Biquad.shelf(9000, db, high: true)
        else
          _Biquad.peak(eqBands[i].toDouble(), db, 0.9),
  ];
  late final _space = edit.echo > 0 || edit.hall > 0
      ? _Space(edit.echo, edit.hall)
      : null;
  late final _even = edit.even > 0 ? _Even(edit.even) : null;
  final _limit = _Limit();
  final _tmp = Float32List(4096 * 2);

  /// The limiter looks ahead: what it holds back is fetched first.
  int _lead = _Limit._look - 1;

  /// How far the parts have been read, ahead of what was given out.
  late int _read = _at;

  Mixer(this.edit, this.sources, {int at = 0}) : _at = at {
    var t = 0;
    while (_i < _line.length && t + _line[_i].length <= at) {
      t += _line[_i++].length;
    }
    _skip = at - t;
  }

  /// One piece from [skip] on, before its loudness.
  Flow _open(Piece whole, int skip, {double noise = 0}) {
    final p = skip > 0 ? whole.split(skip).$2 : whole;
    final src = sources[p.src];
    if (p.src == Piece.gap || src == null) return Silence(p.length);
    Flow f = FileFlow(
      src.path,
      p.from,
      math.min(p.to, math.max(p.from, src.frames)),
      back: p.back,
    );
    if (noise > 0 && src.noise != null) f = Denoise(f, src.noise!, noise);
    if (!p.plainTime) {
      final up = math.pow(2, p.pitch / 12) as double;
      if (p.speed != up) f = Stretch(f, p.speed / up);
      if (up != 1) f = Resample(f, up);
    }
    return f;
  }

  Flow? _piece() {
    if (_i >= _line.length) return null;
    final p = _line[_i];
    final was = _i > 0 ? _line[_i - 1] : null;
    final next = _i + 1 < _line.length ? _line[_i + 1] : null;
    final on = was?.goesInto(p) ?? false;
    final f = Shape(
      _open(p, _skip, noise: edit.noise),
      p,
      skip: _skip,
      before: on ? was!.volume : null,
      softIn: !on,
      softOut: !(next != null && p.goesInto(next)),
    );
    _i++;
    _skip = 0;
    return f;
  }

  void _raw(Float32List out, int n) {
    var done = 0;
    while (done < n) {
      _now ??= _piece();
      if (_now == null) {
        out.fillRange(done * 2, n * 2, 0);
        break;
      }
      final k = _now!.read(_tmp, math.min(4096, n - done));
      if (k == 0) {
        _now!.close();
        _now = null;
        continue;
      }
      out.setRange(done * 2, (done + k) * 2, _tmp);
      done += k;
    }
    for (final e in _eq) {
      e.run(out, n);
    }
    _space?.run(out, n);
    _waiting.removeWhere((o) {
      if (o.end <= _read) return true;
      if (o.at >= _read + n) return false;
      final skip = math.max(0, _read - o.at);
      _over.add((o, Shape(_open(o.piece, skip), o.piece, skip: skip)));
      return true;
    });
    _over.removeWhere((e) {
      final (o, f) = e;
      var i = math.max(0, o.at - _read);
      while (i < n) {
        final k = f.read(_tmp, math.min(4096, n - i));
        if (k == 0) {
          f.close();
          return true;
        }
        for (var j = 0; j < k * 2; j++) {
          out[i * 2 + j] += _tmp[j];
        }
        i += k;
      }
      return false;
    });
    _read += n;
    _even?.run(out, n);
    _limit.run(out, n);
  }

  @override
  int read(Float32List out, int n) {
    if (_lead > 0) {
      final skip = Float32List(_lead * 2);
      _raw(skip, _lead);
      _lead = 0;
    }
    final k = math.min(n, length - _at);
    if (k <= 0) return 0;
    _raw(out, k);
    _at += k;
    return k;
  }

  @override
  void close() {
    _now?.close();
    for (final (_, f) in _over) {
      f.close();
    }
  }
}

/// 16-bit samples of any rate and channels, as the phone unpacked them,
/// into the file the editor works on. Gives its length and loudness.
({int frames, Uint8List peaks}) takeIn(
  String from,
  String to, {
  required int rate,
  required int channels,
}) {
  final total = File(from).lengthSync() ~/ (2 * channels);
  Flow f = _RawFlow(from, channels, total);
  final frames = (total * soundRate / rate).round();
  if (rate != soundRate) f = Resample(f, rate / soundRate);
  final out = File(to).openSync(mode: FileMode.write);
  final peaks = Uint8List(frames ~/ peakStep + 1);
  try {
    final buf = Float32List(peakStep * 20 * 2);
    for (var at = 0; at < frames;) {
      final n = math.min(peakStep * 20, frames - at);
      final got = f.read(buf, n);
      if (got < n) buf.fillRange(got * 2, n * 2, 0);
      for (var i = 0; i < n * 2; i++) {
        final p = (at + (i >> 1)) ~/ peakStep;
        final v = (buf[i].abs() * 255).round().clamp(0, 255);
        if (v > peaks[p]) peaks[p] = v;
      }
      out.writeFromSync(toPcm(buf, n));
      at += n;
    }
  } finally {
    out.closeSync();
    f.close();
  }
  return (frames: frames, peaks: peaks);
}

class _RawFlow extends Flow {
  final RandomAccessFile _f;
  final int channels;
  int _left;
  _RawFlow(String path, this.channels, this._left) : _f = File(path).openSync();

  @override
  int read(Float32List out, int n) {
    final k = math.min(n, _left);
    if (k <= 0) return 0;
    final b = Uint8List(k * 2 * channels);
    _f.readIntoSync(b);
    final s = Int16List.sublistView(b);
    for (var i = 0; i < k; i++) {
      final j = i * channels;
      var l = s[j] / 32768, r = channels > 1 ? s[j + 1] / 32768 : l;
      if (channels >= 6) {
        // Cinema sound: the voice is in the middle one.
        final m = s[j + 2] / 32768 * 0.7;
        l = (l + m + s[j + 4] / 32768 * 0.7) * 0.6;
        r = (r + m + s[j + 5] / 32768 * 0.7) * 0.6;
      }
      out[i * 2] = l;
      out[i * 2 + 1] = r;
    }
    _left -= k;
    return k;
  }

  @override
  void close() => _f.closeSync();
}

Uint8List toPcm(Float32List s, int frames) {
  final o = Int16List(frames * 2);
  for (var i = 0; i < o.length; i++) {
    o[i] = (s[i] * 32767).round().clamp(-32768, 32767);
  }
  return Uint8List.sublistView(o);
}
