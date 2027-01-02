import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/core/avif.dart';
import 'package:notty/core/image_size.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/ui/widgets/attachments_view.dart' show forPhone;

import 'fakes.dart';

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

class _Phone extends FakeServices {
  _Phone(super.root);
  final asked = <RowsPart>[];
  @override
  Future<bool> joinRows(
    List<RowsPart> parts, {
    required int width,
    required File out,
    int quality = 95,
  }) async {
    asked.addAll(parts);
    await out.writeAsString('jpeg');
    return true;
  }
}

void main() {
  tearDown(() => avifDecoder = null);

  test('an AVIF is told by its head: size and bits a colour', () {
    expect(isAvif(_avif), isTrue);
    expect(avifInfo(_avif), (width: 320, height: 400, depth: 10));
    expect(imageSize(_avif), (320, 400));
    expect(isAvif(Uint8List.fromList(List.filled(40, 7))), isFalse);
    expect(isAvif(_avif.sublist(0, 6)), isFalse);
    expect(avifInfo(_avif.sublist(0, 30)), isNull);
  });

  test(
    "given to the decoder of the app, and never to the phone's when that fails",
    () async {
      expect(await drawable(_avif), same(_avif), reason: 'nobody to read it');
      final bmp = Uint8List.fromList([66, 77]);
      avifDecoder = (_) async => bmp;
      expect(await drawable(_avif), same(bmp));
      expect(await drawable(bmp), same(bmp));
      avifDecoder = (_) async => null;
      await expectLater(drawable(_avif), throwsFormatException);
      avifDecoder = (_) => throw StateError('no');
      await expectLater(drawable(_avif), throwsFormatException);
    },
  );

  test(
    'saved to the phone as a JPEG: its gallery would show it green',
    () async {
      final dir = await Directory.systemTemp.createTemp('avif');
      addTearDown(() => dir.delete(recursive: true));
      final s = _Phone(dir);
      final f = File('${dir.path}/a.avif');
      await f.writeAsBytes(_avif);
      final (ready, name) = await forPhone(s, f, 'Кит.avif');
      expect(name, 'Кит.jpg');
      expect(await ready.readAsString(), 'jpeg');
      expect(s.asked.single.rows, 400);
      final other = File('${dir.path}/b.png');
      await other.writeAsBytes([1, 2, 3]);
      expect(await forPhone(s, other, 'b.png'), (other, 'b.png'));
    },
  );
}
