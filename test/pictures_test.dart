import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/core/avif.dart';
import 'package:notty/core/image_size.dart';
import 'package:notty/core/moving.dart';
import 'package:notty/data/odd_pictures.dart';
import 'package:notty/data/page_fix.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/data/strip_scenes.dart';
import 'package:notty/data/web_photos.dart';
import 'package:notty/services/strip_maker.dart';

import 'fakes.dart';

final movAvif = base64Decode(
  'AAAALGZ0eXBhdmlzAAAAAGF2aWZhdmlzbXNmMWlzbzhtaWYxbWlhZk1BMUIAAADrbWV0YQAAAAAA'
  'AAAhaGRscgAAAAAAAAAAcGljdAAAAAAAAAAAAAAAAAAAAAAOcGl0bQAAAAAAAQAAAB5pbG9jAAAA'
  'AEQAAAEAAQAAAAEAAAPpAAAAJwAAAChpaW5mAAAAAAABAAAAGmluZmUCAAAAAAEAAGF2MDFDb2xv'
  'cgAAAABqaXBycAAAAEtpcGNvAAAAFGlzcGUAAAAAAAAAQAAAADAAAAAQcGl4aQAAAAADCAgIAAAA'
  'DGF2MUOBAAwAAAAAE2NvbHJuY2x4AAEADQAGgAAAABdpcG1hAAAAAAAAAAEAAQQBAoMEAAACym1v'
  'b3YAAAB4bXZoZAEAAAAAAAAA51u7mgAAAADnW7uaAAAD6P//////////AAEAAAEAAAAAAAAAAAAA'
  'AAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
  'AAAAAAAAAAEAAAJKdHJhawAAAGh0a2hkAQAAAQAAAADnW7uaAAAAAOdbu5oAAAABAAAAAP//////'
  '////AAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAABA'
  'AAAAMAAAAAAALGVkdHMAAAAkZWxzdAEAAAEAAAABAAAAAAAAAlgAAAAAAAAAAAABAAAAAAGubWRp'
  'YQAAACxtZGhkAQAAAAAAAADnW7uaAAAAAOdbu5oAAAPoAAAAAAAAAlhVxAAAAAAAIWhkbHIAAAAA'
  'AAAAAHBpY3QAAAAAAAAAAAAAAAAAAAABWW1pbmYAAAAUdm1oZAAAAAEAAAAAAAAAAAAAACRkaW5m'
  'AAAAHGRyZWYAAAAAAAAAAQAAAAx1cmwgAAAAAQAAARlzdGJsAAAAlXN0c2QAAAAAAAAAAQAAAIVh'
  'djAxAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAAEAAMABIAAAASAAAAAAAAAABCkFPTSBDb2RpbmcA'
  'AAAAAAAAAAAAAAAAAAAAAAAAAAAAGP//AAAADGF2MUOBAAwAAAAAE2NvbHJuY2x4AAEADQAGgAAA'
  'ABBjY3N0AAAAAHwAAAAAAAAYc3R0cwAAAAAAAAABAAAAAwAAAMgAAAAcc3RzYwAAAAAAAAABAAAA'
  'AQAAAAMAAAABAAAAIHN0c3oAAAAAAAAAAAAAAAMAAAAnAAAAHwAAAB8AAAAUc3RjbwAAAAAAAAAB'
  'AAAD6QAAABRzdHNzAAAAAAAAAAEAAAABAAAAbW1kYXQSAAoNAAAAAq/3m18iAhoNCDIUEACgAAAC'
  'QAAAA84RyAQp9ETAzgwSADIbMAPAgAAARqAAAAJAACAAHz1rEm2qr/66Q+RgEgAyGzAFwQQAAEag'
  'AAACQAAgAB89agoSsOR8BY8hgA==',
);
final movWebp = base64Decode(
  'UklGRk4BAABXRUJQVlA4WAoAAAACAAAAPwAALwAAQU5JTQYAAAAAAAAAAABBTk1GagAAAAAAAAAA'
  'AD8AAC8AAMgAAAJWUDggUgAAAJAEAJ0BKkAAMAA+bTaYSSQjIqEiqACADYlnBigH7/kThwACQPht'
  'O25zI5kNAAD+7ylH/7jsDddIf/9zgf9zgf9zgfx1/L8DqqvxxF7b24D0AABBTk1GYAAAAAAAAAAA'
  'AD8AAC8AAMgAAABWUDggSAAAAJQDAJ0BKkAAMAA+bTCSSQIqAADYlnBigAmQAJA+GszTWqfVOsAA'
  '/vGVj//7B3/6Dv/0Hf7Vf/8bzea2ce3v7OYyQ+Zf1ywgAEFOTUZIAAAAAAAAAAAAPwAALwAAyAAA'
  'AFZQOCAwAAAAFAMAnQEqQAAwAC5NNptNgAAExLSDFAABP99Xa2VVVVNAAP78KaHM4V1xEeBegAAA',
);
final movPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAEAAAAAwCAIAAAAuKetIAAAACGFjVEwAAAADAAAAAM7tusAAAAAa'
  'ZmNUTAAAAAAAAABAAAAAMAAAAAAAAAAAAAEABQAAvpVhpAAAAFJJREFUeJztzzENACAAwDBACP5F'
  'IQYRHA3JqmCbZ+/xs6UDXjWgNaA1oDWgNaA1oDWgNaA1oDWgNaA1oDWgNaA1oDWgNaA1oDWgNaA1'
  'oDWgNaBdgvABeF180qcAAAAaZmNUTAAAAAEAAABAAAAAMAAAAAAAAAAAAAEABQAAJeaLcAAAAFlm'
  'ZEFUAAAAAnic7c9BDcAgAMBAQAhK8C8ARRPB47Kkp6Cd+9zxZ0sHvGpAa0BrQGtAa0BrQGtAa0Br'
  'QGtAa0BrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0D7AFVDAYzOQqQKAAAAGmZjVEwAAAADAAAAQAAA'
  'ADAAAAAAAAAAAAABAAUAAMhwWJkAAABVZmRBVAAAAAR4nO3PQQ0AIBDAMEDD+deKCB4Nyapg2zOz'
  'fnZ0wKsGtAa0BrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0C2jZAJx7'
  '64bsAAAAAElFTkSuQmCC',
);
final movGif = base64Decode(
  'R0lGODlhQAAwAIEAANweHgAAAAAAAAAAACH5BAAUAAAALAAAAABAADAAAAhaAAEIHEiwoMGDCBMq'
  'XMiwocOHECNKnEixosWLGDNq3Mixo8ePIEOKHEmypMmTKFOqXMmypcuXMGPKnEmzps2bOHPq3Mmz'
  'p8+fQIMKHUq0qNGjSJMqXcq0adGAACH5BAEUAAEALAAAAABAADAAgR480gAAAAAAAAAAAAhaAAEI'
  'HEiwoMGDCBMqXMiwocOHECNKnEixosWLGDNq3Mixo8ePIEOKHEmypMmTKFOqXMmypcuXMGPKnEmz'
  'ps2bOHPq3Mmzp8+fQIMKHUq0qNGjSJMqXcq0adGAACH5BAEUAAEALAAAAABAADAAgRQUFAAAAAAA'
  'AAAAAAhaAAEIHEiwoMGDCBMqXMiwocOHECNKnEixosWLGDNq3Mixo8ePIEOKHEmypMmTKFOqXMmy'
  'pcuXMGPKnEmzps2bOHPq3Mmzp8+fQIMKHUq0qNGjSJMqXcq0adGAADs=',
);
final gif = base64Decode(
  'R0lGODdhQAAwAIEAANweHgAAAAAAAAAAACwAAAAAQAAwAEAIWgABCBxIsKDBgwgTKlzIsKHDhxAj'
  'SpxIsaLFixgzatzIsaPHjyBDihxJsqTJkyhTqlzJsqXLlzBjypxJs6bNmzhz6tzJs6fPn0CDCh1K'
  'tKjRo0iTKl3KtGnRgAA7',
);
final webp = base64Decode(
  'UklGRlIAAABXRUJQVlA4IEYAAACQAwCdASpAADAAPm02mEkkIyKhIqgAgA2JZwB2AAAqNNKfWPDA'
  'AP7vKUf/9izlsCUH//3OB/3OB/3OB/FPYbDzPHigAAAA',
);
final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAEAAAAAwCAIAAAAuKetIAAAAUklEQVR4nO3PMQ0AIADAMEAI/kUh'
  'BhEcDcmqYJtn7/GzpQNeNaA1oDWgNaA1oDWgNaA1oDWgNaA1oDWgNaA1oDWgNaA1oDWgNaA1oDWg'
  'NaA1oF2C8AF4XXzSpwAAAABJRU5ErkJggg==',
);
final tiff = base64Decode(
  'SUkqABIBAACANwPB6BQSBwWEQeFQaGQmGwuHRGIROHxWJRaKReNRmORiPRuPx2QSORSWQyeSSiTS'
  'mWSuXSqYS2Yy+ZTWaTeZzmbTqcTufT2gTyhT+h0GiUejUmi0ukUylU2oU+pU6qVGq1OrVmsVur12'
  'tV6uV+xWGyWCzWOz2W0Wu1W202+2XC3XG6XO7XK8XW83e9X2+X+94G/YLAYPDYXEYTFYfF4nGY/H'
  'ZHG5PIZTJZXMZfNZbOZnO5vPaHQaPP6XRabSafVanWajXavX63YbPZbXY7fabjbbnebvfbrgb3g7'
  '/hcXicfh8njcrkcvnc3oczpc/p9Hqdfrdnq9vsdztd3wd/xd7yeHy+PzenJQEAoAAAEDAAEAAABA'
  'AAAAAQEDAAEAAAAwAAAAAgEDAAMAAACQAQAAAwEDAAEAAAAFAAAABgEDAAEAAAACAAAAEQEEAAEA'
  'AAAIAAAAFQEDAAEAAAADAAAAFgEDAAEAAAAwAAAAFwEEAAEAAAAKAQAAHAEDAAEAAAABAAAAAAAA'
  'AAgACAAIAA==',
);

