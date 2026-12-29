/// When a photo, a video or a file was made: kept with the attachment, so a
/// file saved back to the phone stands among those of its own day.
library;

import 'dart:io';
import 'dart:typed_data';

import 'page_zip.dart';

/// Of a [file] being attached; null: nothing tells it. What the camera wrote
/// inside is believed first, then the name (a screenshot copied from an old
/// phone has a fresh time but its old name), then the time of the file.
Future<DateTime?> madeAtOf(File file, [String? name]) async {
  final told =
      await madeInside(FileSource(file)) ??
      madeInName(name ?? file.uri.pathSegments.last);
  if (told != null) return told;
  try {
    final at = await file.lastModified();
    // A copy made on the way here says only when it was copied.
    final fresh = DateTime.now().difference(at) < const Duration(minutes: 10);
    return fresh ? null : _sane(at);
  } catch (_) {
    return null;
  }
}

DateTime? _sane(DateTime d) =>
    d.year < 1990 || d.isAfter(DateTime.now().add(const Duration(days: 1)))
    ? null
    : d;

final _inName = RegExp(
  r'(?<!\d)((?:19|20)\d\d)([-_.]?)(0[1-9]|1[0-2])\2(0[1-9]|[12]\d|3[01])'
  r'(?:(?:[-_ T.]|, | at )*([01]\d|2[0-3])[-_.:]?([0-5]\d)[-_.:]?([0-5]\d)'
  r'(?!\d{4}))?',
);

/// «Screenshot_20230903_141715», «IMG-20230903-WA0001», «2023-09-03 14.17».
DateTime? madeInName(String name) {
  for (final m in _inName.allMatches(name)) {
    int at(int i) => int.parse(m[i]!);
    final timed = m[5] != null;
    // More digits right after the day: a number, not a date.
    if (!timed && RegExp(r'^\d').hasMatch(name.substring(m.end))) continue;
    final d = timed
        ? DateTime(at(1), at(3), at(4), at(5), at(6), at(7))
        : DateTime(at(1), at(3), at(4), 12);
    // 31 February.
    if (d.month != at(3)) continue;
    final ok = _sane(d);
    if (ok != null) return ok;
  }
  return null;
}

/// What the camera wrote into a photo or a video.
Future<DateTime?> madeInside(ByteSource s) async {
  try {
    final all = await s.length();
    if (all < 16) return null;
    final head = await s.read(0, all < 16 ? all : 16);
    final box = String.fromCharCodes(head, 4, 8);
    final brand = String.fromCharCodes(head, 8, 12);
    final film =
        box == 'moov' ||
        box == 'ftyp' &&
            !const {'heic', 'heix', 'mif1', 'msf1', 'avif'}.contains(brand);
    if (film) return await _film(s, all);
    final photo =
        box == 'ftyp' ||
        head[0] == 0xFF && head[1] == 0xD8 ||
        head[0] == 0x89 && head[1] == 0x50;
    if (!photo) return null;
    return _exif(await s.read(0, all < 1 << 17 ? all : 1 << 17));
  } catch (_) {
    // Cut off or spoiled.
    return null;
  }
}

Future<DateTime?> _film(ByteSource s, int all) async {
  var at = 0;
  for (var i = 0; i < 64 && at + 16 <= all; i++) {
    final b = ByteData.sublistView(await s.read(at, 16));
    final type = String.fromCharCodes(Uint8List.sublistView(b, 4, 8));
    var size = b.getUint32(0);
    var head = 8;
    if (size == 1) {
      size = b.getUint64(8);
      head = 16;
    }
    if (type == 'moov') {
      // Its first box is the one with the time.
      final m = ByteData.sublistView(await s.read(at + head, 24));
      if (String.fromCharCodes(Uint8List.sublistView(m, 4, 8)) != 'mvhd') {
        return null;
      }
      final sec = m.getUint8(8) == 1 ? m.getUint64(12) : m.getUint32(12);
      // Counted from 1904; nothing written is 0.
      return sec == 0
          ? null
          : _sane(DateTime.utc(1904).add(Duration(seconds: sec)).toLocal());
    }
    if (size < head) return null;
    at += size;
  }
  return null;
}

DateTime? _exif(Uint8List b) {
  // «Exif» and two zeros, then a small table of its own.
  for (var i = 0; i + 14 < b.length; i++) {
    if (b[i] != 0x45 ||
        b[i + 1] != 0x78 ||
        b[i + 2] != 0x69 ||
        b[i + 3] != 0x66 ||
        b[i + 4] != 0 ||
        b[i + 5] != 0) {
      continue;
    }
    final d = ByteData.sublistView(b, i + 6);
    final little = d.getUint8(0) == 0x49;
    if (!little && d.getUint8(0) != 0x4D) continue;
    final e = little ? Endian.little : Endian.big;
    int? find(int table, int tag) {
      final n = d.getUint16(table, e);
      for (var k = 0; k < n; k++) {
        final at = table + 2 + 12 * k;
        if (d.getUint16(at, e) == tag) return d.getUint32(at + 8, e);
      }
      return null;
    }

    DateTime? text(int? at) {
      if (at == null || at + 19 > d.lengthInBytes) return null;
      final t = String.fromCharCodes(Uint8List.sublistView(d, at, at + 19));
      final m = RegExp(r'^(\d{4}):(\d\d):(\d\d) (\d\d):(\d\d):(\d\d)$')
          .firstMatch(t);
      if (m == null) return null;
      final v = [for (var k = 1; k <= 6; k++) int.parse(m[k]!)];
      if (v[1] < 1 || v[2] < 1) return null;
      return _sane(DateTime(v[0], v[1], v[2], v[3], v[4], v[5]));
    }

    final first = d.getUint32(4, e);
    final inner = find(first, 0x8769);
    return (inner == null ? null : text(find(inner, 0x9003))) ??
        text(find(first, 0x0132));
  }
  return null;
}
