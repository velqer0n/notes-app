import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:notty/data/page_text.dart';
import 'package:notty/data/photo_look.dart' show Pixels;
import 'package:notty/services/comic_words.dart';
import 'package:notty/services/extra_part.dart';
import 'package:notty/services/light_translator.dart';
import 'package:notty/services/net_gate.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/services/text_eyes.dart';

/// Bubbles drawn on a page are read on Android by the real networks.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = GatedHttp();

  Future<Pixels> page(List<String> said, {bool upright = false}) async {
    const w = 1100, h = 1500;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec)..drawColor(const Color(0xFFCCCCCC), BlendMode.src);
    for (final (i, s) in said.indexed) {
      final t = TextPainter(
        text: TextSpan(
          text: upright ? s.split('').join('\n') : s,
          style: const TextStyle(
            color: Color(0xFF000000),
            fontSize: 40,
            height: 1.15,
          ),
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout();
      final at = upright
          ? Offset(150.0 + 300 * i, 200)
          : Offset(200, 150.0 + 380 * i);
      c.drawRRect(
        RRect.fromRectAndRadius(
          (at & t.size).inflate(45),
          const Radius.circular(60),
        ),
        Paint()..color = const Color(0xFFFFFFFF),
      );
      t.paint(c, at);
    }
    final im = await rec.endRecording().toImage(w, h);
    final b = await im.toByteData();
    return Pixels(b!.buffer.asUint8List(), w, h);
  }

  testWidgets('pages in four languages', (t) async {
    final s = RealPlatformServices();
    expect(await ExtraPart.pages.install(s), true);
    final eyes = OnnxTextEyes(ExtraPart.pages.dir!);
    for (final (said, up) in [
      (['Where is my hat?\nI left it here', 'The rain will\nstop soon'], false),
      (['Где моя шляпа?\nЯ оставил её здесь', 'Дождь скоро\nкончится'], false),
      (['私の帽子はどこですか', '雨はもうすぐ止む'], false),
      (['私の帽子はどこですか', '雨はもうすぐ止む'], true),
      (['我的帽子在哪里', '雨很快就会停'], false),
    ]) {
      final p = await page(said, upright: up);
      final w = Stopwatch()..start();
      final b = blocksOf(await readPage(eyes, p));
      final got = [for (final x in b) x.text];
      debugPrint('translate: page ${w.elapsedMilliseconds} ms: $got');
      expect(got.toSet(), {for (final x in said) x.replaceAll('\n', ' ')});
    }
    await eyes.close();
  }, timeout: const Timeout(Duration(minutes: 10)));

  testWidgets('a page all the way into Russian', (t) async {
    final s = RealPlatformServices();
    await t.pumpWidget(const SizedBox());
    expect(await ExtraPart.pages.install(s), true);
    for (final (from, said, up) in [
      ('en', ['Where is my hat?\nI left it here'], false),
      ('ja', ['私の帽子はどこですか'], true),
    ]) {
      expect(await LightPart(lightWays(from, 'ru')).install(s), true);
      final maker = WordsMaker.open(s)!.on(s);
      final l = await maker.read(await page(said, upright: up));
      expect(l.length, 1);
      expect(l.single.on, true);
      expect(WordsMaker.langOf(l), from);
      await maker.translate(l, from: from, to: 'ru');
      debugPrint('translate: page $from-ru: ${l.single.out}');
      expect(l.single.out.toLowerCase(), contains('шляп'));
      await maker.close();
    }
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('shut, nothing is got', (t) async {
    NetGate.instance.closed = true;
    await expectLater(
      RealPlatformServices().fetchText('https://github.com'),
      throwsA(isA<OfflineException>()),
    );
    NetGate.instance.closed = false;
    expect(
      await RealPlatformServices().fetchText('https://github.com'),
      isNotEmpty,
    );
  });
}