void main() {
  setUp(() => oddDecoder = drawOdd);
  tearDown(() => oddDecoder = null);

  test('what moves is told from what stands still', () {
    for (final b in [movAvif, movWebp, movPng, movGif]) {
      expect(isMoving(b), isTrue);
    }
    for (final b in [gif, webp, png, tiff, Uint8List(0)]) {
      expect(isMoving(b), isFalse);
    }
  });

  test('every kind is known by its bytes, and its size too', () {
    for (final (b, kind) in [
      (movAvif, 'AVIF'),
      (movWebp, 'WebP'),
      (movPng, 'PNG'),
      (gif, 'GIF'),
      (tiff, 'TIFF'),
    ]) {
      expect(pictureFormat(b), kind);
      expect(imageSize(b), (64, 48), reason: kind);
      expect(cutShort(b), isFalse, reason: kind);
    }
    final heic = Uint8List.fromList([
      0, 0, 0, 16, ...ascii.encode('ftypheic'), 0, 0, 0, 0, //
      0, 0, 0, 20, ...ascii.encode('ispe'), 0, 0, 0, 0, //
      0, 0, 0, 40, 0, 0, 0, 30, //
      0, 0, 0, 9, ...ascii.encode('irot'), 1,
    ]);
    expect(pictureFormat(heic), 'HEIC');
    // Lying on its side.
    expect(imageSize(heic), (30, 40));
    expect(cutShort(movAvif.sublist(0, 900)), isTrue);
    expect(cutShort(movGif.sublist(0, 300)), isTrue);
    expect(isAvif(heic), isFalse);
  });

  test('a page of a comic may be of any of them', () {
    for (final e in ['heic', 'HEIF', 'tif', 'tiff', 'avif', 'jfif', 'webp']) {
      expect(isPageName('ch/001.$e'), isTrue, reason: e);
    }
    expect(isPageName('001.txt'), isFalse);
    expect(pictureEnding(tiff), '.tif');
    expect(pictureEnding(movAvif), '.avif');
  });

  testWidgets('a .tiff page is drawn', (t) async {
    await t.runAsync(() async {
      final c = await ui.instantiateImageCodec(await drawable(tiff));
      final im = (await c.getNextFrame()).image;
      expectSync((im.width, im.height), (64, 48));
    });
  });

  testWidgets('a page that moves is never cut or joined', (t) async {
    await t.runAsync(() async {
      final s = FakeServices(await Directory.systemTemp.createTemp('mov'));
      final x = (await lookAtStrip(s, movGif))!;
      expectSync(x.rows.moves, isTrue);
      final still = (await lookAtStrip(s, png))!.rows;
      final p = planScenes([still, x.rows, still]);
      expectSync(p.pages, hasLength(3));
      expectSync(p.same(1, [still, x.rows, still]), 1);
      expectSync(p.torn, 0);
    });
  });
}
