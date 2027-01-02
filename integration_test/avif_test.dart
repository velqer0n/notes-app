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

/// A grey page of 300×240 a site packed as if it were of three colours: a
/// third as wide, the rest black. Then an honest one that is narrow on black,
/// and a page that is only grey (4:0:0).
final _squeezed = base64Decode(
  'AAAAIGZ0eXBhdmlmAAAAAGF2aWZtaWYxbWlhZk1BMUIAAADrbWV0YQAAAAAAAAAhaGRscgAAAAAA'
  'AAAAcGljdAAAAAAAAAAAAAAAAAAAAAAOcGl0bQAAAAAAAQAAAB5pbG9jAAAAAEQAAAEAAQAAAAEA'
  'AAETAAACjAAAAChpaW5mAAAAAAABAAAAGmluZmUCAAAAAAEAAGF2MDFDb2xvcgAAAABqaXBycAAA'
  'AEtpcGNvAAAAFGlzcGUAAAAAAAABLAAAAPAAAAAQcGl4aQAAAAADCAgIAAAADGF2MUOBAAwAAAAA'
  'E2NvbHJuY2x4AAEADQAGgAAAABdpcG1hAAAAAAAAAAEAAQQBAoMEAAAClG1kYXQSAAoKGCHlfe2Q'
  'ENBoQDL7BExMeHhmUtE3igDjbYJMzrJCGAKHf43LAg+i9W9qNLJAsuNdAxjvdAAUFwmzGy5NMkSB'
  'bAHHFjGlGq03NvAW3HeKVjcZ+03rTSSkxmqLY5qX4QihjkHj8FEPwVSaI132A2RuaOe3FRMNw9Y0'
  '6SOBt1jmk75TlKV12jbA0HeSZK0fSlvF32QX9ybNRvTl/Qr/E5UaNWOQRMfemmZ27AfWCcDXlE6l'
  'dYdAX4kEJxstbnEMzY4GFwGN7X7QOBo4mfE3AIn8t0alMY6j69asdzK63/Ub4dS8xTMHGn/pxAxx'
  '+YOIOcE2HDgsLajaxEh3YLHOx+ExnL3vgcKtuF9KZS1nro92KmBITKqL1KNgcA3W2kJltcZr2zGg'
  'N7eOWLR+326vV0Rra11rSWDMztddx8soq7BjrUxXJMF0ZiDVkGbzs2ajLiIHenYA/SklNOvhF0i0'
  'I/A6YpbF7G0O3uO0CR9VfodQgPAs+t7pLVEMyW8ibMqKIkQjQZOBaRLpqfNFt2DQuJB0PnPPQkl0'
  'kGE086wvcGbwZLDfWItaQkOQ9Kc+npZ6d65tyKz3cxiDNLDLr4uAtXJIcWfvI+E/GFsnwq/N3XE3'
  'Lc8/okccDUEIkenbVPN307Uzm9npLW/L26xDtpuiZsO9nW3k/X0Brw5rBpDfYadnspAad6MxGP8Z'
  'v3GlTqEb1RqbyauWcRyelzK9orRruHcgL74av6VkG8wzWLBwFqUHMcL1DV4RiTDRgKSTyZQrVfar'
  'vDtwRAor8NBP1o1na92tuKNyrVNrB14bG38WQs3VDFOusa6jRiaNRWgnwYJgjlFb6XJc8J9M8+ug'
  'guJWRwLVIMpG0VXbu3df',
);
final _squeezedFull = base64Decode(
  'AAAAIGZ0eXBhdmlmAAAAAGF2aWZtaWYxbWlhZk1BMUEAAADrbWV0YQAAAAAAAAAhaGRscgAAAAAA'
  'AAAAcGljdAAAAAAAAAAAAAAAAAAAAAAOcGl0bQAAAAAAAQAAAB5pbG9jAAAAAEQAAAEAAQAAAAEA'
  'AAETAAADAgAAAChpaW5mAAAAAAABAAAAGmluZmUCAAAAAAEAAGF2MDFDb2xvcgAAAABqaXBycAAA'
  'AEtpcGNvAAAAFGlzcGUAAAAAAAABLAAAAPAAAAAQcGl4aQAAAAADCAgIAAAADGF2MUOBIAAAAAAA'
  'E2NvbHJuY2x4AAEADQAGgAAAABdpcG1hAAAAAAAAAAEAAQQBAoMEAAADCm1kYXQSAAoJOCHlfe2g'
  'IaDSMvIFTDwmMmkA0TeKAONtgkzOskIYAoXFaxfFq2H49VjvvEs9oC/Shq8xwmpZhT8Jx3epKsUb'
  '89ggbK02tL839yAflJrbjGCtniTvkmoX7YHL/qutzbIhophpLZ1kXgk9jTVfKFn6kFL8mH81GLmD'
  '4aYwBliffYlqEQQ2pNdn2pgTndsPU/9WgN70NicXuZ6Hyd1BHfRdwCwFD76TrCViVoefVZF5CuKH'
  '9RiGTxFqNFc3IEXU6txxe5n4F2soPD899VzlBCYOK+JeCtUKWyW15wOyvTVEH3FIuz1wElDbBMGe'
  'zVp25tuIrG5o+YqzLwy0KIrUylz56KKae5iudM2I2cK+G79VHer1Yr1sTcJEFm33cghe7y8BVodf'
  'Ws/+dUm/rAEbgXiRpQLh8CzjL0/eIobsvnv3k2xV9Bp0Sspap3K4jd1nEJCqJ9Hz3P5pDRaWbb4C'
  't9h1EbcOLVAxhZhKFjtsIdjWHuTEjQzXyzAgCJCy6eYYZEIiQroPyv+13jmBysgJE1lIcDw6wyyB'
  'vFTgULPLSxzEpmtbN2HHl8fPWlsSW3Z/A8QOQGUGUe4kD/85GXonAsHye00qCsLWNDUuXMXKHr3Z'
  'HV0EQlLjyxwGi/qJ9xF8KUW84zFms0F51zGtjLlJFqqpsVljOxADhI9T/XcEjsC2s3UCmCVIwZ58'
  'bvyJ1mJu+DwbqxAAEt8wkTedG1btIrDyZkzyk73YcLDqbATXrrmPNkcMIMPPPDZrDzuNPkiTxj4o'
  '5Ccd5tdh0AxMp3AFfYgjJWJPYdfK2jAiSe2ZFGbSpRQieSatLeE2Eu50SS/+i/Yn7fwt0L7egKga'
  'xaxkaAcxP6uNmBAUduUAZ9Y50NwWEF2RvVLk+gkPOaNnxbJWUfddiIZ0eeLyTW9umZelM6Srp1CR'
  'JfhmFkMGxTPh4ryBGxfNBDDlYg7ob/XWUzEgG7+EK48y+vbgTjdIb+tGyqwegJijwU6tMx5/Tl9m'
  'nQti9sC6aK396Z3y9SFuYZu/IA==',
);
final _narrow = base64Decode(
  'AAAAIGZ0eXBhdmlmAAAAAGF2aWZtaWYxbWlhZk1BMUIAAADrbWV0YQAAAAAAAAAhaGRscgAAAAAA'
  'AAAAcGljdAAAAAAAAAAAAAAAAAAAAAAOcGl0bQAAAAAAAQAAAB5pbG9jAAAAAEQAAAEAAQAAAAEA'
  'AAETAAABDgAAAChpaW5mAAAAAAABAAAAGmluZmUCAAAAAAEAAGF2MDFDb2xvcgAAAABqaXBycAAA'
  'AEtpcGNvAAAAFGlzcGUAAAAAAAABLAAAAPAAAAAQcGl4aQAAAAADCAgIAAAADGF2MUOBAAwAAAAA'
  'E2NvbHJuY2x4AAEADQAGgAAAABdpcG1hAAAAAAAAAAEAAQQBAoMEAAABFm1kYXQSAAoKGCHlfe2Q'
  'ENBoQDL9AUx4eHhiGtE3igDjbYJMzrJCGAKHf43LAg+i9W9qNLJAsuNdAagckVcqCONpnq04Xh0v'
  'eDr8USVXFfLb6BWZD75nTCoJoixI3Ufnj1ucSD9MRWmTh65hRJlKOuStJMLAvcCMkbz1CU3v0qju'
  'Y1r0i6Dp6XyimPzOLR87rflmV3zsnq85IwNjcriDQTVr2xh4Yo5YucretFULjLvVdmovm8p2SsnY'
  'LPvsFVWU+pBNG5VKNY31BkYrgrOZg+by/HzrRac8YT2Qng8z+twFaPtezA3RLyXBAPfMOGH3zIhq'
  '7lsOJ22UEHlxwuVhlC0vYU0RQdhuoLM4g5zdM8Quybg=',
);
final _grey = base64Decode(
  'AAAAHGZ0eXBhdmlmAAAAAGF2aWZtaWYxbWlhZgAAAOltZXRhAAAAAAAAACFoZGxyAAAAAAAAAABw'
  'aWN0AAAAAAAAAAAAAAAAAAAAAA5waXRtAAAAAAABAAAAHmlsb2MAAAAARAAAAQABAAAAAQAAAQ0A'
  'AAFrAAAAKGlpbmYAAAAAAAEAAAAaaW5mZQIAAAAAAQAAYXYwMUNvbG9yAAAAAGhpcHJwAAAASWlw'
  'Y28AAAAUaXNwZQAAAAAAAAEsAAAA8AAAAA5waXhpAAAAAAEIAAAADGF2MUOBABwAAAAAE2NvbHJu'
  'Y2x4AAEADQAGgAAAABdpcG1hAAAAAAAAAAEAAQQBAoMEAAABc21kYXQSAAoJGCHlfe2wENBqMtsC'
  'THhiGtIlbztNk1DgLou+92FxfE79GmO95NfIzaFWLG6dS1AtBmbzw0B3zlKBSaXpknskli43K87b'
  'iEGVRUv3ly4HfV7MGjSuj35g1PA7unlmlN35hbeUh9w4b/H0j7WBi+6clyFcPUilMh5GkFcDQPXP'
  'IFmRGSLOlCBqzlXSuhfz+wNGfTy4D14ZsSUCDB0jjRlUJuO/l41o1dkze8rJC1vvo//MFuEEkyxK'
  '+6mHqkjLcH5BzPyh6qCIxh6PSTIru/4DGZw3x/bJ0hnaZ/KR43JjRGZROVMsMsAwR9Y8jSGcRhPj'
  'jOyjoxk/H8I0d+r+7FK6kf2l51qKqOTEBSAd113OWm1C4q3DvURAd7qrQBLUpFXhEAnrGmCVrExU'
  'p8A1s7sehaYjSjlo+sqAwDNu1OCKyALK9EXuzg3AioGvF18cm+cwcTf/CYd5Uz0Ti1ghE2gNnO5n'
  'M24ik9A=',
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

  testWidgets('a grey page spoiled by its site is put right', (t) async {
    await t.runAsync(() async {
      avifDecoder = RealPlatformServices.readAvif;
      Future<Uint8List> read(Uint8List b) async {
        final c = await ui.instantiateImageCodec(await drawable(b));
        final im = (await c.getNextFrame()).image;
        expect((im.width, im.height), (300, 240));
        return (await im.toByteData())!.buffer.asUint8List();
      }

      for (final (b, near) in [
        (_squeezed, 70),
        (_squeezedFull, 30),
        (_grey, 25),
      ]) {
        final d = await read(b);
        int at(int x, int y) => d[(y * 300 + x) * 4];
        // Middles of the bars, over all of the width.
        for (var k = 3; k < 30; k++) {
          final x = k * 9 + 4;
          expect(
            (at(x, 60) - (k.isOdd ? 20 : 235)).abs(),
            lessThan(near),
            reason: 'bar $k: ${at(x, 60)}',
          );
        }
        expect(at(270, 145), greaterThan(at(150, 145) + 60));
        expect(at(290, 5), greaterThan(200));
      }
      expect(await RealPlatformServices.isSpoiledAvif(_squeezed), isTrue);
      expect(await RealPlatformServices.isSpoiledAvif(_squeezedFull), isTrue);
      expect(await RealPlatformServices.isSpoiledAvif(_grey), isFalse);
      expect(await RealPlatformServices.isSpoiledAvif(_narrow), isFalse);
      expect(await RealPlatformServices.isSpoiledAvif(_avif), isFalse);
      final d = await read(_narrow);
      expect(d[(5 * 300 + 200) * 4], lessThan(20), reason: 'left as it is');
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
