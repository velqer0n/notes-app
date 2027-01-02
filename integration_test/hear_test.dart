import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:notty/data/speech.dart';
import 'package:notty/data/speech_text.dart' show spokenText;
import 'package:notty/services/net_gate.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/services/read_aloud.dart';
import 'package:notty/services/speech_store.dart';
import 'package:notty/services/voice_store.dart';

/// What a voice of the app says in English and Japanese is heard back by the
/// network of that tongue.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = GatedHttp();

  test('what was said is heard', () async {
    final s = RealPlatformServices();
    expect(await VoiceStore.instance.install(s, ['F1']), isTrue);
    for (final store in [SpeechStore.english, SpeechStore.others]) {
      expect(await store.install(s), isTrue);
    }
    Future<String> heard(File f, String lang) async {
      final w = Stopwatch()..start();
      final r = spokenText(
        (await SpeechStore.of(lang).hear(s, f, lang: lang))!,
      );
      debugPrint('hear: $lang ${w.elapsedMilliseconds} ms: $r');
      return r.toLowerCase();
    }

    final dir = await s.tempDir();
    Future<String> said(String say, String lang) async {
      final wav = await ReadAloud.instance.makeWav(
        say,
        'F1',
        VoiceRole('F1'),
        lang: lang,
      );
      final x = wav.buffer.asInt16List(44);
      var top = 0;
      for (final v in x) {
        top = math.max(top, v.abs());
      }
      debugPrint('hear: made ${x.length / 44100} s, top $top, of: $say');
      final f = File('${dir.path}/made.wav');
      await f.writeAsBytes(wav);
      return heard(f, lang);
    }

    expect(
      await said('Good morning. Where is the railway station?', 'en'),
      contains('station'),
    );
    // People, recorded: what the network's own makers try it on.
    for (final (lang, want) in [('zh', '早上'), ('ja', '中学')]) {
      final f = File('${dir.path}/$lang.wav');
      await s.download(
        'https://huggingface.co/csukuangfj/'
        'sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/'
        '2365baeacb507f821a0c8120fcee3d484dba7a07/test_wavs/$lang.wav',
        f,
        onProgress: (_, _) {},
        cancelled: () => false,
      );
      expect(await heard(f, lang), contains(want));
    }
    // The voice itself in Japanese.
    expect(await said('おはようございます。駅はどこですか。', 'ja'), isNotEmpty);
    await said('うちの中学は弁当制で、持っていけない場合は、パンを買います。', 'ja');
    expect(await said('私の名前は田中です。東京に住んでいます。', 'ja'), isNotEmpty);
    await ReadAloud.instance.reset();
  }, timeout: const Timeout(Duration(minutes: 15)));
}
