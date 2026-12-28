import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:cryptography/dart.dart';
import 'package:flutter/foundation.dart';

import 'background_work.dart';
import 'platform_services.dart';

/// One of the voices that read aloud.
class VoiceInfo {
  final String id;
  final String name;
  final bool her;
  final String about;
  const VoiceInfo(this.id, this.name, this.her, this.about);
}

/// A file of the voices: where from, how big, and its fingerprint.
class VoiceFile {
  final String name;
  final String url;
  final int size;
  final String sha;
  const VoiceFile(this.name, this.url, this.size, this.sha);
}

/// The voices kept on the phone: got once by a button, never changed by an
/// update of the app, not in the copies (they can be got again).
class VoiceStore extends ChangeNotifier {
  VoiceStore._();
  static final instance = VoiceStore._();

  static const _small =
      'https://huggingface.co/csukuangfj2/'
      'sherpa-onnx-supertonic-3-tts-int8-2026-05-11/resolve/'
      'cca5a0e6c96e1d2c720986bf7e75fcc81dee3ae4';
  static const _own =
      'https://huggingface.co/Supertone/supertonic-3/resolve/'
      '3cadd1ee6394adea1bd021217a0e650ede09a323';

  static const voices = [
    VoiceInfo('F1', 'Вера', true, 'женский, спокойный'),
    VoiceInfo('F2', 'Алиса', true, 'женский, ниже среднего'),
    VoiceInfo('F3', 'Марта', true, 'женский, выразительный'),
    VoiceInfo('F4', 'Юна', true, 'женский, высокий и ровный'),
    VoiceInfo('F5', 'Соня', true, 'женский, самый низкий'),
    VoiceInfo('M1', 'Роман', false, 'мужской, высокий и живой'),
    VoiceInfo('M2', 'Глеб', false, 'мужской, низкий'),
    VoiceInfo('M3', 'Марк', false, 'мужской, средний и ровный'),
    VoiceInfo('M4', 'Тимур', false, 'мужской, средний и живой'),
    VoiceInfo('M5', 'Лев', false, 'мужской, низкий и ровный'),
  ];
  static VoiceInfo? info(String id) =>
      voices.where((v) => v.id == id).firstOrNull;

  /// What all the voices speak with.
  @visibleForTesting
  static List<VoiceFile> base = const [
    VoiceFile(
      'duration_predictor.onnx',
      '$_own/onnx/duration_predictor.onnx',
      3700147,
      'c3eb91414d5ff8a7a239b7fe9e34e7e2bf8a8140d8375ffb14718b1c639325db',
    ),
    VoiceFile(
      'unicode_indexer.json',
      '$_own/onnx/unicode_indexer.json',
      277676,
      '9bf7346e43883a81f8645c81224f786d43c5b57f3641f6e7671a7d6c493cb24f',
    ),
    VoiceFile(
      'text_encoder.onnx',
      '$_small/text_encoder.int8.onnx',
      36416150,
      'c7befd5ea8c3119769e8a6c1486c4edc6a3bc8365c67621c881bbb774b9902ff',
    ),
    VoiceFile(
      'vector_estimator.onnx',
      '$_small/vector_estimator.int8.onnx',
      78400833,
      '20cd86fa5c6effedfda0e7cffe5b0569ca401c440a0c3a1d72bf39286c0db3fd',
    ),
    VoiceFile(
      'vocoder.onnx',
      '$_small/vocoder.int8.onnx',
      25991073,
      'e923d60f53f95eb1ce235f1dc33ec56d9c057823c96fa6f8acf98f32b0da6152',
    ),
  ];

  @visibleForTesting
  static List<VoiceFile> own = [
    for (final (id, size, sha) in const [
      (
        'F1',
        292046,
        'bbdec6ee00231c2c742ad05483df5334cab3b52fda3ba38e6a07059c4563dbc2',
      ),
      (
        'F2',
        292423,
        '7c722c6a72707b1a77f035d67f0d1351ba187738e06f7683e8c72b1df3477fc6',
      ),
      (
        'F3',
        290794,
        '12f6ef2573baa2defa1128069cb59f203e3ab67c92af77b42df8a0e3a2f7c6ab',
      ),
      (
        'F4',
        291808,
        'c2fa764c1225a76dfc3e2c73e8aa4f70d9ee48793860eb34c295fff01c2e032b',
      ),
      (
        'F5',
        291479,
        '45966e73316415626cf41a7d1c6f3b4c70dbc1ba2bee5c1978ef0ce33244fc8d',
      ),
      (
        'M1',
        291748,
        'e35604687f5d23694b8e91593a93eec0e4eca6c0b02bb8ed69139ab2ea6b0a5b',
      ),
      (
        'M2',
        292055,
        'b76cbf62bac707c710cf0ae5aba5e31eea1a6339a9734bfae33ab98499534a50',
      ),
      (
        'M3',
        290198,
        'ea1ac35ccb91b0d7ecad533a2fbd0eec10c91513d8951e3b25fbba99954e159b',
      ),
      (
        'M4',
        291522,
        'ca8eefad4fcd989c9379032ff3e50738adc547eeb5e221b82593a6d7b3bac303',
      ),
      (
        'M5',
        291469,
        'dd22b92740314321f8ae11c5e87f8dd60d060f15dd3a632b5adf77f471f77af2',
      ),
    ])
      VoiceFile('$id.json', '$_own/voice_styles/$id.json', size, sha),
  ];

