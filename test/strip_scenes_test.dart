import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/strip_scenes.dart';

/// A strip [w] wide: true rows are drawn, false are white; cut into pages.
List<StripRows> strip(List<(bool, int)> rows, List<int> pages, {int w = 100}) {
  final all = [for (final (d, n) in rows) ...List.filled(n, d)];
  expect(pages.reduce((a, b) => a + b), all.length);
  final out = <StripRows>[];
  var y = 0;
  for (final h in pages) {
    final b = Uint8List(w * h * 4);
    for (var i = 0; i < h; i++) {
      for (var x = 0; x < w; x++) {
        final v = all[y + i] && x > 5 && x < 95
            ? (x ~/ 10).isEven
                  ? 20
                  : 190
            : 255;
        final o = (i * w + x) * 4;
        b[o] = b[o + 1] = b[o + 2] = v;
        b[o + 3] = 255;
      }
    }
    out.add(readRows(b, w, h));
    y += h;
  }
  return out;
}

int rowsOf(ScenePlan p) => p.pages.fold(0, (a, x) => a + x.height);

void main() {
  test('a picture cut in two is whole again, good borders stay', () {
    // Pictures: 40–240, 280–480, 520–720. Cut at 260 (well) and 600 (badly).
    final l = strip(
      [
        (false, 40), (true, 200), (false, 40), (true, 200), //
        (false, 40), (true, 200), (false, 40),
      ],
      [260, 340, 160],
    );
    expect(tornAfter(l), [1]);
    final p = planScenes(l);
    expect(p.bad, [1]);
    expect(p.torn, 0);
    expect(rowsOf(p), 760, reason: 'nothing is lost');
    expect(p.same(0, l), 0, reason: 'the first page is not touched');
    expect([for (final x in p.pages) x.height], [260, 240, 260]);
    // Its second half was the top of page 3.
    expect(p.pages[2].parts, [
      (page: 1, top: 240, rows: 100, height: 100),
      (page: 2, top: 0, rows: 160, height: 160),
    ]);
    expect(p.placeOf(2, 10), (2, 110.0));
    expect(p.placeOf(1, 10), (1, 10.0));
  });

  test('every picture a page, a bubble goes with the nearer one', () {
    final l = strip(
      [
        (false, 30), (true, 200), (false, 20), (true, 15), //
        (false, 70), (true, 200), (false, 30),
      ],
      [300, 265],
    );
    final p = planScenes(l, mode: SceneMode.scenes);
    expect(p.pages, hasLength(2));
    expect(p.pages.first.height, 300, reason: 'the picture and its bubble');
    expect(rowsOf(p), 565);
  });

  test('long empty places are made short, the drawn stays', () {
    final l = strip([(true, 200), (false, 300), (true, 200)], [350, 350]);
    final p = planScenes(l, mode: SceneMode.scenes, gapMost: 0.35);
    expect(p.dropped, 265);
    expect(rowsOf(p), 435);
    // A place in what was left out is at the nearest that stayed.
    final (page, y) = p.placeOf(0, 340);
    expect((page, y.round()), (0, 216));
  });

  test('a picture longer than a page may be is parted, and it is said', () {
    final l = strip([(true, 6000)], [1500, 1500, 1500, 1500]);
    final p = planScenes(l);
    expect(p.bad, [0, 1, 2]);
    expect(p.torn, greaterThan(0));
    expect(rowsOf(p), 6000);
    expect(p.pages.every((x) => x.height <= 2000), isTrue);
  });

  test('pages that begin something else are not joined', () {
    // Two dark pages end and begin with other things.
    StripRows page(int shade) {
      final b = Uint8List(100 * 200 * 4);
      for (var i = 0; i < b.length; i += 4) {
        final x = (i ~/ 4) % 100;
        b[i] = b[i + 1] = b[i + 2] = (x ~/ 25).isEven == (shade == 0)
            ? 240
            : 10;
        b[i + 3] = 255;
      }
      return readRows(b, 100, 200);
    }

    expect(tornAfter([page(0), page(1)]), isEmpty);
    expect(tornAfter([page(0), page(0)]), [0]);
  });

  test('pages of other widths come to one', () {
    final a = strip([(false, 20), (true, 180)], [200]);
    final b = strip([(true, 40), (false, 20), (true, 40)], [100], w: 100);
    final wide = StripRows(
      200,
      100,
      b.single.busy,
      b.single.tone,
      b.single.first,
      b.single.last,
    );
    final p = planScenes([...a, wide]);
    expect(p.width, 100);
    expect(rowsOf(p), 250, reason: 'the wide page is half as tall');
    expect(planScenes(const []).pages, isEmpty);
  });

  test('the whole picture under the finger, over two pages', () {
    final l = strip(
      [(false, 40), (true, 200), (false, 40), (true, 200), (false, 40)],
      [400, 120],
    );
    final s = sceneAt(l, 0, 350);
    expect(s.parts, [
      (page: 0, top: 278, rows: 122, height: 122),
      (page: 1, top: 0, rows: 82, height: 82),
    ]);
  });
}
