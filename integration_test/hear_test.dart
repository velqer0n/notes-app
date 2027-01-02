import 'dart:io';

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
/// network of other tongues.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = GatedHttp();

  test('what was said is heard', () async {
    final s = RealPlatformServices();
    expect(await VoiceStore.instance.install(s, ['F1']), isTrue);
    final store = SpeechStore.others;
    expect(await store.install(s), isTrue);
    for (final (lang, say, want) in [
      ('en', 'Good morning. Where is the railway station?', 'station'),
      ('ja', 'おはようございます。駅はどこですか。', '駅'),
    ]) {
      final wav = await ReadAloud.instance.makeWav(
        say,
        'F1',
        VoiceRole('F1'),
        lang: lang,
      );
      final f = File('${(await s.tempDir()).path}/$lang.wav');
      await f.writeAsBytes(wav);
      final w = Stopwatch()..start();
      final r = await store.hear(s, f, lang: lang);
      debugPrint('hear: $lang ${w.elapsedMilliseconds} ms: ${spokenText(r!)}');
      expect(spokenText(r).toLowerCase(), contains(want));
    }
    await ReadAloud.instance.reset();
  }, timeout: const Timeout(Duration(minutes: 15)));
}
