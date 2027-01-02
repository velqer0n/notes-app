import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:notty/core/avif.dart';
import 'package:notty/services/platform_services.dart';

/// Red, blue, black and white squares, ten bits a colour: what the decoder
/// of the phone makes green. 320×400.
final _avif = base64Decode(
  'AAAAIGZ0eXBhdmlmAAAAAGF2aWZtaWYxbWlhZk1BMUIAAAD5bWV0YQAAAAAAAAAvaGRscgAAAAAA'
  'AAAAcGljdAAAAAAAAAAAAAAAAFBpY3R1cmVIYW5kbGVyAAAAAA5waXRtAAAAAAABAAAAHmlsb2MA'
  'AAAARAAAAQABAAAAAQAAASEAAADdAAAAKGlpbmYAAAAAAAEAAAAaaW5mZQIAAAAAAQAAYXYwMUNv'
  'bG9yAAAAAGppcHJwAAAAS2lwY28AAAAUaXNwZQAAAAAAAAFAAAABkAAAABBwaXhpAAAAAAMKCgoA'
  'AAAMYXYxQ4EATAAAAAATY29scm5jbHgAAgACAAIAAAAAF2lwbWEAAAAAAAAAAQABBAECgwQAAADl'
  'bWRhdAoHGCIn+PbgIDLRARHgAAEQISHj9yBydymyEigmER+5cwvXzeiP50UBm0Jv1n7QU6BpgQ1r'
  'UsukTD32bE1SIgKv8246uO4kecVGl2STRckhwGv8reJutMfEhcvKNifSsSJap9tK7F65TvFV/nG9'
  'NXz+3VRqkPJwyI3ESZgASaWbsHbxN98ZQ73DPjoSy7qtv/yAUvoEGNVj972p1ZMVVux8zD5i2lSN'
  'EzwbhiOtiQOiqTiG/SbYKLJUXiICSve4nAxj69ndpslhZb0bK1dWY0Ai3Cab0EyMQHf++Uuw',
);

/// Red, blue, black, one after another. 64×48.
final _moves = base64Decode(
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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final s = RealPlatformServices();

  void colours(Uint8List rgba, int w, int h, String what) {
    void at(int x, int y, List<int> want) {
      final o = (y * w + x) * 4;
      for (var i = 0; i < 3; i++) {
        expect(
          (rgba[o + i] - want[i]).abs(),
          lessThan(14),
          reason: '$what at $x,$y: ${rgba.sublist(o, o + 3)}, not $want',
        );
      }
    }

    expect((w, h), (320, 400), reason: what);
    for (final dx in [10, 71, 150]) {
      at(dx, 100, [220, 30, 30]);
      at(160 + dx, 100, [30, 60, 210]);
      at(dx, 300, [20, 20, 20]);
      at(160 + dx, 300, [250, 250, 250]);
    }
  }

  Future<void> shown(Uint8List b, String what) async {
    final codec = await ui.instantiateImageCodec(b);
    final im = (await codec.getNextFrame()).image;
    final d = await im.toByteData();
    colours(d!.buffer.asUint8List(), im.width, im.height, what);
  }

  testWidgets('an AVIF that moves is shown with all its frames', (t) async {
    await t.runAsync(() async {
      avifDecoder = RealPlatformServices.readAvif;
      final c = await ui.instantiateImageCodec(await drawable(_moves));
      expect(c.frameCount, 3);
      for (final want in [
        [220, 30, 30],
        [30, 60, 210],
        [20, 20, 20],
      ]) {
        final f = await c.getNextFrame();
        expect(f.duration.inMilliseconds, 200);
        expect((f.image.width, f.image.height), (64, 48));
        final d = (await f.image.toByteData())!;
        for (var i = 0; i < 3; i++) {
          expect(
            (d.getUint8((20 * 64 + 30) * 4 + i) - want[i]).abs(),
            lessThan(14),
          );
        }
      }
    });
  });

  testWidgets('a picture with ten bits a colour is read right', (t) async {
    await t.runAsync(() async {
      expect(avifInfo(_avif), (width: 320, height: 400, depth: 10));
      avifDecoder = RealPlatformServices.readAvif;
      final b = await drawable(_avif);
      expect(isAvif(b), isFalse);
      await shown(b, 'whole');

      final top = await s.imagePart(_avif, 0, 150);
      final rest = await s.imagePart(_avif, 150, 250);
      colours(
        Uint8List.fromList([...top!.rgba, ...rest!.rgba]),
        top.width,
        top.height + rest.height,
        'in parts',
      );

      final out = File('${(await s.tempDir()).path}/joined.jpg');
      final ok = await s.joinRows(
        [
          (picture: _avif, top: 0, rows: 120, height: 120),
          (picture: _avif, top: 120, rows: 280, height: 280),
        ],
        width: 320,
        out: out,
      );
      expect(ok, isTrue);
      await shown(await out.readAsBytes(), 'joined');
      // A JPEG in pieces, made narrower.
      final jpg = await out.readAsBytes();
      final small = await s.joinRows(
        [
          (picture: jpg, top: 200, rows: 200, height: 100),
          (picture: jpg, top: 0, rows: 200, height: 100),
        ],
        width: 160,
        out: out,
      );
      expect(small, isTrue);
      final codec = await ui.instantiateImageCodec(await out.readAsBytes());
      final im = (await codec.getNextFrame()).image;
      final d = (await im.toByteData())!.buffer.asUint8List();
      expect((im.width, im.height), (160, 200));
      expect(d[(50 * 160 + 40) * 4], lessThan(40), reason: 'black on top');
      expect(d[(150 * 160 + 40) * 4], greaterThan(200), reason: 'red below');
    });
  });

  testWidgets('one in the gallery of the phone is shown right', (t) async {
    await t.runAsync(() async {
      final f = File('${(await s.tempDir()).path}/ten.avif');
      await f.writeAsBytes(_avif);
      await s.saveToDevice(f, 'notty_ten.avif', image: true);
      // Its own files an app sees without being allowed.
      final l = await s.galleryItems(images: true, videos: false);
      final m = l!.firstWhere((x) => x.name.startsWith('notty_ten'));
      final b = await s.galleryThumb(m, side: 1600);
      await shown(b!, 'gallery');
      final small = await ui.instantiateImageCodec(
        (await s.galleryThumb(m, side: 100))!,
      );
      final im = (await small.getNextFrame()).image;
      expect((im.width, im.height), (80, 100));
    });
  });
}
