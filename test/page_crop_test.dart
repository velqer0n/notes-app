import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notty/ui/manga/manga_page.dart';

/// A page 400×600 with a figure in the middle over [back].
Future<ui.Image> page(Paint back, {Rect? figure}) {
  final rec = ui.PictureRecorder();
  Canvas(rec)
    ..drawRect(const Rect.fromLTWH(0, 0, 400, 600), back)
    ..drawRect(
      figure ?? const Rect.fromLTWH(60, 200, 280, 200),
      Paint()..color = const Color(0xFF884422),
    );
  return rec.endRecording().toImage(400, 600);
}

void main() {
  const whole = Rect.fromLTWH(0, 0, 1, 1);

  testWidgets('a sky and a night are no margins, paper is', (t) async {
    await t.runAsync(() async {
      for (final c in const [0xFFD8ECFA, 0xFFE8D0E0, 0xFF203040]) {
        expect(
          await contentOf(await page(Paint()..color = Color(c))),
          whole,
          reason: c.toRadixString(16),
        );
      }
      // From pale to darker, as skies are.
      final sky = Paint()
        ..shader = ui.Gradient.linear(Offset.zero, const Offset(0, 600), const [
          Color(0xFFFFFFFF),
          Color(0xFFB0D0F0),
        ]);
      expect((await contentOf(await page(sky))).height, greaterThan(0.85));

      for (final c in const [0xFFFFFFFF, 0xFFF2EAD8, 0xFF000000]) {
        final r = await contentOf(
          await page(
            Paint()..color = Color(c),
            figure: const Rect.fromLTRB(30, 50, 370, 550),
          ),
        );
        expect(r.top, closeTo(50 / 600, 0.02));
        expect(r.bottom, closeTo(550 / 600, 0.02));
        expect(r.left, closeTo(30 / 400, 0.03));
      }
      // However much is empty, no more than an eighth is cut.
      final r = await contentOf(
        await page(Paint()..color = const Color(0xFFFFFFFF)),
      );
      expect(r.height, greaterThan(0.74));
    });
  });
}
