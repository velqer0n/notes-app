import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:notty/data/sayable.dart';
import 'package:notty/data/speech.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/services/read_aloud.dart';
import 'package:notty/services/voice_engine.dart';
import 'package:notty/services/voice_store.dart';

// The real voices on a phone: they are downloaded, open, and speak.
// `flutter test integration_test/voice_test.dart -d …`

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('a phrase is said by a woman and by a man', () async {
    final s = RealPlatformServices();
    final store = VoiceStore.instance;
    final got = await store.install(s, ['F1', 'M1']);
    debugPrint('voice: got $got, ${await store.size()} bytes');
    expect(got, isTrue);
    expect(store.ready, isTrue);
    final r = ReadAloud.instance;
    for (final voice in ['F1', 'M1', 'F1']) {
      final t = Stopwatch()..start();
      final wav = await r.makeWav(
        sayable('— Стой! Уже 21:30, — сказала Лена и пошла дальше.', const {}),
        voice,
        VoiceRole(voice),
      );
      final x = wav.buffer.asInt16List(44);
      final seconds = x.length / 44100;
      var sum = 0.0, top = 0;
      for (final v in x) {
        sum += v * v;
        top = math.max(top, v.abs());
      }
      final loud = math.sqrt(sum / x.length);
      debugPrint(
        'voice: $voice ${seconds.toStringAsFixed(1)} s in '
        '${t.elapsedMilliseconds} ms, loud ${loud.round()}, top $top',
      );
      expect(seconds, inInclusiveRange(2.0, 9.0));
      expect(loud, greaterThan(300));
    }
    await r.reset();
    // The best number of threads is found once, and it speaks after that.
    final e = ReadAloud.makeEngine(store.dir!);
    await e.warm();
    for (final steps in [5, 5]) {
      final t = Stopwatch()..start();
      final x = await e.say('Ве\u0301жливая. ', 'F1', steps: steps);
      debugPrint('voice: ${x.length / 44100} s in ${t.elapsedMilliseconds} ms');
      expect(trimmed(x, 44100).length, inInclusiveRange(15000, 120000));
      t.reset();
      await e.tune();
      final n = File('${store.dir!.path}/threads.txt').readAsStringSync();
      debugPrint('voice: $n threads, found in ${t.elapsedMilliseconds} ms');
    }
    await e.close();
    await store.removeAll(s);
    expect(store.ready, isFalse);
  }, timeout: const Timeout(Duration(minutes: 15)));
}
