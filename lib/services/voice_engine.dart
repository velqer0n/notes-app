import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

/// Says a phrase: the voice is a small neural network (Supertonic 3) that
/// works on the phone, with no internet.
abstract class VoiceEngine {
  /// Samples, −1…1, [rate] of them a second. [speed] 0.7…2.
  Future<Float32List> say(
    String text,
    String voice, {
    double speed = 1,
    int steps = 8,
  });

  int get rate;

  /// Gives the memory back; it opens again by itself.
  Future<void> close();
}

/// What is made of a letter with a mark over it: the network knows «й» as
/// «и» with a breve.
const _apart = {
  'й': 'и\u0306', 'Й': 'И\u0306', 'ё': 'е\u0308', 'Ё': 'Е\u0308', //
  'ў': 'у\u0306', 'Ў': 'У\u0306', 'ї': 'і\u0308', 'Ї': 'І\u0308',
  'é': 'e\u0301', 'è': 'e\u0300', 'ê': 'e\u0302', 'á': 'a\u0301',
  'à': 'a\u0300', 'â': 'a\u0302', 'ä': 'a\u0308', 'ö': 'o\u0308',
  'ü': 'u\u0308', 'ó': 'o\u0301', 'ô': 'o\u0302', 'í': 'i\u0301',
  'ú': 'u\u0301', 'ñ': 'n\u0303', 'ç': 'c\u0327', 'ō': 'o\u0304',
  'ū': 'u\u0304', 'ā': 'a\u0304', '…': '...', '\u00A0': ' ',
};

/// The text as numbers: [index] gives each letter its own.
Int64List speechIds(String text, List<int> index, {String lang = 'ru'}) {
  final b = StringBuffer();
  for (final c in text.split('')) {
    b.write(_apart[c] ?? (const {'–', '—', '‑'}.contains(c) ? '-' : c));
  }
  var t = b.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  if (!RegExp(r'''[.!?;:,'")\]}…>-]$''').hasMatch(t)) t += '.';
  t = '<$lang>$t</$lang>';
  return Int64List.fromList([
    for (final c in t.codeUnits)
      if (c < index.length && index[c] >= 0) index[c],
  ]);
}

class OnnxVoice implements VoiceEngine {
  /// Where the files of the voices are.
  final Directory dir;
  OnnxVoice(this.dir);

  @override
  int get rate => 44100;

  /// A sound is made of columns of 144 numbers, 3072 samples each.
  static const _tall = 144, _wide = 512 * 6;

  OrtSession? _length, _read, _draw, _sound;
  List<int>? _index;
  final _styles = <String, (OrtValue, OrtValue)>{};
  final _rnd = math.Random();
  Future<void>? _opening;

  static int get _threads => (Platform.numberOfProcessors ~/ 2).clamp(1, 4);

  Future<void> _open() => _opening ??= () async {
    final options = OrtSessionOptions(
      intraOpNumThreads: _threads,
      useArena: false,
    );
    Future<OrtSession> net(String name) =>
        OnnxRuntime().createSession('${dir.path}/$name.onnx', options: options);
    final path = '${dir.path}/unicode_indexer.json';
    _index = await Isolate.run(
      () => (jsonDecode(File(path).readAsStringSync()) as List)
          .take(0x2100)
          .cast<int>()
          .toList(),
    );
    _length = await net('duration_predictor');
    _read = await net('text_encoder');
    _draw = await net('vector_estimator');
    _sound = await net('vocoder');
  }();

  Future<(OrtValue, OrtValue)> _style(String voice) async {
    if (_styles[voice] case final s?) return s;
    final path = '${dir.path}/$voice.json';
    final (a, b) = await Isolate.run(() {
      final j = jsonDecode(File(path).readAsStringSync()) as Map;
      Float32List flat(Object? x) {
        final out = <double>[];
        void go(Object? x) =>
            x is List ? x.forEach(go) : out.add((x as num).toDouble());
        go((x as Map)['data']);
        return Float32List.fromList(out);
      }

      return (flat(j['style_ttl']), flat(j['style_dp']));
    });
    return _styles[voice] = (
      await OrtValue.fromList(a, [1, 50, 256]),
      await OrtValue.fromList(b, [1, 8, 16]),
    );
  }

  double _normal() {
    final u = 1 - _rnd.nextDouble();
    return math.sqrt(-2 * math.log(u)) *
        math.cos(2 * math.pi * _rnd.nextDouble());
  }

