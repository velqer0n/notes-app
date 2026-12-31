import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/avif.dart';

/// A picture lying in a file; AVIF by our own decoder, unlike [FileImage].
class PictureFile extends FileImage {
  const PictureFile(super.file);

  /// Decoded [wide] points wide.
  static ImageProvider of(File f, {int? wide}) =>
      ResizeImage.resizeIfNeeded(wide, null, PictureFile(f));

  @override
  ImageStreamCompleter loadImage(FileImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(
        codec: () async {
          final b = await drawable(await key.file.readAsBytes());
          if (b.isEmpty) {
            PaintingBinding.instance.imageCache.evict(key);
            throw StateError('${key.file.path} is empty');
          }
          return decode(await ui.ImmutableBuffer.fromUint8List(b));
        }(),
        scale: key.scale,
        debugLabel: key.file.path,
      );
}
