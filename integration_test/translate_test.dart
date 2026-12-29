import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:notty/data/translate_text.dart';
import 'package:notty/services/light_translator.dart';
import 'package:notty/services/net_gate.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/services/smart_translator.dart';

/// The real networks on Android: got, unpacked, every language into every
/// other. Needs the network for the files only.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // As in the app: every file comes through the gate.
  HttpOverrides.global = GatedHttp();

  // The real model of the smart one is 3 GB, more than the emulator has: a
  // small one shows that the engine itself is in the app and works.
  testWidgets('the engine of the smart one', (t) async {
    final s = RealPlatformServices();
    final f = File('${(await s.appDir()).path}/small.gguf');
    await s.download(
      'https://huggingface.co/unsloth/SmolLM2-135M-Instruct-GGUF/resolve/main/'
      'SmolLM2-135M-Instruct-Q4_K_M.gguf',
      f,
      onProgress: (_, _) {},
      cancelled: () => false,
    );
    final engine = s.smartTranslator!;
    for (var i = 0; i < 2; i++) {
      final w = Stopwatch()..start();
      final r = await engine.answer(
        f,
        'Say in one sentence what the sun is.',
        most: 40,
      );
      debugPrint('smart: ${w.elapsedMilliseconds} ms: $r');
      expect(r.trim(), isNotEmpty);
      // The memory is given back, and it opens again.
      await engine.close();
    }
    expect(phoneMemory()!.all, greaterThan(1 << 29));
    await f.delete();
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('any language into any other', (t) async {
    final s = RealPlatformServices();
    await t.pumpWidget(const SizedBox());
    final engine = s.lightTranslator!;
    const said = {
      'ru': 'Где моя шляпа?',
      'en': 'Where is my hat?',
      'ja': '私の帽子はどこですか？',
      'zh': '我的帽子在哪里？',
    };
    for (final from in translateLangs.keys) {
      for (final to in translateLangs.keys) {
        if (from == to) continue;
        final part = LightPart(lightWays(from, to));
        expect(await part.install(s), true, reason: '$from-$to');
        final w = Stopwatch()..start();
        final r = await engine.translate(part.dir!, part.ways, [said[from]!]);
        debugPrint('translate: $from-$to ${w.elapsedMilliseconds} ms: $r');
        expect(guessLang(r.single), to);
      }
    }
  }, timeout: const Timeout(Duration(minutes: 15)));
}
