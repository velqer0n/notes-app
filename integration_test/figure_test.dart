import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:notty/data/ages.dart';
import 'package:notty/editor/figure_cut.dart';
import 'package:notty/services/age_net.dart';
import 'package:notty/services/extra_part.dart';

import 'web_test.dart' as web;

// The real network on a phone: it opens, answers, and cuts a plain figure.
// `flutter test integration_test/figure_test.dart -d …`

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('a figure is cut out by a rough outline', () async {
    // Got as the app gets it, each file from where it says.
    final dir = await Directory.systemTemp.createTemp('figure');
    final web = HttpClient();
    for (final f in ExtraPart.cut.files) {
      final r = await (await web.getUrl(Uri.parse(f.url))).close();
      await r.pipe(File('${dir.path}/${f.name}').openWrite());
      expect(await File('${dir.path}/${f.name}').length(), f.size);
    }
    web.close();
    const w = 960, h = 720;
    final rnd = math.Random(5);
    final px = Uint8List(w * h * 4);
    bool body(int x, int y) {
      final hx = x - 480, hy = y - 230, bx = (x - 480) / 130;
      final by = (y - 460) / 180;
      return hx * hx + hy * hy < 90 * 90 || bx * bx + by * by < 1;
    }

    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final n = rnd.nextInt(12);
        px.setAll(
          (y * w + x) * 4,
          body(x, y)
              ? [210 + n, 70 + n, 60 + n, 255]
              : [90 + n + y ~/ 12, 130 + n, 170 + n, 255],
        );
      }
    }
    final c = FigureCutter(OnnxFigureNet(dir), px, w, h);
    for (var round = 0; round < 2; round++) {
      final t = Stopwatch()..start();
      final m = await c.outline(const [
        (0.33, 0.12),
        (0.67, 0.14),
        (0.7, 0.92),
        (0.32, 0.94),
      ]);
      debugPrint('figure: outline $round ${t.elapsedMilliseconds} ms');
      var both = 0, any = 0;
      for (var i = 0; i < m.a.length; i++) {
        final a = m.a[i] > 127, b = body(i % w, i ~/ w);
        if (a && b) both++;
        if (a || b) any++;
      }
      debugPrint('figure: alike ${both / any}');
      expect(both / any, greaterThan(0.9));
    }
    await c.close();
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('the networks of the age filter open and answer', () async {
    final dir = await Directory.systemTemp.createTemp('age');
    final web = HttpClient();
    await Future.wait([
      for (final f in AgePart.instance.files)
        () async {
          final r = await (await web.getUrl(Uri.parse(f.url))).close();
          await r.pipe(File('${dir.path}/${f.name}').openWrite());
          expect(await File('${dir.path}/${f.name}').length(), f.size);
        }(),
    ]);
    web.close();
    // A sky over a field: nothing that anyone would mind.
    const w = 900, h = 1200;
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    void box(double t, double b, int colour) => c.drawRect(
      ui.Rect.fromLTRB(0, t, w.toDouble(), b),
      ui.Paint()..color = ui.Color(colour),
    );
    box(0, 700, 0xFF7FB4E8);
    box(700, 1200, 0xFF5E9B4B);
    c.drawCircle(
      const ui.Offset(650, 220),
      90,
      ui.Paint()..color = const ui.Color(0xFFFFE680),
    );
    final img = await rec.endRecording().toImage(w, h);
    final png = (await img.toByteData(format: ui.ImageByteFormat.png))!;
    final p = (await agePictures(png.buffer.asUint8List())).single;
    final net = OnnxAgeNet(dir);
    // At a glance twice, then piece by piece.
    for (var round = 0; round < 3; round++) {
      final t = Stopwatch()..start();
      final r = await agePicture(net, p, parts: round == 2);
      debugPrint(
        'age: round $round ${t.elapsedMilliseconds} ms '
        '${r.guess.age.name} ${r.guess.sure} ${r.full}',
      );
      expect(r.guess.age, Age.ordinary);
      expect(r.full, round == 2);
    }
    await net.close();
  }, timeout: const Timeout(Duration(minutes: 8)));

  // The browser window needs a phone too.
  web.main();
}
