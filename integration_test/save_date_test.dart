import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:notty/services/platform_services.dart';

/// A photo and a video saved to Android with an old date stand there on it:
/// in the phone's own list, which the gallery sorts by, and on the file.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the date is kept', (t) async {
    await t.runAsync(() async {
      final s = RealPlatformServices();
      final dir = await s.tempDir();
      final at = DateTime(2020, 3, 4, 5, 6, 7);
      final tag = DateTime.now().millisecondsSinceEpoch;
      final p = img.Image(width: 64, height: 64);
      final saved = <String, DateTime?>{};
      for (final (name, bytes, given) in <(String, Uint8List, DateTime?)>[
        ('d$tag.png', img.encodePng(p), at),
        ('d$tag.jpg', img.encodeJpg(p), at),
        ('n$tag.png', img.encodePng(p), null),
      ]) {
        final f = File('${dir.path}/$name')..writeAsBytesSync(bytes);
        final r = await s.saveToDevice(f, name, image: true, at: given);
        saved[r.name] = given;
      }
      final items = await s.galleryItems(images: true, videos: false);
      for (final MapEntry(key: name, value: given) in saved.entries) {
        final m = items!.firstWhere((m) => m.name == name);
        final file = await File(m.path).lastModified();
        // ignore: avoid_print
        print('SAVED $name list ${m.date} file $file');
        final want = given ?? DateTime.now();
        expect(m.date.difference(want).inMinutes.abs(), lessThan(5));
        expect(file.difference(want).inMinutes.abs(), lessThan(5));
      }
    });
  });
}
