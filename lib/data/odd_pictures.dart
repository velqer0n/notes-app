/// Pictures the phone does not draw itself: .svg, .tiff, .psd and the raw
/// files of cameras. They are shown as a .jpg or .png made of them; the file
/// stays as it was.
library;

import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:image/image.dart' as img;

import 'plain_pixels.dart';

const oddPictureTypes = {
  'svg', 'tif', 'tiff', 'psd', //
  'dng', 'cr2', 'nef', 'arw', 'rw2', 'orf', 'pef', 'srw', 'raf', 'raw',
};

bool isOddPicture(String name) =>
    oddPictureTypes.contains(name.toLowerCase().split('.').last);

/// Why it cannot be shown, in words for the user.
class PictureError implements Exception {
  final String message;
  const PictureError(this.message);
  @override
  String toString() => message;
}

enum _Odd { svg, tiff, psd, raf }

_Odd? _kind(Uint8List b) {
  if (b.length < 16) return null;
  final four = b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3];
  switch (four) {
    // «II*», «MM*», and those of Panasonic and Olympus.
    case 0x49492A00 || 0x4D4D002A || 0x49495500 || 0x4949524F || 0x49495253:
      return _Odd.tiff;
    case 0x38425053:
      return _Odd.psd;
    case 0x46554A49:
      return _Odd.raf;
  }
  // Words before anything else: «<», after the mark of UTF-8 and spaces.
  var i = b[0] == 0xEF ? 3 : 0;
  while (i < 200 && i < b.length && b[i] <= 0x20) {
    i++;
  }
  if (i >= b.length || b[i] != 0x3C) return null;
  final head = latin1.decode(b.sublist(i, math.min(b.length, 4000)));
  return head.contains('<svg') ? _Odd.svg : null;
}

bool isOddBytes(Uint8List b) => _kind(b) != null;

const _side = 4096;

/// [b] as a .jpg or .png.
Future<Uint8List> drawOdd(Uint8List b) async {
  final k = _kind(b);
  if (k == _Odd.svg) return _svg(b);
  final made = await Isolate.run(() {
    try {
      return switch (k) {
        _Odd.raf => _raf(b),
        _Odd.tiff => _shotInside(b) ?? _paint(() => readTiff(b)),
        _Odd.psd => _paint(() => readPsd(b)),
        _ => null,
      };
    } on PictureError {
      rethrow;
    } catch (_) {
      return null;
    }
  });
  return made ??
      (throw const PictureError(
        'Картинка повреждена или такого вида, '
        'который здесь не показать',
      ));
}

Uint8List? _paint(img.Image? Function() read) {
  img.Image? p;
  try {
    p = read();
  } on TooBig catch (e) {
    throw PictureError('Картинка слишком большая: ${e.width}×${e.height}');
  }
  if (p == null) return null;
  if (p.hasPalette || p.format != img.Format.uint8) {
    p = p.convert(format: img.Format.uint8, numChannels: p.numChannels);
  }
  if (math.max(p.width, p.height) > _side) {
    p = img.copyResize(
      p,
      width: p.width >= p.height ? _side : null,
      height: p.width >= p.height ? null : _side,
      interpolation: img.Interpolation.average,
    );
  }
  // Only a picture that is really seen through needs a .png.
  final clear = p.numChannels == 4 && p.any((x) => x.a < x.maxChannelValue);
  return clear ? img.encodePng(p, level: 3) : img.encodeJpg(p, quality: 92);
}

// ---- cameras

/// The ready shot a camera of Fuji puts beside its raw.
Uint8List? _raf(Uint8List b) {
  final d = ByteData.sublistView(b);
  final at = d.getUint32(84), n = d.getUint32(88);
  return at + n <= b.length ? _jpeg(b, at, n) : null;
}

Uint8List? _jpeg(Uint8List b, int at, int n) =>
    n > 100 &&
        at > 0 &&
        at + n <= b.length &&
        b[at] == 0xFF &&
        b[at + 1] == 0xD8
    ? b.sublist(at, at + n)
    : null;

/// Pixels of a .jpg; null for the kinds no phone shows (raw lies in some).
int? _area(Uint8List j) {
  for (var i = 2; i + 9 < j.length;) {
    if (j[i] != 0xFF) return null;
    final m = j[i + 1];
    if (m == 0xFF) {
      i++;
      continue;
    }
    if (m == 0xC0 || m == 0xC1 || m == 0xC2) {
      return (j[i + 5] << 8 | j[i + 6]) * (j[i + 7] << 8 | j[i + 8]);
    }
    if (m >= 0xC3 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC) {
      return null;
    }
    i += 2 + (j[i + 2] << 8 | j[i + 3]);
  }
  return null;
}

