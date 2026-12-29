import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:notty/data/page_zip.dart';

class _Counted implements ByteSource {
  final Uint8List all;
  int got = 0;
  _Counted(this.all);
  @override
  Future<int> length() async => all.length;
  @override
  Future<Uint8List> read(int from, int count) async {
    final b = Uint8List.sublistView(all, from, min(all.length, from + count));
    got += b.length;
    return b;
  }
}

void main() {
  test(
    'a packed page is measured by its beginning, not unpacked whole',
    () async {
      final r = Random(1);
      final page = img.Image(width: 900, height: 1300);
      for (final p in page) {
        p.setRgb(r.nextInt(256), r.nextInt(256), r.nextInt(256));
      }
      final jpg = img.encodeJpg(page);
      final small = img.encodePng(img.Image(width: 30, height: 40));
      final zip = Archive()
        ..add(ArchiveFile.bytes('1.jpg', jpg))
        ..add(ArchiveFile.bytes('2.png', small))
        // Its size stands behind a long note: found all the same.
        ..add(
          ArchiveFile.bytes(
            '3.jpg',
            Uint8List.fromList([
              ...jpg.take(2),
              for (var i = 0; i < 4; i++) ...[
                0xff,
                0xfe,
                0xff,
                0xff,
                ...List.generate(0xfffd, (_) => r.nextInt(256)),
              ],
              ...jpg.skip(2),
            ]),
          ),
        );
      final s = _Counted(ZipEncoder().encodeBytes(zip));
      final z = await PageZip.open(s);
      expect([for (final e in z.pages()) e.method], [8, 8, 8]);
      s.got = 0;
      expect(await z.sizeOf(z.pages()[0]), (900, 1300));
      expect(jpg.length, greaterThan(400000));
      expect(s.got, lessThan(70000));
      expect(await z.sizeOf(z.pages()[1]), (30, 40));
      expect(await z.sizeOf(z.pages()[2]), (900, 1300));
    },
  );
}
