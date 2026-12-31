import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import '../core/avif.dart';
import '../data/photo_look.dart';
import 'background_work.dart';
import 'platform_services.dart';
import 'voice_store.dart' show VoiceFile, VoiceStore;

/// Three small networks that know drawn characters, on the phone and with
/// no internet: one tells a drawing from a photograph, one finds heads, one
/// says what a face looks like. Photographs of people are never compared:
/// the first one stops them.
abstract class DrawnNet {
  static const eye = 384;

  /// How surely 3×384×384 numbers are a drawing, 0…1.
  Future<double> drawn(Float32List px);

  /// Guesses of heads on 3×[h]×[w] numbers: 5 rows.
  Future<Float32List> heads(Float32List px, int w, int h);

  /// What the face on 3×384×384 numbers looks like: 768 numbers.
  Future<Float32List> look(Float32List px);
  Future<void> close();
}

class OnnxDrawnNet implements DrawnNet {
  final Directory dir;

  /// Looks at faces with the heavier network, wrong less often.
  final bool fine;
  OnnxDrawnNet(this.dir, {this.fine = false});
  final _open = <String, OrtSession>{};

  Future<Float32List> _run(String name, Float32List px, int w, int h) async {
    final s = _open[name] ??= await OnnxRuntime().createSession(
      '${dir.path}/$name.onnx',
      options: OrtSessionOptions(intraOpNumThreads: 4, useArena: false),
    );
    final x = await OrtValue.fromList(px, [1, 3, h, w]);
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
  Future<double> drawn(Float32List px) async =>
      (await _run('drawn', px, DrawnNet.eye, DrawnNet.eye))[0];
  @override
  Future<Float32List> heads(Float32List px, int w, int h) =>
      _run('head', px, w, h);
  @override
  Future<Float32List> look(Float32List px) =>
      _run(fine ? 'look_fine' : 'look', px, DrawnNet.eye, DrawnNet.eye);

  @override
  Future<void> close() async {
    for (final s in _open.values) {
      await s.close();
    }
    _open.clear();
  }
}

/// [bytes] of a picture as pixels, its longer side [most] at the most.
Future<Pixels?> pixelsOf(Uint8List bytes, {int most = 1400}) async {
  try {
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(await drawable(bytes)),
      getTargetSize: (w, h) {
        final k = most / math.max(w, h);
        return k >= 1
            ? const ui.TargetImageSize()
            : ui.TargetImageSize(
                width: math.max(1, (w * k).round()),
                height: math.max(1, (h * k).round()),
              );
      },
    );
    final frame = await codec.getNextFrame();
    final im = frame.image;
    final data = await im.toByteData();
    final p = data == null
        ? null
        : Pixels(data.buffer.asUint8List(), im.width, im.height);
    im.dispose();
    codec.dispose();
    return p;
  } catch (_) {
    return null;
  }
}

/// Drawn faces of [p]: where (in shares of its sides) and how they look.
/// Null when [p] is a photograph.
Future<List<(Box, Int8List)>?> drawnFaces(DrawnNet net, Pixels p) async {
  const eye = DrawnNet.eye;
  const half = [0.5, 0.5, 0.5];
  final whole = Box(0, 0, p.w.toDouble(), p.h.toDouble());
  final all = await Isolate.run(
    () => planes(p, whole, eye, eye, mean: half, spread: half),
  );
  if (await net.drawn(all) < 0.6) return null;
  final k = 640 / math.max(p.w, p.h);
  final w = math.max(32, (p.w * k / 32).round() * 32);
  final h = math.max(32, (p.h * k / 32).round() * 32);
  final small = await Isolate.run(() => planes(p, whole, w, h));
  final raw = await net.heads(small, w, h);
  final out = <(Box, Int8List)>[];
  for (final (b, _) in headsFrom(raw, raw.length ~/ 5, w, h).take(12)) {
    final at = Box(
      (b.l * p.w).clamp(0, p.w - 1),
      (b.t * p.h).clamp(0, p.h - 1),
      (b.r * p.w).clamp(1, p.w).toDouble(),
      (b.b * p.h).clamp(1, p.h).toDouble(),
    );
    // Too few points to tell one from another.
    if (at.w < 24 || at.h < 24) continue;
    final (a, c) = await Isolate.run(
      () => (
        planes(p, at, eye, eye, mean: half, spread: half),
        planes(
          p,
          at,
          eye,
          eye,
          mean: const [0.48145466, 0.4578275, 0.40821073],
          spread: const [0.26862954, 0.26130258, 0.27577711],
        ),
      ),
    );
    // A photograph pasted into a drawing.
    if (await net.drawn(a) < 0.6) continue;
    out.add((b, packLook(await net.look(c))));
  }
  return out;
}