/// A raw file is a TIFF with the raw of the sensor and the shot the camera
/// made of it: the biggest .jpg inside. Null for a usual TIFF.
Uint8List? _shotInside(Uint8List b) {
  final d = ByteData.sublistView(b);
  final e = b[0] == 0x49 ? Endian.little : Endian.big;
  Uint8List? best;
  var area = 0, turn = 1;
  var raw = false;
  void offer(Uint8List? j) {
    final a = j == null ? null : _area(j);
    if (a == null || a <= area) return;
    best = j;
    area = a;
  }

  final seen = <int>{};
  void folder(int at, int deep) {
    if (deep > 4 || at <= 0 || at + 2 > b.length || !seen.add(at)) return;
    final n = d.getUint16(at, e);
    if (at + 2 + n * 12 > b.length) return;
    final tags = <int, List<int>>{};
    for (var i = 0; i < n; i++) {
      final p = at + 2 + i * 12;
      final tag = d.getUint16(p, e), type = d.getUint16(p + 2, e);
      final count = d.getUint32(p + 4, e);
      final size = const {1: 1, 3: 2, 4: 4, 7: 1, 13: 4}[type];
      if (size == null || count > 100000) continue;
      final from = size * count <= 4 ? p + 8 : d.getUint32(p + 8, e);
      if (from + size * count > b.length) continue;
      // Panasonic keeps the whole shot in a field of its own.
      if (tag == 0x2E) offer(_jpeg(b, from, count));
      if (type == 7 || type == 1 && count > 64) continue;
      tags[tag] = [
        for (var k = 0; k < count; k++)
          switch (size) {
            1 => b[from + k],
            2 => d.getUint16(from + k * 2, e),
            _ => d.getUint32(from + k * 4, e),
          },
      ];
    }
    int? one(int tag) => tags[tag]?.firstOrNull;
    if (deep == 0 && seen.length == 1) turn = one(274) ?? 1;
    // Marks of a raw: the version of DNG, the mosaic of the sensor, the makers'
    // own packings.
    if (tags.containsKey(50706) ||
        one(262) == 32803 ||
        one(262) == 34892 ||
        const {34713, 32767, 65535}.contains(one(259))) {
      raw = true;
    }
    if ((one(513), one(514)) case (final int s, final int n)) {
      offer(_jpeg(b, s, n));
    }
    final strips = tags[273], sizes = tags[279];
    if (strips?.length == 1 && sizes?.length == 1) {
      offer(_jpeg(b, strips![0], sizes![0]));
    }
    for (final s in tags[330] ?? const <int>[]) {
      folder(s, deep + 1);
    }
    if (one(34665) case final s?) folder(s, deep + 1);
    folder(d.getUint32(at + 2 + n * 12, e), deep);
  }

  // The marks of Panasonic and Olympus are no version of TIFF at all.
  if (d.getUint16(2, e) != 42) raw = true;
  folder(d.getUint32(4, e), 0);
  if (!raw) return null;
  final j = best;
  if (j == null) {
    throw const PictureError('В этом файле камеры нет готового снимка');
  }
  return _turned(j, turn);
}

/// The shot lies as the sensor saw it, and which way is up is said outside:
/// written into the .jpg itself.
Uint8List _turned(Uint8List j, int turn) {
  if (turn < 2 || turn > 8) return j;
  // It knows by itself.
  final head = latin1.decode(j.sublist(0, math.min(j.length, 64)));
  if (head.contains('Exif')) return j;
  return (BytesBuilder(copy: false)
        ..add(const [0xFF, 0xD8, 0xFF, 0xE1, 0, 34])
        ..add(const [0x45, 0x78, 0x69, 0x66, 0, 0]) // Exif
        ..add(const [0x4D, 0x4D, 0, 42, 0, 0, 0, 8, 0, 1])
        ..add([0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, turn, 0, 0])
        ..add(const [0, 0, 0, 0])
        ..add(Uint8List.sublistView(j, 2)))
      .takeBytes();
}

// ---- drawings

Future<Uint8List> _svg(Uint8List b) async {
  final PictureInfo p;
  try {
    p = await vg.loadPicture(
      SvgStringLoader(utf8.decode(b, allowMalformed: true)),
      null,
    );
  } catch (_) {
    throw const PictureError('Рисунок повреждён — не показывается');
  }
  try {
    final s = p.size;
    final long = math.max(s.width, s.height);
    if (!long.isFinite || long <= 0) {
      throw const PictureError('У рисунка нет размера');
    }
    // An icon of 24 points must stay sharp over the whole screen.
    final k = 2048 / long;
    final rec = ui.PictureRecorder();
    ui.Canvas(rec)
      ..scale(k)
      ..drawPicture(p.picture);
    final pic = rec.endRecording();
    final i = await pic.toImage(
      math.max(1, (s.width * k).round()),
      math.max(1, (s.height * k).round()),
    );
    pic.dispose();
    final png = await i.toByteData(format: ui.ImageByteFormat.png);
    i.dispose();
    return png!.buffer.asUint8List();
  } finally {
    p.picture.dispose();
  }
}