  Directory? dir;
  bool _base = false;

  /// The common part is here: the voices can speak.
  bool get hasBase => _base;

  /// Voices on the phone.
  Set<String> have = {};
  bool get ready => _base && have.isNotEmpty;

  /// Those here, a woman's or a man's; in the order of [voices].
  List<String> of({required bool her}) => [
    for (final v in voices)
      if (v.her == her && have.contains(v.id)) v.id,
  ];

  /// [voice] itself, or the nearest one there is.
  String? orOther(String voice, {bool? her}) {
    if (have.contains(voice)) return voice;
    final like = her ?? info(voice)?.her ?? true;
    return of(her: like).firstOrNull ?? of(her: !like).firstOrNull;
  }

  /// Of one voice alone, without the common part.
  static int sizeOf(String id) =>
      own.where((f) => f.name == '$id.json').firstOrNull?.size ?? 0;
  static int get baseSize => base.fold(0, (a, f) => a + f.size);

  /// Bytes on the phone.
  Future<int> size() async {
    var n = 0;
    final d = dir;
    if (d == null || !await d.exists()) return 0;
    await for (final f in d.list()) {
      if (f is File) n += await f.length();
    }
    return n;
  }

  Future<void> look(PlatformServices s) async {
    final d = dir = Directory('${(await s.appDir()).path}/voices');
    Future<bool> here(VoiceFile f) async {
      final x = File('${d.path}/${f.name}');
      return await x.exists() && await x.length() == f.size;
    }

    _base = true;
    for (final f in base) {
      if (!await here(f)) _base = false;
    }
    have = {
      for (final f in own)
        if (await here(f)) f.name.replaceFirst('.json', ''),
    };
    notifyListeners();
  }

  /// What is being got now.
  WorkTask? task;
  bool get loading => task?.running ?? false;

  static Future<bool> _whole(File f, VoiceFile want) async {
    if (!await f.exists() || await f.length() != want.size) return false;
    final path = f.path;
    final sha = await Isolate.run(() async {
      final sink = const DartSha256().newHashSink();
      await File(path).openRead().forEach(sink.add);
      sink.close();
      final h = await sink.hash();
      return h.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    });
    return sha == want.sha;
  }

  /// Gets the voices [ids], and the common part if it is not here yet. It
  /// goes on where it was cut off.
  Future<bool> install(PlatformServices s, List<String> ids) async {
    if (loading) return false;
    await look(s);
    final want = [
      if (!_base) ...base,
      for (final f in own)
        if (ids.contains(f.name.replaceFirst('.json', '')) &&
            !have.contains(f.name.replaceFirst('.json', '')))
          f,
    ];
    return getFiles(
      s,
      dir!,
      want,
      'Голоса для чтения',
      done: 'Голоса на месте',
      begun: (t) {
        task = t;
        notifyListeners();
      },
      look: () => look(s),
    );
  }

  /// Downloads [want] into [d] as a work of its own, called [title]; each
  /// file is checked, a cut off one goes on where it was.
  static Future<bool> getFiles(
    PlatformServices s,
    Directory d,
    List<VoiceFile> want,
    String title, {
    required String done,
    required void Function(WorkTask) begun,
    required Future<void> Function() look,
  }) async {
    if (want.isEmpty) return true;
    await d.create(recursive: true);
    final all = want.fold(0, (a, f) => a + f.size);
    final work = BackgroundWork.instance;
    var stop = false;
    final t = work.start(s, title, onStop: () => stop = true);
    begun(t);
    String mb(int n) => (n / 1048576).toStringAsFixed(n < 10485760 ? 1 : 0);
    Future<void> end(String result, {bool failed = false}) async {
      work.finish(t, result: result, failed: failed);
      await look();
    }

    try {
      final free = await s.freeSpace();
      if (free != null && free < all + 100 * 1048576) {
        await end(
          'Мало места: нужно ${mb(all)} МБ, свободно ${mb(free)} МБ',
          failed: true,
        );
        return false;
      }
      var got = 0;
      for (final f in want) {
        final target = File('${d.path}/${f.name}');
        if (!await _whole(target, f)) {
          await s.download(
            f.url,
            target,
            onProgress: (n, _) => work.update(
              t,
              line: '${mb(got + n)} из ${mb(all)} МБ',
              progress: (got + n) / all,
            ),
            cancelled: () => stop,
          );
          if (stop) break;
          if (!await _whole(target, f)) {
            await target.delete();
            await end(
              'Файл дошёл испорченным — попробуйте ещё раз',
              failed: true,
            );
            return false;
          }
        }
        got += f.size;
      }
      await end(stop ? 'Остановлено. Продолжится с этого места' : done);
      return !stop;
    } catch (_) {
      if (stop) {
        await end('Остановлено. Продолжится с этого места');
      } else {
        await end('Не вышло — проверьте интернет', failed: true);
      }
      return false;
    }
  }

  Future<void> remove(PlatformServices s, String id) async {
    final f = File('${dir!.path}/$id.json');
    if (await f.exists()) await f.delete();
    await look(s);
  }

  /// Everything, the common part too: gives the memory of the phone back.
  Future<void> removeAll(PlatformServices s) async {
    final d = dir;
    if (d != null && await d.exists()) await d.delete(recursive: true);
    await look(s);
  }

  @visibleForTesting
  void reset() {
    dir = null;
    _base = false;
    have = {};
    task = null;
  }
}