/// The networks on the phone: got once by a button, like the voices.
class DrawnStore extends ChangeNotifier {
  DrawnStore._();
  static final instance = DrawnStore._();

  /// Tests put their own here.
  @visibleForTesting
  static DrawnNet Function(Directory dir)? make;

  @visibleForTesting
  static List<VoiceFile> files = const [
    VoiceFile(
      'drawn.onnx',
      'https://huggingface.co/deepghs/anime_real_cls/resolve/'
          '097a6c1e9e62866a435810c883a45a7cb2c7077d/'
          'mobilenetv3_v1.4_dist/model.onnx',
      16821153,
      'c02d68cc7f56dbcbcd4f41a10df190385c1f963f22c4eefb8d162869800ed3b0',
    ),
    VoiceFile(
      'head.onnx',
      'https://huggingface.co/deepghs/anime_head_detection/resolve/'
          '06604feee81983792a57c21081e539c0ae229833/'
          'head_detect_v2.0_n/model.onnx',
      12104715,
      '69b069d15c9b97e0d7e6db33ac1c3fd480b1be67b078922c29beacfac81ad9ac',
    ),
    VoiceFile(
      'look.onnx',
      'https://raw.githubusercontent.com/velqer0n/notes-app/'
          '096a9043874b52b958e57166bfe48a76b6183694/models/look.onnx',
      45134010,
      'eb4c4d965899e810dc7886854389bbb175c0fef9fc37565c3b5dbfceb70b101f',
    ),
  ];

  /// In place of the last of [files]: see models/README.md.
  static const _fine = VoiceFile(
    'look_fine.onnx',
    'https://raw.githubusercontent.com/velqer0n/notes-app/'
        '5495ea73dfdce47edb8d2f5bb787d9664f419c4f/models/look_fine.onnx',
    102670735,
    'b64cdae9a531a0abe019b8f4f988cfa04d66e807af150cfd5cd5762efc65f9fc',
  );
  static List<VoiceFile> _want({required bool fine}) => fine
      ? [
          for (final f in files)
            if (f.name != 'look.onnx') f,
          _fine,
        ]
      : files;

  Directory? dir;
  bool ready = false;

  /// The «exact» one is on the phone.
  bool fine = false;
  WorkTask? task;
  bool get loading => task?.running ?? false;
  static int sizeOf({required bool fine}) =>
      _want(fine: fine).fold(0, (a, f) => a + f.size);

  Future<void> look(PlatformServices s) async {
    final d = dir = Directory('${(await s.appDir()).path}/drawn');
    Future<bool> here(List<VoiceFile> l) async {
      for (final f in l) {
        final x = File('${d.path}/${f.name}');
        if (!await x.exists() || await x.length() != f.size) return false;
      }
      return true;
    }

    fine = await here(_want(fine: true));
    ready = fine || await here(files);
    notifyListeners();
  }

  /// Gets one of the two; the other goes once this one is whole.
  Future<bool> install(PlatformServices s, {bool fine = false}) async {
    if (loading) return false;
    await look(s);
    final ok = await VoiceStore.getFiles(
      s,
      dir!,
      _want(fine: fine),
      'Распознавание персонажей',
      done: 'Распознавание на месте',
      begun: (t) {
        task = t;
        notifyListeners();
      },
      look: () => look(s),
    );
    if (ok) {
      final other = File('${dir!.path}/${fine ? 'look' : 'look_fine'}.onnx');
      if (await other.exists()) await other.delete();
      await look(s);
    }
    return ok;
  }

  Future<void> remove(PlatformServices s) async {
    final d = dir;
    if (d != null && await d.exists()) await d.delete(recursive: true);
    await look(s);
  }

  DrawnNet open() => make?.call(dir!) ?? OnnxDrawnNet(dir!, fine: fine);
}
