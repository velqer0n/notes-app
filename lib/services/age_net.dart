import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import '../core/avif.dart';
import '../data/ages.dart';
import '../data/photo_look.dart';
import 'extra_part.dart';
import 'voice_store.dart' show VoiceFile;

/// The networks behind «обычное / 16+ / 18+», on the phone and with no
/// internet. See models/README.md.
abstract class AgeNet {
  /// 1×448×448×3 numbers, blue first → a number for each sign.
  Future<Float32List> signs(Float32List px);

  /// 3×384×384 → ordinary, 16+, 18+ of a drawing.
  Future<Float32List> rating(Float32List px);

  /// 3×384×384 → how surely it is a drawing, 0…1.
  Future<double> drawn(Float32List px);

  /// 3×224×224 → how surely a photograph is not for all.
  Future<double> photo(Float32List px);

  /// 3×640×640 → the surest of each of [PhotoSigns.kinds].
  Future<List<double>> body(Float32List px);
  Future<void> close();
}

class OnnxAgeNet implements AgeNet {
  final Directory dir;
  OnnxAgeNet(this.dir);
  final _open = <String, OrtSession>{};

  Future<Float32List> _run(String name, Float32List px, List<int> shape) async {
    final s = _open[name] ??= await OnnxRuntime().createSession(
      '${dir.path}/$name.onnx',
      options: OrtSessionOptions(intraOpNumThreads: 4, useArena: false),
    );
    final x = await OrtValue.fromList(px, shape);
    Map<String, OrtValue>? r;
    try {
      r = await s.run({s.inputNames.first: x});
      final l = await r[s.outputNames.first]!.asFlattenedList();
      return l is Float32List ? l : Float32List.fromList(l.cast<double>());
    } finally {
      for (final v in [x, ...?r?.values]) {
        await v.dispose();
      }
    }
  }

  @override
  Future<Float32List> signs(Float32List px) =>
      _run('signs', px, const [1, 448, 448, 3]);
  @override
  Future<Float32List> rating(Float32List px) =>
      _run('rating', px, const [1, 3, 384, 384]);
  @override
  Future<double> drawn(Float32List px) async =>
      (await _run('drawn', px, const [1, 3, 384, 384]))[0];
  @override
  Future<double> photo(Float32List px) async =>
      (await _run('photo', px, const [1, 3, 224, 224]))[1];
  @override
  Future<List<double>> body(Float32List px) async {
    final r = await _run('body', px, const [1, 3, 640, 640]);
    // Four rows of places, then a row of guesses for each kind.
    final n = r.length ~/ (PhotoSigns.kinds + 4);
    return [
      for (var k = 4; k < PhotoSigns.kinds + 4; k++)
        Float32List.sublistView(r, k * n, (k + 1) * n).reduce(math.max),
    ];
  }

  @override
  Future<void> close() async {
    for (final s in _open.values) {
      await s.close();
    }
    _open.clear();
  }
}

const _here =
    'https://raw.githubusercontent.com/velqer0n/notes-app/'
    'b218ca08df97b7b2e54771ea77c8b77493a6d9b2/models/age';

/// Got once by a button, like the other parts.
class AgePart extends ExtraPart {
  AgePart._()
    : super(
        'age',
        'Фильтр 16+ и 18+',
        'Сам отличает обычные фото, видео и комиксы от 16+ и 18+. Работает '
            'на телефоне, ничего никуда не отправляет',
        const [
          VoiceFile(
            'signs.onnx',
            '$_here/signs.onnx',
            99299472,
            '03726e8dfd67da3e3752b3c4a325436135eec87253d802a33d2b58fb69f54126',
          ),
          VoiceFile(
            'rating.onnx',
            '$_here/rating.onnx',
            52256457,
            '58efb93a5f526b653dca92af9bb9482c4672f9e5287ceeef2ce85999a4af29e4',
          ),
          VoiceFile(
            'drawn.onnx',
            'https://huggingface.co/deepghs/anime_real_cls/resolve/'
                '097a6c1e9e62866a435810c883a45a7cb2c7077d/'
                'mobilenetv3_v1.4_dist/model.onnx',
            16821153,
            'c02d68cc7f56dbcbcd4f41a10df190385c1f963f22c4eefb8d162869800ed3b0',
          ),
          VoiceFile(
            'photo.onnx',
            'https://huggingface.co/OwenElliott/image-safety-classifier-s/'
                'resolve/68667681a0a99593d9d1abcc70d83b6a400e6406/onnx/'
                'image-safety-classifier-s.onnx',
            23701765,
            'fef443ed68ae25ed693b6fef9e456071692ed3963cff4168acb39c3de6f017e7',
          ),
          VoiceFile(
            'body.onnx',
            'https://huggingface.co/deepghs/nudenet_onnx/resolve/'
                '44956a0587943016350c7815f9e0dec089d45cae/320n.onnx',
            12150158,
            'c15d8273adad2d0a92f014cc69ab2d6c311a06777a55545f2c4eb46f51911f0f',
          ),
        ],
      );
  static final instance = AgePart._();

