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
    String lang = 'ru',
  });

  int get rate;

  /// Gives the memory back; it opens again by itself.
  Future<void> close();

  /// Finds how it works fastest on this phone; asked while there is nothing
  /// to do. Only the first time takes any.
  Future<void> tune() async {}

  /// Opens the networks beforehand, while the text is being read through.
  Future<void> warm() async {}
}

/// Without the silence the network leaves at both ends: the pauses are the
/// reader's own.
Float32List trimmed(Float32List x, int rate) {
  final h = rate ~/ 100;
  final n = x.length ~/ h;
  if (n < 3) return x;
  final loud = Float32List(n);
  var top = 0.0;
  for (var i = 0; i < n; i++) {
    var e = 0.0;
    for (var k = i * h; k < (i + 1) * h; k++) {
      e += x[k] * x[k];
    }
    loud[i] = e;
    if (e > top) top = e;
  }
  // 38 dB under the loudest.
  final least = top * 0.00016;
  if (least <= 0) return x;
  var a = 0, b = n - 1;
  while (loud[a] <= least) {
    a++;
  }
  while (loud[b] <= least) {
    b--;
  }
  return Float32List.sublistView(
    x,
    math.max(0, (a - 3) * h),
    math.min(x.length, (b + 9) * h),
  );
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

/// «が» is «か» with its mark, «！» is «!»: known only so.
String? _kana(String c) {
  final u = c.codeUnitAt(0);
  if (u >= 0xff01 && u <= 0xff5e) return String.fromCharCode(u - 0xfee0);
  if (u < 0x3041 || u > 0x30fe) return null;
  final hira = u < 0x30a0;
  final k = hira ? u + 0x60 : u;
  String at(int base, int mark) =>
      String.fromCharCodes([hira ? base - 0x60 : base, mark]);
  // カ–ヂ: every second one; ヅ–ド moved by the small ッ; then ハ-row by three.
  if (k >= 0x30ab && k <= 0x30c2 && k.isEven) return at(k - 1, 0x3099);
  if (k == 0x30c5 || k == 0x30c7 || k == 0x30c9) return at(k - 1, 0x3099);
  if (k >= 0x30cf && k <= 0x30dd) {
    final m = (k - 0x30cf) % 3;
    if (m > 0) return at(k - m, m == 1 ? 0x3099 : 0x309a);
  }
  return k == 0x30f4 ? at(0x30a6, 0x3099) : null;
}

/// Russian spelling the letter model would say wrong: in these grammatical
/// endings and set words the «г» sounds as «в» (того → тово). Only a fixed
/// list, so ordinary «г» words (много, строго, дорого) are left untouched.
/// The unstressed «о» the model softens on its own, so «тово» ≈ «таво».
const _ruSound = {
  'того': 'тово',
  'этого': 'этово',
  'итого': 'итово',
  'всего': 'всево',
  'его': 'ево',
  'него': 'нево',
  'кого': 'ково',
  'чего': 'чево',
  'ничего': 'ничево',
  'никого': 'никово',
  'одного': 'одново',
  'самого': 'самово',
  'другого': 'другово',
  'каждого': 'каждово',
  'которого': 'которово',
  'любого': 'любово',
  'всякого': 'всяково',
  'какого': 'каково',
  'такого': 'таково',
  'своего': 'своево',
  'моего': 'моево',
  'твоего': 'твоево',
  'нашего': 'нашево',
  'вашего': 'вашево',
  'многого': 'многово',
  'сегодня': 'севодня',
};
final _ruWord = RegExp('[А-Яа-яЁё\u0301]+');

/// Rewrites the words of [_ruSound] to how they sound, keeping a leading
/// capital and the stress mark («друго́го» → «друго́во»). Other words pass
/// through unchanged.
String ruSound(String text) => text.replaceAllMapped(_ruWord, (m) {
  final w = m[0]!;
  final sound = _ruSound[w.replaceAll('\u0301', '').toLowerCase()];
  if (sound == null) return w;
  // As many letters as there were: only «г» changes into «в».
  final b = StringBuffer();
  var i = 0;
  for (final c in w.split('')) {
    if (c == '\u0301') {
      b.write(c);
      continue;
    }
    final to = sound[i++];
    b.write(c == c.toUpperCase() ? to.toUpperCase() : to);
  }
  return b.toString();
});

/// The text as numbers: [index] gives each letter its own.
Int64List speechIds(String text, List<int> index, {String lang = 'ru'}) {
  if (lang == 'ru') text = ruSound(text);
  final b = StringBuffer();
  for (final c in text.split('')) {
    b.write(
      _apart[c] ?? _kana(c) ?? (const {'–', '—', '‑'}.contains(c) ? '-' : c),
    );
  }
  var t = b.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  if (!RegExp(r'''[.!?;:,'")\]}…>。」-]$''').hasMatch(t)) t += '.';
  t = '<$lang>$t</$lang>';
  return Int64List.fromList([
    for (final c in t.codeUnits)
      if (c < index.length && index[c] >= 0) index[c],
  ]);
}

class OnnxVoice extends VoiceEngine {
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

  /// The slow cores of a phone hold the fast ones back, so more threads may
  /// be slower: [tune] tries and keeps the answer beside the voices.
  int _threads = (Platform.numberOfProcessors ~/ 2).clamp(1, 4);
  bool _tuned = false;
  File get _found => File('${dir.path}/threads.txt');

  Future<OrtSession> _net(String name, int threads) =>
      OnnxRuntime().createSession(
        '${dir.path}/$name.onnx',
        options: OrtSessionOptions(intraOpNumThreads: threads, useArena: false),
      );

  /// One thing at a time: a network is not closed or changed under a phrase.
  Future<void> _line = Future.value();
  Future<T> _next<T>(Future<T> Function() f) {
    final done = _line.then((_) => f());
    _line = done.then((_) {}, onError: (_) {});
    return done;
  }

  @override
  Future<void> warm() => _next(() async {
    try {
      await _open();
    } catch (_) {
      // The first phrase tries again and tells.
      _opening = null;
    }
  });

  @override
  Future<void> tune() => _next(_tune);

  Future<void> _tune() async {
    if (_tuned || _draw == null) return;
    _tuned = true;
    try {
      if (_found.existsSync()) return;
      final n = Platform.numberOfProcessors;
      var best = _threads;
      var least = await _time(_draw!);
      for (final t in {2, 3, 4, if (n > 6) 6}) {
        if (t == _threads || t > n) continue;
        final s = await _net('vector_estimator', t);
        final ms = await _time(s);
        if (ms < least * 0.93) {
          least = ms;
          best = t;
          await _draw?.close();
          _draw = s;
        } else {
          await s.close();
        }
      }
      _threads = best;
      await _found.writeAsString('$best');
    } catch (_) {
      // It goes on as it was.
    }
  }

  /// One step over four seconds of nothing, the faster of two.
  Future<int> _time(OrtSession s) async {
    const cols = 58, letters = 50;
    final mine = <OrtValue>[];
    Future<OrtValue> of(int size, List<int> shape, double x) async {
      final v = await OrtValue.fromList(
        Float32List(size)..fillRange(0, size, x),
        shape,
      );
      mine.add(v);
      return v;
    }

    try {
      final x = {
        'noisy_latent': await of(_tall * cols, [1, _tall, cols], 0.1),
        'text_emb': await of(256 * letters, [1, 256, letters], 0.1),
        'style_ttl': await of(50 * 256, [1, 50, 256], 0.1),
        'text_mask': await of(letters, [1, 1, letters], 1),
        'latent_mask': await of(cols, [1, 1, cols], 1),
        'current_step': await of(1, [1], 0),
        'total_step': await of(1, [1], 8),
      };
      var best = 1 << 30;
      for (var i = 0; i < 3; i++) {
        final t = Stopwatch()..start();
        mine.add((await s.run(x)).values.first);
        if (i > 0) best = math.min(best, t.elapsedMilliseconds);
      }
      return best;
    } finally {
      for (final v in mine) {
        await v.dispose();
      }
    }
  }

  // Static: what is sent to an isolate must not hold this object, its queue
  // cannot be sent.
  static Future<List<int>> _readIndex(String path) => Isolate.run(
    () => (jsonDecode(File(path).readAsStringSync()) as List)
        .take(0x2100)
        .cast<int>()
        .toList(),
  );

  static Future<(Float32List, Float32List)> _readStyle(String path) =>
      Isolate.run(() {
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

  Future<void> _open() => _opening ??= () async {
    if (_found.existsSync()) {
      _threads =
          int.tryParse(_found.readAsStringSync().trim())?.clamp(1, 8) ??
          _threads;
    }
    Future<OrtSession> net(String name) => _net(name, _threads);
    _index = await _readIndex('${dir.path}/unicode_indexer.json');
    _length = await net('duration_predictor');
    _read = await net('text_encoder');
    _draw = await net('vector_estimator');
    _sound = await net('vocoder');
  }();

  Future<(OrtValue, OrtValue)> _style(String voice) async {
    if (_styles[voice] case final s?) return s;
    final path = '${dir.path}/$voice.json';
    final (a, b) = await _readStyle(path);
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
    String lang = 'ru',
  }) => _next(() => _say(text, voice, speed, steps, lang));

  Future<Float32List> _say(
    String text,
    String voice,
    double speed,
    int steps,
    String lang,
  ) async {
    try {
      await _open();
    } catch (_) {
      _opening = null;
      rethrow;
    }
    final (ttl, dp) = await _style(voice);
    final ids = speechIds(text, _index!, lang: lang);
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
  Future<void> close() => _next(_close);

  Future<void> _close() async {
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
