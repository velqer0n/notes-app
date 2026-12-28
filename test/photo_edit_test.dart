import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/editor/editor_widgets.dart';
import 'package:notty/editor/photo_edit.dart';
import 'package:notty/editor/photo_paint.dart';
import 'package:notty/editor/smart_cut.dart';

const src = Size(400, 200);

/// A red disc on a noisy blue ground.
(Uint8List, bool Function(int, int)) disc(int w, int h) {
  final rnd = math.Random(3);
  final px = Uint8List(w * h * 4);
  bool on(int x, int y) {
    final dx = x - w * 0.5, dy = y - h * 0.5;
    return dx * dx + dy * dy < h * h * 0.09;
  }

  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = (y * w + x) * 4, n = rnd.nextInt(30);
      if (on(x, y)) {
        px.setAll(i, [200 + n, 40 + n, 40, 255]);
      } else {
        px.setAll(i, [30 + n, 60 + n, 150 + n, 255]);
      }
    }
  }
  return (px, on);
}

void main() {
  test('a rough outline finds the figure itself', () {
    const w = 300, h = 200;
    final (px, on) = disc(w, h);
    // A square well around the disc.
    final m = smartCut(px, w, h, const [
      (0.25, 0.1),
      (0.75, 0.1),
      (0.75, 0.9),
      (0.25, 0.9),
    ]);
    var wrong = 0;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        if ((m.a[y * w + x] > 127) != on(x, y)) wrong++;
      }
    }
    // The square alone is wrong by 40 % of the disc's own size and more.
    expect(wrong, lessThan(w * h * 0.005));
  });

  test('by hand: exactly the line, brush adds and rubs out', () {
    final m = CutMask(100, 100);
    fillPolygon(m, const [(10, 10), (50, 10), (50, 50), (10, 50)]);
    expect(m.a.where((v) => v > 127).length, 1600);
    expect(m.bounds, (10, 10, 50, 50));
    strokeMask(m, 80, 80, 80, 80, 8, add: true);
    expect(m.a[80 * 100 + 80], 255);
    strokeMask(m, 30, 30, 30, 30, 8, add: false);
    expect(m.a[30 * 100 + 30], 0);
    expect(m.a[12 * 100 + 12], 255);
  });

  test('turns, mirrors and tilts keep pointing at the same places', () {
    // Where a point of the photo lies in what is kept, 0…1.
    Offset at(PhotoEdit e, Offset p) {
      final f = e.frameSize(src), q = PhotoEdit.mapPoint(e.matrix(src), p);
      return Offset(
        (q.dx / f.width - e.crop.left) / e.crop.width,
        (q.dy / f.height - e.crop.top) / e.crop.height,
      );
    }

    void near(Offset a, Offset b) {
      expect(a.dx, closeTo(b.dx, 1e-3));
      expect(a.dy, closeTo(b.dy, 1e-3));
    }

    const p = Offset(150, 60);
    for (final e in [
      const PhotoEdit(crop: Rect.fromLTRB(0.1, 0.2, 0.6, 0.9)),
      const PhotoEdit(crop: Rect.fromLTRB(0.1, 0.2, 0.6, 0.9), tilt: 11),
      const PhotoEdit(tilt: 7, tall: 0.5, wide: -0.3, turns: 1),
      const PhotoEdit(flip: true, tilt: -9, wide: 0.4, turns: 3),
    ]) {
      final was = at(e, p);
      final r = at(e.turnedRight(), p);
      near(r, Offset(1 - was.dy, was.dx));
      near(at(e.mirrored(), p), Offset(1 - was.dx, was.dy));
      near(
        at(e.turnedRight().turnedRight().turnedRight().turnedRight(), p),
        was,
      );
      // And back from the screen to the photo.
      final m = e.matrix(src);
      near(PhotoEdit.unmapPoint(m, PhotoEdit.mapPoint(m, p)), p);
      // No empty corners however it is tilted.
      final f = e.frameSize(src);
      for (final c in [
        Offset.zero,
        Offset(f.width, 0),
        Offset(0, f.height),
        Offset(f.width, f.height),
      ]) {
        final q = PhotoEdit.unmapPoint(m, c);
        expect(q.dx, inInclusiveRange(-1, src.width + 1));
        expect(q.dy, inInclusiveRange(-1, src.height + 1));
      }
    }
  });

  test('four corners become a straight picture', () {
    const q = [
      Offset(0.2, 0.1),
      Offset(0.8, 0.2),
      Offset(0.9, 0.9),
      Offset(0.1, 0.8),
    ];
    for (final turns in [0, 1, 2, 3]) {
      final e = PhotoEdit(quad: q, turns: turns);
      final f = e.frameSize(src), m = e.matrix(src);
      final to = [
        Offset.zero,
        Offset(f.width, 0),
        Offset(f.width, f.height),
        Offset(0, f.height),
      ];
      for (var i = 0; i < 4; i++) {
        final p = Offset(q[i].dx * src.width, q[i].dy * src.height);
        final got = PhotoEdit.mapPoint(m, p);
        expect((got - to[(i + turns) % 4]).distance, lessThan(1e-6));
        expect((PhotoEdit.unmapPoint(m, got) - p).distance, lessThan(1e-6));
      }
    }
    expect(PhotoEdit.fitQuad(q), isTrue);
    expect(PhotoEdit.fitQuad([q[1], q[0], q[2], q[3]]), isFalse);
    final back = PhotoEdit.fromJson(
      jsonDecode(
        jsonEncode(
          const PhotoEdit(
            quad: q,
            field: 0.5,
            fieldBlur: false,
            exact: Size(100, 200),
          ).toJson(),
        ),
      ) as Map,
    );
    expect(back.quad, q);
    expect((back.field, back.fieldBlur), (0.5, false));
    expect(back.exact, const Size(100, 200));
    expect(back.isPlain, isFalse);
  });

  test('fields around the whole photo, and a size asked for', () {
    // 400 × 200 in a square: fields above and below.
    const e = PhotoEdit(field: 1);
    expect(e.outSize(src), const Size(400, 400));
    expect(
      e.inner(src, const Size(400, 400)),
      const Rect.fromLTWH(0, 100, 400, 200),
    );
    final big = e.copyWith(exact: () => const Size(1000, 1000));
    expect(big.outSize(src), const Size(1000, 1000));
    // Asked for another proportion than there is: of no use any more.
    expect(big.copyWith(field: () => null).outSize(src), const Size(400, 200));
  });

  test('a proportion is exact, inside the photo', () {
    const e = PhotoEdit(crop: Rect.fromLTRB(0.7, 0.1, 1, 0.9));
    for (final r in [1.0, 2 / 3, 16 / 9, 9 / 16]) {
      final c = e.cropFor(r, src);
      expect(c.width * 400 / (c.height * 200), closeTo(r, 1e-6));
      expect(c.left, greaterThanOrEqualTo(0));
      expect(c.right, lessThanOrEqualTo(1 + 1e-9));
      expect(c.bottom, lessThanOrEqualTo(1 + 1e-9));
    }
  });

  test('curves pass through their points and never swing past', () {
    final plain = curveTable(const []);
    expect(plain[77], 77);
    final t = curveTable(const [Offset(0.25, 0.1), Offset(0.75, 0.9)]);
    expect(t[64], closeTo(26, 2));
    expect(t[191], closeTo(230, 2));
    for (var i = 1; i < 256; i++) {
      expect(t[i], greaterThanOrEqualTo(t[i - 1]));
    }
  });

  test('a spot takes the look of what is around it', () {
    const w = 120, h = 80;
    final px = Uint8List(w * h * 4);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final spot = math.pow(x - 60, 2) + math.pow(y - 40, 2) < 25;
        px.setAll((y * w + x) * 4, spot ? [0, 0, 0, 255] : [180, x, 90, 255]);
      }
    }
    healSpots(px, w, h, const [(0.5, 1 / 3, 7 / 120)]);
    final i = (40 * w + 60) * 4;
    expect(px[i], closeTo(180, 4));
    expect(px[i + 1], closeTo(60, 14));
  });

  test('every change survives being written down', () {
    final m = CutMask(20, 10);
    m.a[33] = 200;
    final e = PhotoEdit(
      turns: 3,
      flip: true,
      tilt: 4.5,
      tall: 0.2,
      wide: -0.1,
      crop: const Rect.fromLTRB(0.1, 0.2, 0.8, 0.9),
      ratio: 1,
      round: true,
      mask: m,
      backdrop: Backdrop.photo,
      backPhoto: 'x',
      look: const Look(
        tones: {Tone.warm: 0.4},
        filter: 'Кино',
        strength: 0.7,
        curves: [
          [Offset(0.2, 0.3)],
          [],
          [],
          [],
        ],
        onlyHue: 0.3,
      ),
      spots: const [Spot(0.3, 0.2, bright: 0.5)],
      heals: const [(0.1, 0.2, 0.01)],
      layers: const [
        Layer(LayerKind.pen, points: [Offset(0.1, 0.2), Offset(0.3, 0.4)]),
        Layer(LayerKind.text, text: 'Да', at: Offset(0.5, 0.5), angle: 1),
        Layer(LayerKind.photo, photo: 'y', mirrored: true, opacity: 0.5),
      ],
      frame: 0.1,
      corners: 0.3,
    );
    final back = PhotoEdit.fromJson(jsonDecode(jsonEncode(e.toJson())) as Map);
    expect(jsonEncode(back.toJson()), jsonEncode(e.toJson()));
    expect(back.mask!.a[33], 200);
    expect(back.photos, {'x', 'y'});
    expect(const PhotoEdit().isPlain, isTrue);
    expect(back.isPlain, isFalse);
  });

  test('the saved picture: size, see-through parts, colours', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final (px, _) = disc(200, 100);
    late Image img;
    await Future(() async {
      final b = await ImmutableBuffer.fromUint8List(px);
      final d = ImageDescriptor.raw(
        b,
        width: 200,
        height: 100,
        pixelFormat: PixelFormat.rgba8888,
      );
      img = (await (await d.instantiateCodec()).getNextFrame()).image;
    });
    final r = await PhotoRenderer.open(img);
    Future<List<int>> at(PhotoEdit e, int x, int y, {Size? size}) async {
      final out = await r.render(e);
      if (size != null) {
        expect(Size(out.width.toDouble(), out.height.toDouble()), size);
      }
      final d = (await out.toByteData(
        format: ImageByteFormat.rawStraightRgba,
      ))!;
      final i = (y * out.width + x) * 4;
      return [for (var k = 0; k < 4; k++) d.getUint8(i + k)];
    }

    const e = PhotoEdit();
    expect(
      (await at(e, 100, 50, size: const Size(200, 100)))[0],
      greaterThan(190),
    );
    expect(
      (await at(e.turnedRight(), 50, 100, size: const Size(100, 200)))[0],
      greaterThan(190),
    );
    final cut = CutMask(200, 100);
    fillPolygon(cut, const [(70, 20), (130, 20), (130, 80), (70, 80)]);
    final c = e.copyWith(mask: () => cut);
    expect((await at(c, 5, 5))[3], 0);
    expect((await at(c, 100, 50))[3], 255);
    final green = c.copyWith(
      backdrop: Backdrop.color,
      backColor: const Color(0xFF00FF00),
    );
    expect(await at(green, 5, 5), [0, 255, 0, 255]);
    final gray = await at(e.copyWith(look: const Look(filter: 'Ч/Б')), 100, 50);
    expect((gray[0] - gray[2]).abs(), lessThan(3));
    expect((await at(e.copyWith(round: true), 1, 1))[3], 0);
    final light = await at(
      e.copyWith(look: const Look(tones: {Tone.bright: 0.6})),
      10,
      10,
    );
    expect(light[2], greaterThan((await at(e, 10, 10))[2] + 15));
    final field = e.copyWith(field: () => 1, fieldBlur: false);
    expect(await at(field, 100, 10, size: const Size(200, 200)), [
      255,
      255,
      255,
      255,
    ]);
    expect((await at(field, 100, 100))[2], lessThan(250));
    final soft = await at(field.copyWith(fieldBlur: true), 100, 10);
    expect(soft[3], 255);
    expect(soft[0], lessThan(250));
    r.dispose();
  });

  test('names of copies', () {
    expect(editedName('Фото 3', ['Фото 3']), 'Фото 3 (2)');
    expect(editedName('Бой.mp4', ['Бой.mp4', 'Бой (2).mp4']), 'Бой (3).mp4');
    expect(editedName('Бой (2).jpg', [], ext: '.webp'), 'Бой (2).webp');
  });
}