  /// Tests put their own here.
  @visibleForTesting
  static AgeNet Function(Directory dir)? make;

  AgeNet open() => (make ?? OnnxAgeNet.new)(dir!);
}

// -------------------------------------------------------------- pictures

/// The pictures of [bytes] to look at: one, or up to [frames] of a moving
/// one. Long strips keep enough points across. Empty: not a picture.
Future<List<Pixels>> agePictures(Uint8List bytes, {int frames = 4}) async {
  try {
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(await drawable(bytes)),
      getTargetSize: (w, h) {
        final long = math.max(w, h), short = math.min(w, h);
        // Of a strip the shorter side counts, within reason.
        final k = math.min(
          math.max(1400 / long, 600 / short),
          math.sqrt(12e6 / (w * h)),
        );
        return k >= 1
            ? const ui.TargetImageSize()
            : ui.TargetImageSize(
                width: math.max(1, (w * k).round()),
                height: math.max(1, (h * k).round()),
              );
      },
    );
    final out = <Pixels>[];
    try {
      final all = math.min(codec.frameCount, 80);
      final step = math.max(1, all ~/ frames);
      for (var i = 0; i < all && out.length < frames; i++) {
        final im = (await codec.getNextFrame()).image;
        if (i % step == 0) {
          final d = await im.toByteData();
          if (d != null) {
            out.add(Pixels(d.buffer.asUint8List(), im.width, im.height));
          }
        }
        im.dispose();
      }
    } finally {
      codec.dispose();
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// [p] without the black bars at its sides (a frame of a film, a
/// screenshot): they only take room from the picture.
Box withoutBars(Pixels p) {
  bool dark(int from, int step, int count) {
    var lit = 0;
    final skip = math.max(1, count ~/ 200);
    var seen = 0;
    for (var i = 0; i < count; i += skip) {
      final o = (from + i * step) * 4;
      seen++;
      if (p.rgba[o] + p.rgba[o + 1] + p.rgba[o + 2] > 60) lit++;
    }
    return lit * 50 <= seen;
  }

  var l = 0, t = 0, r = p.w, b = p.h;
  while (t < b && dark(t * p.w, 1, p.w)) {
    t++;
  }
  while (b > t && dark((b - 1) * p.w, 1, p.w)) {
    b--;
  }
  while (l < r && dark(l, p.w, p.h)) {
    l++;
  }
  while (r > l && dark(r - 1, p.w, p.h)) {
    r--;
  }
  // Nearly all of it is dark: that is the picture itself.
  if ((r - l) * (b - t) < p.w * p.h * 0.25) {
    return Box(0, 0, p.w.toDouble(), p.h.toDouble());
  }
  return Box(l.toDouble(), t.toDouble(), r.toDouble(), b.toDouble());
}

/// Much longer than wide or the other way: a chapter in one strip, a
/// panorama. Seen whole nothing can be made out.
bool isStrip(Box b) => math.max(b.w, b.h) > 2.6 * math.min(b.w, b.h);

/// The six parts a picture is looked at by: big enough to know what is on
/// them, over one another so that nothing falls on a cut.
List<Box> agePieces(Box b) {
  if (isStrip(b)) {
    final tall = b.h > b.w;
    final side = math.min(b.w, b.h), long = math.max(b.w, b.h);
    final one = math.min(long, side * 1.4);
    final n = math.min(16, ((long - one) / (one * 0.8)).ceil() + 1);
    return [
      for (var i = 0; i < n; i++)
        if (n == 1 ? 0.0 : (long - one) * i / (n - 1) case final at)
          tall
              ? Box(b.l, b.t + at, b.r, b.t + at + one)
              : Box(b.l + at, b.t, b.l + at + one, b.b),
    ];
  }
  final wide = b.w > b.h;
  final w = b.w * (wide ? 0.42 : 0.6), h = b.h * (wide ? 0.75 : 0.42);
  final cols = wide ? 3 : 2, rows = wide ? 2 : 3;
  return [
    for (var r = 0; r < rows; r++)
      for (var c = 0; c < cols; c++)
        if ((b.l + (b.w - w) * c / (cols - 1), b.t + (b.h - h) * r / (rows - 1))
            case (final x, final y))
          Box(x, y, x + w, y + h),
  ];
}

/// [box] of [p] in a white square, blue first, as `signs.onnx` wants it.
Float32List signsInput(Pixels p, Box box, {int side = 448}) {
  final k = side / math.max(box.w, box.h);
  final w = (box.w * k).round().clamp(1, side);
  final h = (box.h * k).round().clamp(1, side);
  final c = planes(p, box, w, h);
  final out = Float32List(side * side * 3)..fillRange(0, side * side * 3, 255);
  final x0 = (side - w) ~/ 2, y0 = (side - h) ~/ 2, n = w * h;
  for (var y = 0; y < h; y++) {
    var o = ((y + y0) * side + x0) * 3;
    for (var i = y * w; i < (y + 1) * w; i++, o += 3) {
      out[o] = c[2 * n + i] * 255;
      out[o + 1] = c[n + i] * 255;
      out[o + 2] = c[i] * 255;
    }
  }
  return out;
}

/// [box] of [p] at the corner of a black square, as `body.onnx` wants it.
Float32List bodyInput(Pixels p, Box box, {int side = 640}) {
  final k = side / math.max(box.w, box.h);
  final w = (box.w * k).round().clamp(1, side);
  final h = (box.h * k).round().clamp(1, side);
  final c = planes(p, box, w, h);
  final out = Float32List(3 * side * side);
  for (var ch = 0; ch < 3; ch++) {
    for (var y = 0; y < h; y++) {
      final from = (ch * h + y) * w;
      out.setRange((ch * side + y) * side, (ch * side + y) * side + w, c, from);
    }
  }
  return out;
}

// ----------------------------------------------------------------- looks

const _half = [0.5, 0.5, 0.5];

Future<Float32List> _plain(Pixels p, Box b, int side, {bool half = false}) =>
    Isolate.run(
      () => half
          ? planes(p, b, side, side, mean: _half, spread: _half)
          : planes(p, b, side, side, spread: const [1 / 255, 1 / 255, 1 / 255]),
    );

/// One look at [b] of [p].
Future<AgeGuess> _look(
  AgeNet net,
  Pixels p,
  Box b, {
  required double drawn,
  bool part = false,
}) async {
  final s = AgeSigns.of(
    await net.signs(await Isolate.run(() => signsInput(p, b))),
  );
  if (part) return ageOfPart(s, drawing: drawn >= 0.6);
  AgeGuess? g;
  // What is neither surely (3D, a photograph drawn over) is asked both ways.
  if (drawn < 0.6) {
    g = ageOf(
      s,
      photo: PhotoSigns(
        await net.photo(await _plain(p, b, 224)),
        await net.body(await Isolate.run(() => bodyInput(p, b))),
      ),
    );
    if (g.age == Age.adult) return g;
  }
  // A covered place on what is more of a photograph was judged as on one.
  if (drawn > 0.1 && !(g != null && s.isCovered)) {
    // The two do not agree: the user is asked.
    final d = ageOf(
      s,
      rating: await net.rating(await _plain(p, b, 384, half: true)),
    );
    g = g == null ? d : stricter(g, d);
  }
  return g!;
}

/// Too few points to be sure of anything.
const ageTiny = 160;

/// What [p] is. [parts]: looks at it piece by piece too, about seven times
/// as long and with fewer mistakes. A strip is always seen by pieces.
/// [go] is awaited between the looks and stops it with false.
Future<({AgeGuess guess, bool full})> agePicture(
  AgeNet net,
  Pixels p, {
  bool parts = false,
  AgeGuess? whole,
  Future<bool> Function()? go,
}) async {
  final b = await Isolate.run(() => withoutBars(p));
  final drawn = await net.drawn(
    await _plain(p, Box(0, 0, p.w + 0.0, p.h + 0.0), 384, half: true),
  );
  if (isStrip(b)) {
    final l = <AgeGuess>[];
    for (final x in agePieces(b)) {
      if (go != null && !await go()) break;
      l.add(await _look(net, p, x, drawn: drawn));
    }
    final light = l.any((g) => g.age == Age.teen);
    return (
      guess: withParts((
        age: light ? Age.teen : Age.ordinary,
        sure: l.isNotEmpty && l.where((g) => !g.sure).length * 4 <= l.length,
      ), l),
      full: true,
    );
  }
  var g = whole ?? await _look(net, p, b, drawn: drawn);
  if (g.age != Age.adult && math.max(p.w, p.h) <= ageTiny) {
    return (guess: (age: g.age, sure: false), full: true);
  }
  // Asked about or settled already: the parts would change nothing.
  if (!g.sure || g.age == Age.adult) return (guess: g, full: true);
  if (!parts) return (guess: g, full: false);
  final l = <AgeGuess>[];
  for (final x in agePieces(b)) {
    if (go != null && !await go()) return (guess: g, full: false);
    l.add(await _look(net, p, x, drawn: drawn, part: true));
    if (l.where((a) => a.age == Age.adult && a.sure).length >= 2) break;
  }
  g = withParts(g, l);
  return (guess: g, full: true);
}
