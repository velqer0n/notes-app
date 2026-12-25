import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import '../data/speech_text.dart';
import 'background_work.dart';
import 'platform_services.dart';
import 'voice_store.dart';

/// The network that hears: numbers of a slice in, a row for each 40 ms out.
abstract class SpeechNet {
  Future<Float32List> hear(Float32List data, int columns);
  Future<void> close();
}

class _OnnxNet implements SpeechNet {
  final OrtSession _s;
  _OnnxNet(this._s);

  static Future<_OnnxNet> open(File f) async => _OnnxNet(
    await OnnxRuntime().createSession(
      f.path,
      options: OrtSessionOptions(
        intraOpNumThreads: (Platform.numberOfProcessors ~/ 2).clamp(1, 4),
        useArena: false,
      ),
    ),
  );

  @override
  Future<Float32List> hear(Float32List data, int columns) async {
    final x = await OrtValue.fromList(data, [1, 64, columns]);
    final n = await OrtValue.fromList(Int64List.fromList([columns]), [1]);
    try {
      final r = await _s.run({'features': x, 'feature_lengths': n});
      final out = r['log_probs']!;
      try {
        return Float32List.fromList(
          (await out.asFlattenedList()).cast<double>(),
        );
      } finally {
        for (final v in r.values) {
          await v.dispose();
        }
      }
    } finally {
      await x.dispose();
      await n.dispose();
    }
  }

  @override
  Future<void> close() => _s.close();
}

/// «Голос в текст»: the network is got once by a button (GigaAM v3, MIT) and
/// works without the internet; no sound leaves the phone.
class SpeechStore extends ChangeNotifier {
  SpeechStore._();
  static final instance = SpeechStore._();

  @visibleForTesting
  static List<VoiceFile> files = const [
    VoiceFile(
      'speech.onnx',
      'https://huggingface.co/csukuangfj/'
          'sherpa-onnx-nemo-ctc-punct-giga-am-v3-russian-2025-12-16/resolve/'
          '4fb5407ff028a69fec516cdf4c10fac9ddea7c16/model.int8.onnx',
      224893661,
      'd5fea8df94263c285e54b21e5774b707c707192d3bdbeffd7b1eb07fb6743b35',
    ),
  ];

  /// Made anew for each sound: 215 MB are not kept in memory for nothing.
  @visibleForTesting
  static Future<SpeechNet> Function(File)? make;

  Directory? dir;
  bool ready = false;
  WorkTask? task;
  bool get loading => task?.running ?? false;
  static int get bytes => files.fold(0, (a, f) => a + f.size);

  Future<void> look(PlatformServices s) async {
    final d = dir = Directory('${(await s.appDir()).path}/speech');
    ready = true;
    for (final f in files) {
      final x = File('${d.path}/${f.name}');
      if (!await x.exists() || await x.length() != f.size) ready = false;
    }
    notifyListeners();
  }

  /// Bytes on the phone, a part of the file too.
  Future<int> size() async {
    var n = 0;
    final d = dir;
    if (d == null || !await d.exists()) return 0;
    await for (final f in d.list()) {
      if (f is File) n += await f.length();
    }
    return n;
  }

  Future<bool> install(PlatformServices s) async {
    if (loading) return false;
    await look(s);
    if (ready) return true;
    return VoiceStore.getFiles(
      s,
      dir!,
      files,
      'Голос в текст',
      done: 'Готово, можно переводить голос в текст',
      begun: (t) {
        task = t;
        notifyListeners();
      },
      look: () => look(s),
    );
  }

  Future<void> remove(PlatformServices s) async {
    final d = dir;
    if (d != null && await d.exists()) await d.delete(recursive: true);
    await look(s);
  }

  /// On its own, so that nothing of the screen is sent to the isolate.
  static Future<({int end, Float32List data, int columns})> _slice(
    RawSound x,
    int from,
  ) => Isolate.run(() {
    final part = x.read(from, 20 * speechRate + 1);
    final end = quietEnd(part);
    final slice = Float32List.sublistView(part, 0, end);
    final f = isSilent(slice)
        ? (data: Float32List(0), columns: 0)
        : speechFeatures(slice);
    return (end: end, data: f.data, columns: f.columns);
  });

  /// What is said in [sound] (or a video). Null: there is no sound in it, or
  /// it was stopped.
  Future<List<Spoken>?> hear(
    PlatformServices s,
    File sound, {
    void Function(double)? progress,
    bool Function()? stopped,
  }) async {
    bool stop() => stopped?.call() ?? false;
    final raw = File(
      '${(await s.tempDir()).path}/hear_'
      '${DateTime.now().microsecondsSinceEpoch}.raw',
    );
    SpeechNet? net;
    try {
      final r = await s.soundDecode(sound.path, raw);
      if (r == null || stop()) return null;
      final x = RawSound.of(raw, r.rate, r.channels);
      final letters = speechLetters(
        await rootBundle.loadString('assets/say/speech.txt', cache: false),
      );
      net = await (make ?? _OnnxNet.open)(File('${dir!.path}/speech.onnx'));
      final out = <Spoken>[];
      var at = 0;
      while (at < x.length) {
        if (stop()) return null;
        progress?.call(at / x.length);
        final got = await _slice(x, at);
        if (got.columns >= 10) {
          final p = await net.hear(got.data, got.columns);
          out.addAll(
            readLetters(
              p,
              letters,
              start: Duration(milliseconds: at * 1000 ~/ speechRate),
            ),
          );
        }
        at += got.end;
      }
      progress?.call(1);
      return out;
    } finally {
      await net?.close();
      if (await raw.exists()) await raw.delete();
    }
  }

  @visibleForTesting
  void reset() {
    dir = null;
    ready = false;
    task = null;
  }
}
