import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:notty/data/translate_text.dart';
import 'package:notty/services/light_translator.dart';
import 'package:notty/services/net_gate.dart';
import 'package:notty/services/platform_services.dart';

/// The real networks on Android: got, unpacked, every language into every
/// other. Needs the network for the files only.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // As in the app: every file comes through the gate.
  HttpOverrides.global = GatedHttp();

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