  @override
  Future<Float32List> say(
    String text,
    String voice, {
    double speed = 1,
    int steps = 8,
  }) async {
    try {
      await _open();
    } catch (_) {
      _opening = null;
      rethrow;
    }
    final (ttl, dp) = await _style(voice);
    final ids = speechIds(text, _index!);
    // Everything made here is given back, whatever happens.
    final mine = <OrtValue>[];
    OrtValue keep(OrtValue v) {
      mine.add(v);
      return v;
    }

    Future<OrtValue> run(OrtSession s, Map<String, OrtValue> x) async =>
        keep((await s.run(x)).values.first);
    Future<OrtValue> one(double x) async =>
        keep(await OrtValue.fromList(Float32List.fromList([x]), [1]));
    try {
      final n = ids.length;
      final words = keep(await OrtValue.fromList(ids, [1, n]));
      final mask = keep(
        await OrtValue.fromList(Float32List(n)..fillRange(0, n, 1), [1, 1, n]),
      );
      final d = await run(_length!, {
        'text_ids': words,
        'style_dp': dp,
        'text_mask': mask,
      });
      final seconds =
          (await d.asFlattenedList()).cast<num>().first / speed.clamp(0.7, 2);
      final samples = (seconds * rate).floor();
      final cols = math.max(1, (samples / _wide).ceil());
      final read = await run(_read!, {
        'text_ids': words,
        'style_ttl': ttl,
        'text_mask': mask,
      });
      final noise = Float32List(_tall * cols);
      for (var i = 0; i < noise.length; i++) {
        noise[i] = _normal();
      }
      var x = keep(await OrtValue.fromList(noise, [1, _tall, cols]));
      final all = keep(
        await OrtValue.fromList(Float32List(cols)..fillRange(0, cols, 1), [
          1,
          1,
          cols,
        ]),
      );
      final total = await one(steps.toDouble());
      for (var i = 0; i < steps; i++) {
        x = await run(_draw!, {
          'noisy_latent': x,
          'text_emb': read,
          'style_ttl': ttl,
          'text_mask': mask,
          'latent_mask': all,
          'current_step': await one(i.toDouble()),
          'total_step': total,
        });
      }
      final wav = await run(_sound!, {'latent': x});
      final l = (await wav.asFlattenedList()).cast<num>();
      final out = Float32List(math.min(samples, l.length));
      for (var i = 0; i < out.length; i++) {
        out[i] = l[i].toDouble();
      }
      return out;
    } finally {
      for (final v in mine) {
        await v.dispose();
      }
    }
  }

  @override
  Future<void> close() async {
    for (final (a, b) in _styles.values) {
      await a.dispose();
      await b.dispose();
    }
    _styles.clear();
    for (final s in [_length, _read, _draw, _sound]) {
      await s?.close();
    }
    _length = _read = _draw = _sound = null;
    _opening = null;
  }
}

/// The samples as a sound file. [pitch] raises or lowers the voice (and
/// makes it that much faster), [gain] is louder or quieter, [silence] is
/// added at the end, seconds.
Uint8List wavOf(
  Float32List x,
  int rate, {
  double pitch = 1,
  double gain = 1,
  double silence = 0,
  bool gag = false,
}) {
  final n = pitch == 1 ? x.length : (x.length / pitch).floor();
  final all = n + (silence * rate).round();
  final out = ByteData(44 + all * 2);
  void text(int at, String s) {
    for (var i = 0; i < 4; i++) {
      out.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  out.setUint32(4, 36 + all * 2, Endian.little);
  text(8, 'WAVE');
  text(12, 'fmt ');
  out
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  text(36, 'data');
  out.setUint32(40, all * 2, Endian.little);
  // Ends without a click.
  final fade = math.min(rate ~/ 100, n ~/ 2);
  // A gag: the mouth is closed, only what is low goes through.
  final soft = 1 - math.exp(-2 * math.pi * 480 / rate);
  var l1 = 0.0, l2 = 0.0, l3 = 0.0;
  for (var i = 0; i < n; i++) {
    double v;
    if (pitch == 1) {
      v = x[i];
    } else {
      final at = i * pitch;
      final k = at.floor();
      final f = at - k;
      v = x[k] * (1 - f) + (k + 1 < x.length ? x[k + 1] : 0) * f;
    }
    if (gag) {
      l1 += soft * (v - l1);
      l2 += soft * (l1 - l2);
      l3 += soft * (l2 - l3);
      v = l3 * 1.8;
    }
    v *= gain;
    // Too loud is bent, not cut off.
    final a = v.abs();
    if (a > 0.7) v = v.sign * (0.7 + 0.3 * (1 - math.exp(-(a - 0.7) / 0.3)));
    if (i < fade) v *= i / fade;
    if (n - i < fade) v *= (n - i) / fade;
    out.setInt16(44 + i * 2, (v * 32767).round(), Endian.little);
  }
  return out.buffer.asUint8List();
}
