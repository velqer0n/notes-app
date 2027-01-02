import 'dart:io';
import 'dart:typed_data';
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

/// The same of a picture in memory, unlike [MemoryImage].
class PictureBytes extends MemoryImage {
  const PictureBytes(super.bytes);

  @override
  ImageStreamCompleter loadImage(
    MemoryImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: () async {
      final b = await drawable(key.bytes);
      return decode(await ui.ImmutableBuffer.fromUint8List(b));
    }(),
    scale: key.scale,
    debugLabel: 'PictureBytes',
  );
}

/// As [Image.memory], of any kind of picture the app reads.
Image pictureOf(
  Uint8List bytes, {
  double? width,
  double? height,
  int? cacheWidth,
  int? cacheHeight,
  BoxFit? fit,
  AlignmentGeometry alignment = Alignment.center,
  bool gaplessPlayback = false,
  ImageErrorWidgetBuilder? errorBuilder,
}) => Image(
  image: ResizeImage.resizeIfNeeded(
    cacheWidth,
    cacheHeight,
    PictureBytes(bytes),
  ),
  width: width,
  height: height,
  fit: fit,
  alignment: alignment,
  gaplessPlayback: gaplessPlayback,
  errorBuilder: errorBuilder,
);
