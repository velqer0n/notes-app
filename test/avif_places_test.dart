import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/core/avif.dart';

/// The head of an AVIF with ten bits a colour.
final _ten = Uint8List.fromList([
  0, 0, 0, 16, ...'ftypavif'.codeUnits, 0, 0, 0, 0, //
  0, 0, 0, 20, ...'ispe'.codeUnits, 0, 0, 0, 0, 0, 0, 0, 30, 0, 0, 0, 40, //
  0, 0, 0, 12, ...'av1C'.codeUnits, 0x81, 0, 0x4C, 0, ...List.filled(20, 0),
]);

void main() {
  tearDown(() => avifDecoder = null);

  test('tried once more, and never left to the phone when it has ten bits', () {
    expect(avifInfo(_ten), (width: 30, height: 40, depth: 10));
    var asked = 0;
    avifDecoder = (b) async =>
        ++asked < 2 ? throw StateError('memory') : Uint8List(3);
    expect(drawable(_ten), completion(hasLength(3)));
    avifDecoder = (b) async => null;
    expect(drawable(_ten), throwsFormatException);
  });

  // The decoder of Flutter and of the phone makes stripes of some AVIF.
  test('no place shows a picture past our own decoder', () {
    const own = {
      // Icons of apps, shots of a video: made by the phone as JPEG or PNG.
      'lib/ui/files/apk_sheet.dart',
      'lib/ui/widgets/video_view.dart',
      'lib/ui/widgets/picture_file.dart',
    };
    final past = RegExp(
      r'Image\.(memory|file)\(|(?<![\w.])(MemoryImage|FileImage)\(',
    );
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      if (own.contains(f.path)) continue;
      final l = f.readAsLinesSync();
      for (final (i, x) in l.indexed) {
        if (x.trimLeft().startsWith('//')) continue;
        expect(past.hasMatch(x), isFalse, reason: '${f.path}:${i + 1}: $x');
      }
    }
  });
}
