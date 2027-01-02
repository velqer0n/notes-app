import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:notty/core/image_size.dart';

/// A photo of a camera: [turn] is written into it, [more] bytes of other
/// things lie before the picture.
Uint8List camera(int turn, {int more = 0, bool little = true}) {
  final b = img.encodeJpg(img.Image(width: 64, height: 48));
  int lo(int v) => v & 0xFF;
  int hi(int v) => v >> 8;
  List<int> two(int v) => little ? [lo(v), hi(v)] : [hi(v), lo(v)];
  final four = little ? [1, 0, 0, 0] : [0, 0, 0, 1];
  final t = <int>[
    ...'Exif'.codeUnits, 0, 0, //
    ...(little ? 'II' : 'MM').codeUnits, ...two(42),
    ...(little ? [8, 0, 0, 0] : [0, 0, 0, 8]), ...two(1),
    ...two(0x112), ...two(3), ...four, ...two(turn), 0, 0,
    0, 0, 0, 0, ...List.filled(more, 0xFF),
  ];
  final n = t.length + 2;
  return Uint8List.fromList([
    0xFF, 0xD8, 0xFF, 0xE1, hi(n), lo(n), ...t, //
    ...b.skip(2),
  ]);
}

void main() {
  testWidgets('a photo taken upright is measured as it is shown', (t) async {
    await t.runAsync(() async {
      for (final little in [true, false]) {
        for (final more in [0, 60000]) {
          for (var turn = 0; turn <= 8; turn++) {
            final b = camera(turn, more: more, little: little);
            final c = await ui.instantiateImageCodec(b);
            final i = (await c.getNextFrame()).image;
            expect(imageSize(b), (i.width, i.height), reason: '$turn $more');
            expect(imageSize(b), turn > 4 ? (48, 64) : (64, 48));
            expect(jpegTurn(b), turn == 0 ? 1 : turn);
          }
        }
      }
    });
    expect(jpegTurn(Uint8List(3)), 1);
    expect(jpegTurn(img.encodePng(img.Image(width: 9, height: 9))), 1);
  });
}
