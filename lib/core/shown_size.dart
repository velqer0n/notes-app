/// The size of a picture as it is shown, whatever its header says.
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'avif.dart' show drawable;
import 'image_size.dart';

/// By the header; where that is not understood, by opening the picture. Null:
/// it does not open at all.
Future<(int, int)?> shownSize(Uint8List b) async {
  if (imageSize(b) case final s? when s.$1 > 0 && s.$2 > 0) return s;
  try {
    final codec = await ui.instantiateImageCodec(await drawable(b));
    final i = (await codec.getNextFrame()).image;
    final s = (i.width, i.height);
    i.dispose();
    codec.dispose();
    return s;
  } catch (_) {
    return null;
  }
}
