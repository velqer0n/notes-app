import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/page_order.dart';
import 'package:notty/data/photo_look.dart';

/// A white page of [w]×[h] with grey frames.
Pixels page(int w, int h, List<(int, int, int, int)> frames) {
  final p = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
  for (final (l, t, r, b) in frames) {
    for (var y = t; y < b; y++) {
      for (var x = l; x < r; x++) {
        final v = 90 + (x * 7 + y * 3) % 80;
        p.setAll((y * w + x) * 4, [v, v, v]);
      }
    }
  }
  return Pixels(p, w, h);
}

Box at(double l, double t, [double w = 0.12, double h = 0.1]) =>
    Box(l, t, l + w, t + h);

void main() {
  // Two frames above, one wide below, two of which the left one is cut.
  final p = page(400, 600, [
    (20, 20, 190, 190),
    (210, 20, 380, 190),
    (20, 210, 380, 380),
    (20, 400, 230, 580),
    (250, 400, 380, 480),
    (250, 500, 380, 580),
  ]);

  test('frames go as the comic is read', () {
    List<(int, int)> of(ReadWay w) => [
      for (final f in framesOf(p, w))
        ((f.l * 400 / 100).round(), (f.t * 400 / 100).round()),
    ];
    expect(of(ReadWay.right), hasLength(6));
    final r = framesOf(p, ReadWay.right), l = framesOf(p, ReadWay.left);
    expect(r[0].l, greaterThan(r[1].l));
    expect(l[0].l, lessThan(l[1].l));
    expect(r[2].w, greaterThan(0.8));
    // The two small ones on the right stand before the left one.
    expect([r[3].l > 0.5, r[4].l > 0.5, r[5].l > 0.5], [true, true, false]);
    expect([l[3].l > 0.5, l[4].l > 0.5, l[5].l > 0.5], [false, true, true]);
    expect(framesOf(p, ReadWay.down), hasLength(1));
    expect(framesOf(page(300, 400, []), ReadWay.right), hasLength(1));
  });

  test('phrases: by frames, then as they stand inside', () {
    final said = [
      at(0.1, 0.06), // 0 left frame above
      at(0.6, 0.2), // 1 right frame, low
      at(0.8, 0.06), // 2 right frame, high
      at(0.1, 0.6), // 3 wide one, on the left
      at(0.8, 0.62), // 4 wide one, on the right, a little lower
    ];
    expect(phraseOrder(said, framesOf(p, ReadWay.right), ReadWay.right), [
      2,
      1,
      0,
      4,
      3,
    ]);
    expect(phraseOrder(said, framesOf(p, ReadWay.left), ReadWay.left), [
      0,
      2,
      1,
      3,
      4,
    ]);
    // One over two frames is of the one it is more in; nothing is lost.
    final odd = [at(0.42, 0.1, 0.2), at(0.1, 0.1), at(0.8, 0.1)];
    expect(
      phraseOrder(odd, framesOf(p, ReadWay.right), ReadWay.right)..sort(),
      [0, 1, 2],
    );
    expect(phraseOrder([], framesOf(p, ReadWay.left), ReadWay.left), isEmpty);
  });
}
