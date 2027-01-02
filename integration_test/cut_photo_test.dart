import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:notty/services/platform_services.dart';

/// Every pixel of its own colour.
img.Image _photo(int w, int h) {
  final m = img.Image(width: w, height: h);
  for (final p in m) {
    p.setRgb(p.x * 7 % 256, p.y * 11 % 256, (p.x * p.y) % 256);
  }
  return m;
}

/// The most any pixel differs, and by how much.
int _differs(img.Image a, img.Image b) {
  expect((a.width, a.height), (b.width, b.height));
  var most = 0;
  for (final p in a) {
    final q = b.getPixel(p.x, p.y);
    for (final d in [p.r - q.r, p.g - q.g, p.b - q.b]) {
      if (d.abs() > most) most = d.abs().toInt();
    }
  }
  return most;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final s = RealPlatformServices();

  Future<img.Image> cut(
    Uint8List b, {
    Rect crop = const Rect.fromLTWH(0, 0, 1, 1),
    int turns = 0,
    bool flip = false,
  }) async {
    final f = await s.cutPhoto(b, crop: crop, turns: turns, flip: flip);
    expect(f, isNotNull);
    final bytes = await f!.readAsBytes();
    await s.discardPicked(f);
    expect(File(f.path).existsSync(), isFalse);
    return img.decodeImage(bytes)!;
  }

  testWidgets('a piece of a photo is what it was, dot for dot', (_) async {
    final m = _photo(400, 300);
    final png = img.encodePng(m);
    expect(
      _differs(
        await cut(png, crop: const Rect.fromLTRB(0.1, 0.2, 0.6, 0.9)),
        img.copyCrop(m, x: 40, y: 60, width: 200, height: 210),
      ),
      0,
    );
    // Turned, then mirrored, then cut.
    for (var t = 0; t < 4; t++) {
      for (final flip in [false, true]) {
        var w = t == 0 ? m.clone() : img.copyRotate(m, angle: 90 * t);
        if (flip) w = img.flipHorizontal(w);
        expect(
          _differs(
            await cut(
              png,
              crop: const Rect.fromLTRB(0.1, 0.2, 0.6, 0.9),
              turns: t,
              flip: flip,
            ),
            img.copyCrop(
              w,
              x: (w.width * 0.1).round(),
              y: (w.height * 0.2).round(),
              width: (w.width * 0.5).round(),
              height: (w.height * 0.7).round(),
            ),
          ),
          0,
          reason: 'turns $t, flip $flip',
        );
      }
    }
  });

  testWidgets('a JPEG that asks to be turned is, and stays as big', (_) async {
    for (var how = 1; how <= 8; how++) {
      final m = img.Image(width: 5000, height: 64);
      for (final p in m) {
        // Left half red, its top dark.
        final k = p.y < 32 ? 90 : 220;
        p.setRgb(p.x < 2500 ? k : 0, 0, p.x < 2500 ? 0 : k);
      }
      m.exif.imageIfd.orientation = how;
      final jpg = img.encodeJpg(m, quality: 100);
      final want = img.bakeOrientation(img.decodeJpg(jpg)!);
      final got = await cut(jpg);
      // Two decoders differ by a hair; a wrong turn would by hundreds.
      var wrong = 0;
      expect((got.width, got.height), (want.width, want.height));
      for (final p in want) {
        if ((p.r - got.getPixel(p.x, p.y).r).abs() > 12) wrong++;
      }
      expect(wrong, lessThan(want.width * want.height ~/ 50), reason: '$how');
    }
  });

  testWidgets('what is no photo gives nothing', (_) async {
    expect(await s.cutPhoto(Uint8List(40)), isNull);
  });
}
