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

/// Parakeet 110M (NVIDIA, CC-BY-4.0): English alone, smaller and with fewer
/// mistakes in it than the one for many tongues.
class _EnglishNet implements SpeechNet {
  final OrtSession _s;
  _EnglishNet(this._s);

  static Future<_EnglishNet> open(File f) async =>
      _EnglishNet((await _OnnxNet.open(f))._s);

  @override
  Future<Float32List> hear(Float32List data, int columns) async {
    final x = await OrtValue.fromList(data, [1, 80, columns]);
    final n = await OrtValue.fromList(Int64List.fromList([columns]), [1]);
    try {
      final r = await _s.run({'audio_signal': x, 'length': n});
      try {
        return Float32List.fromList(
          (await r['logprobs']!.asFlattenedList()).cast<double>(),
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

/// SenseVoice (FunAudioLLM): Chinese, English and Japanese. Its answer is 25
/// thousand numbers for every step, so the likeliest is chosen by a small
/// network beside it and only that comes over.
class _ForeignNet implements SpeechNet {
  final OrtSession _s, _best;
  final int lang;
  _ForeignNet(this._s, this._best, this.lang);

  static const langs = {'zh': 3, 'en': 4, 'ja': 11};

  static Future<_ForeignNet> open(File f, String lang) async {
    final b = File('${f.parent.path}/best.onnx');
    if (!await b.exists()) {
      final d = await rootBundle.load('assets/say/best.onnx');
      await b.writeAsBytes(Uint8List.sublistView(d));
    }
    final o = OnnxRuntime();
    final s = await o.createSession(
      f.path,
      options: OrtSessionOptions(
        intraOpNumThreads: (Platform.numberOfProcessors ~/ 2).clamp(1, 4),
        useArena: false,
      ),
    );
    return _ForeignNet(s, await o.createSession(b.path), langs[lang] ?? 0);
  }

  @override
  Future<Float32List> hear(Float32List data, int columns) async {
    final had = <OrtValue>[];
    Future<OrtValue> of(Object l, List<int> shape) async {
      final v = await OrtValue.fromList(l, shape);
      had.add(v);
      return v;
    }

    Future<OrtValue> one(int n) => of(Int32List.fromList([n]), [1]);
    try {
      final r = await _s.run({
        'x': await of(data, [1, columns, data.length ~/ columns]),
        'x_length': await one(columns),
        'language': await one(lang),
        // Numbers as numbers, with full stops.
        'text_norm': await one(14),
      });
      had.addAll(r.values);
      final b = await _best.run({'logits': r['logits']!});
      had.addAll(b.values);
      return Float32List.fromList([
        for (final n in await b['best']!.asFlattenedList())
          (n as num).toDouble(),
      ]);
    } finally {
      for (final v in had) {
        await v.dispose();
      }
    }
  }

  @override
  Future<void> close() async {
    await _s.close();
    await _best.close();
  }
}

/// «Голос в текст»: the network is got once by a button (GigaAM v3, MIT) and
/// works without the internet; no sound leaves the phone.
class SpeechStore extends ChangeNotifier {
  /// '' Russian, 'en' English, 'other' Chinese and Japanese: each got by
  /// itself.
  final String kind;
  bool get foreign => kind == 'other';
  SpeechStore._([this.kind = '']);
  static final instance = SpeechStore._();
  static final english = SpeechStore._('en');
  static final others = SpeechStore._('other');
  static final all = [instance, english, others];

  /// The one that hears [lang].
  static SpeechStore of(String lang) => switch (lang) {
    'ru' => instance,
    'en' => english,
    _ => others,
  };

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

  @visibleForTesting
  static List<VoiceFile> otherFiles = const [
    VoiceFile(
      'speech.onnx',
      '$_sense/model.int8.onnx',
      239233841,
      'c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51',
    ),
    VoiceFile(
      'letters.txt',
      '$_sense/tokens.txt',
      315894,
      'f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc',
    ),
  ];
  @visibleForTesting
  static List<VoiceFile> englishFiles = const [
    VoiceFile(
      'speech.onnx',
      '$_parakeet/model.int8.onnx',
      131652171,
      '9177a9146cf32ee0cc8152276ef95116f312018d316be37ccf57f7efea81fc1a',
    ),
    VoiceFile(
      'letters.txt',
      '$_parakeet/tokens.txt',
      9953,
      '450e56bd2f036fe5b6aa821865838cc5aa9d8b0106134ce9a9ba0664abe6cd10',
    ),
  ];
  static const _parakeet =
      'https://huggingface.co/VocaHQ/'
      'sherpa-onnx-nemo-parakeet-tdt-ctc-110m-en-int8/resolve/'
      '43869f73831659dd8b0ccee617ee42474b7aa974';
  static const _sense =
      'https://huggingface.co/csukuangfj/'
      'sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/'
      '2365baeacb507f821a0c8120fcee3d484dba7a07';
  List<VoiceFile> get parts => switch (kind) {
    '' => files,
    'en' => englishFiles,
    _ => otherFiles,
  };
  String get title => switch (kind) {
    '' => 'Русская речь',
    'en' => 'Английская речь',
    _ => 'Китайская и японская речь',
  };

  /// Made anew for each sound: 215 MB are not kept in memory for nothing.
  @visibleForTesting
  static Future<SpeechNet> Function(File)? make;

  Directory? dir;
  bool ready = false;
  WorkTask? task;
  bool get loading => task?.running ?? false;
  int get bytes => parts.fold(0, (a, f) => a + f.size);

  Future<void> look(PlatformServices s) async {
    final d = dir = Directory(
      '${(await s.appDir()).path}/speech${kind.isEmpty ? '' : '_$kind'}',
    );
    ready = true;
    for (final f in parts) {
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
      parts,
      title,
      done: 'Готово: $title, можно переводить голос в текст',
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
    String? norm,
    bool english,
  ) => Isolate.run(() {
    // Shorter for the other one: its answer is a hundred times as wide.
    final most = norm == null ? 20 : 10;
    final part = x.read(from, most * speechRate + 1);
    final end = quietEnd(part, from: most ~/ 2, to: most);
    final slice = Float32List.sublistView(part, 0, end);
    final f = isSilent(slice)
        ? (data: Float32List(0), columns: 0)
        : english
        ? englishFeatures(slice)
        : norm == null
        ? speechFeatures(slice)
        : foreignFeatures(slice, norm);
    return (end: end, data: f.data, columns: f.columns);
  });

  /// What is said in [sound] (or a video). Null: there is no sound in it, or
  /// it was stopped. [lang]: what is spoken, '' = by itself.
  Future<List<Spoken>?> hear(
    PlatformServices s,
    File sound, {
    String lang = '',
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
        kind.isNotEmpty
            ? await File('${dir!.path}/letters.txt').readAsString()
            : await rootBundle.loadString(
                'assets/say/speech.txt',
                cache: false,
              ),
      );
      final norm = foreign
          ? await rootBundle.loadString('assets/say/hear.txt', cache: false)
          : null;
      net =
          await (make ??
              switch (kind) {
                '' => _OnnxNet.open,
                'en' => _EnglishNet.open,
                _ => (f) => _ForeignNet.open(f, lang),
              })(File('${dir!.path}/speech.onnx'));
      final out = <Spoken>[];
      var at = 0;
      while (at < x.length) {
        if (stop()) return null;
        progress?.call(at / x.length);
        final got = await _slice(x, at, norm, kind == 'en');
        if (got.columns >= 10) {
          final p = await net.hear(got.data, got.columns);
          final start = Duration(milliseconds: at * 1000 ~/ speechRate);
          out.addAll(
            foreign
                ? readBest(
                    [for (final n in p.skip(foreignSkip)) n.toInt()],
                    letters,
                    blank: 0,
                    step: foreignStep,
                    start: start,
                  )
                : readLetters(
                    p,
                    letters,
                    step: kind == 'en'
                        ? englishStep
                        : const Duration(milliseconds: 40),
                    start: start,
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
