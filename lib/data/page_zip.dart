/// Pages of a chapter read straight out of its archive (zip, cbz), without
/// unpacking it anywhere: the archive lies encrypted in the vault, and only
/// the pieces a page needs are decrypted, in memory.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../core/crypto.dart';
import '../core/image_size.dart';
import '../core/natural_sort.dart';
import 'boxes.dart' show boxName;

/// Something with bytes at any place.
abstract class ByteSource {
  Future<int> length();
  Future<Uint8List> read(int from, int count);
}

class FileSource implements ByteSource {
  final File file;
  FileSource(this.file);
  @override
  Future<int> length() => file.length();
  @override
  Future<Uint8List> read(int from, int count) async {
    final f = await file.open();
    try {
      await f.setPosition(from);
      return await f.read(count);
    } finally {
      await f.close();
    }
  }
}

/// An encrypted file of the vault. The pieces read last are kept, a few for
/// all files together: chapters read in a row must not pile up.
class SealedSource implements ByteSource {
  final Cipher cipher;
  final File file;
  SealedSource(this.cipher, this.file);

  static const _keep = 12;
  static final _pieces = <String, Future<Uint8List>>{};
  int? _length;

  @override
  Future<int> length() async => _length ??= await Cipher.plainLength(file);

  /// Nothing decrypted stays in memory once the reader is closed.
  static void forget() => _pieces.clear();

  Future<Uint8List> _piece(int i) {
    final key = '${file.path}:$i';
    final was = _pieces.remove(key);
    final f = was ?? cipher.decryptChunkAt(file, i);
    _pieces[key] = f;
    if (_pieces.length > _keep) _pieces.remove(_pieces.keys.first);
    return f;
  }

  @override
  Future<Uint8List> read(int from, int count) async {
    final end = (from + count).clamp(0, await length());
    if (end <= from) return Uint8List(0);
    final out = BytesBuilder(copy: false);
    var at = from;
    while (at < end) {
      final i = at ~/ Cipher.chunkSize;
      final piece = await _piece(i);
      final a = at - i * Cipher.chunkSize;
      final b = (end - i * Cipher.chunkSize).clamp(0, piece.length);
      if (b <= a) throw const CorruptDataException('файл обрезан');
      out.add(Uint8List.sublistView(piece, a, b));
      at += b - a;
    }
    return out.takeBytes();
  }
}

class _Nothing implements ByteSource {
  const _Nothing();
  @override
  Future<int> length() async => 0;
  @override
  Future<Uint8List> read(int from, int count) => throw const NotAZipException();
}

class NotAZipException implements Exception {
  const NotAZipException();
  @override
  String toString() => 'Не читается: это не zip-архив';
}

class ZipEntry {
  final String name;
  final int method;
  final int packed;
  final int size;
  final int at;
  final bool locked;
  const ZipEntry(
    this.name,
    this.method,
    this.packed,
    this.size,
    this.at,
    this.locked,
  );
}

const _pageTypes = {
  '.jpg',
  '.jpeg',
  '.png',
  '.webp',
  '.gif',
  '.bmp',
  '.avif',
  '.jfif',
};

bool isPageName(String name) {
  final base = p.posix.basename(name);
  return !base.startsWith('.') &&
      !name.startsWith('__MACOSX') &&
      _pageTypes.contains(p.posix.extension(base).toLowerCase());
}

class PageZip {
  final ByteSource source;
  final List<ZipEntry> entries;
  PageZip._(this.source, this.entries);

  /// Only the names of an archive of another kind: nothing is read from it.
  PageZip.listed(this.entries) : source = const _Nothing();

  /// A page is never this big; a spoiled archive must not ask for more.
  static const _most = 200 << 20;

  static Future<PageZip> open(ByteSource s) async {
    final length = await s.length();
    if (length < 22) throw const NotAZipException();
    final tail = length < 65557 ? length : 65557;
    final end = await s.read(length - tail, tail);
    final d = ByteData.sublistView(end);
    var e = end.length - 22;
    while (e >= 0 && d.getUint32(e, Endian.little) != 0x06054b50) {
      e--;
    }
    if (e < 0) throw const NotAZipException();
    final count = d.getUint16(e + 10, Endian.little);
    final size = d.getUint32(e + 12, Endian.little);
    final from = d.getUint32(e + 16, Endian.little);
    if (from + size > length || size > 64 << 20) throw const NotAZipException();
    final dir = await s.read(from, size);
    final b = ByteData.sublistView(dir);
    final list = <ZipEntry>[];
    var o = 0;
    for (var i = 0; i < count && o + 46 <= dir.length; i++) {
      if (b.getUint32(o, Endian.little) != 0x02014b50) break;
      final flags = b.getUint16(o + 8, Endian.little);
      final n = b.getUint16(o + 28, Endian.little);
      final x = b.getUint16(o + 30, Endian.little);
      final c = b.getUint16(o + 32, Endian.little);
      if (o + 46 + n > dir.length) break;
      final raw = Uint8List.sublistView(dir, o + 46, o + 46 + n);
      list.add(
        ZipEntry(
          boxName(raw).replaceAll('\\', '/'),
          b.getUint16(o + 10, Endian.little),
          b.getUint32(o + 20, Endian.little),
          b.getUint32(o + 24, Endian.little),
          b.getUint32(o + 42, Endian.little),
          flags & 1 != 0,
        ),
      );
      o += 46 + n + x + c;
    }
    return PageZip._(s, list);
  }

  /// The pages in reading order; only those of the folder [dir], if given.
  List<ZipEntry> pages([String? dir]) => [
    for (final e in entries)
      if (isPageName(e.name) &&
          e.size > 0 &&
          (dir == null || p.posix.dirname(e.name) == dir))
        e,
  ]..sort((a, b) => naturalCompare(a.name, b.name));

  /// Folders inside that hold pages, in order.
  List<String> get folders =>
      {for (final e in pages()) p.posix.dirname(e.name)}.toList()
        ..sort(naturalCompare);

  Future<int> _start(ZipEntry e) async {
    final h = await source.read(e.at, 30);
    final d = ByteData.sublistView(h);
    if (h.length < 30 || d.getUint32(0, Endian.little) != 0x04034b50) {
      throw const CorruptDataException('архив повреждён');
    }
    return e.at +
        30 +
        d.getUint16(26, Endian.little) +
        d.getUint16(28, Endian.little);
  }

  Future<Uint8List> read(ZipEntry e) async {
    if (e.locked) throw const CorruptDataException('архив под паролем');
    if (e.size > _most || e.packed > _most) {
      throw const CorruptDataException('страница слишком большая');
    }
    final raw = await source.read(await _start(e), e.packed);
    if (raw.length != e.packed) {
      throw const CorruptDataException('архив обрезан');
    }
    if (e.method == 0) return raw;
    if (e.method != 8) {
      throw const CorruptDataException('способ сжатия не поддерживается');
    }
    final out = ZLibDecoder(raw: true).convert(raw);
    return out is Uint8List ? out : Uint8List.fromList(out);
  }

  /// Takes a file stored as it is out into [target], piece by piece.
  Future<void> copyTo(ZipEntry e, File target) async {
    if (e.method != 0) {
      await target.writeAsBytes(await read(e));
      return;
    }
    final out = await target.open(mode: FileMode.write);
    try {
      final from = await _start(e);
      for (var at = 0; at < e.packed; at += 1 << 20) {
        final n = e.packed - at < 1 << 20 ? e.packed - at : 1 << 20;
        final b = await source.read(from + at, n);
        if (b.length != n) throw const CorruptDataException('архив обрезан');
        await out.writeFrom(b);
      }
    } finally {
      await out.close();
    }
  }

  /// Width and height of a page, by its beginning when that is enough.
  Future<(int, int)?> sizeOf(ZipEntry e) async {
    try {
      if (!e.locked && e.method == 0 && e.packed > 1 << 17) {
        final head = await source.read(await _start(e), 1 << 16);
        final s = imageSize(head);
        if (s != null && s.$1 > 0 && s.$2 > 0) return s;
      }
      final s = imageSize(await read(e));
      return s == null || s.$1 <= 0 || s.$2 <= 0 ? null : s;
    } catch (_) {
      return null;
    }
  }
}

/// Whether pages of these sizes are a strip to scroll (manhwa), not pages
/// to turn: most of them are much taller than wide.
bool looksLikeStrip(Iterable<(int, int)?> sizes) {
  final r = [
    for (final s in sizes)
      if (s != null) s.$2 / s.$1,
  ]..sort();
  return r.isNotEmpty && r[r.length ~/ 2] > 2;
}

/// Makes an archive piece by piece, everything as it is: pictures are
/// packed already, and a chapter must not lie in memory whole.
class ZipOut {
  final RandomAccessFile _sink;
  final _dir = BytesBuilder();
  var _at = 0;
  var _count = 0;
  ZipOut._(this._sink);

  static Future<ZipOut> create(File f) async =>
      ZipOut._(await f.open(mode: FileMode.write));

  int get length => _at;

  Future<void> addBytes(String name, Uint8List b) async {
    await _head(name, _crc(b), b.length);
    await _sink.writeFrom(b);
    _at += b.length;
  }

  Future<void> addFile(String name, File f) async {
    Stream<Uint8List> pieces() async* {
      final r = await f.open();
      try {
        while (true) {
          final b = await r.read(1 << 20);
          if (b.isEmpty) break;
          yield b;
        }
      } finally {
        await r.close();
      }
    }

    var crc = 0;
    var size = 0;
    await for (final b in pieces()) {
      crc = _crc(b, crc);
      size += b.length;
    }
    await _head(name, crc, size);
    await for (final b in pieces()) {
      await _sink.writeFrom(b);
      _at += b.length;
    }
  }

  Future<void> _head(String name, int crc, int size) async {
    // Without zip64 nothing past 4 GB can be pointed at.
    if (_at + size > 0xfff00000) {
      throw const FileSystemException('архив слишком большой');
    }
    final n = utf8.encode(name);
    final about = ByteData(26)
      ..setUint16(0, 20, Endian.little)
      ..setUint16(2, 0x800, Endian.little)
      ..setUint32(6, 0x00210000, Endian.little)
      ..setUint32(10, crc, Endian.little)
      ..setUint32(14, size, Endian.little)
      ..setUint32(18, size, Endian.little)
      ..setUint16(22, n.length, Endian.little);
    final a = about.buffer.asUint8List();
    final from = ByteData(4)..setUint32(0, _at, Endian.little);
    _dir
      ..add([0x50, 0x4b, 1, 2, 20, 0])
      ..add(a)
      ..add(List.filled(10, 0))
      ..add(from.buffer.asUint8List())
      ..add(n);
    await _sink.writeFrom([0x50, 0x4b, 3, 4, ...a, ...n]);
    _at += 30 + n.length;
    _count++;
  }

  Future<void> close({bool whole = true}) async {
    if (whole) {
      final d = _dir.takeBytes();
      await _sink.writeFrom(d);
      final end = ByteData(22)
        ..setUint32(0, 0x06054b50, Endian.little)
        ..setUint16(8, _count, Endian.little)
        ..setUint16(10, _count, Endian.little)
        ..setUint32(12, d.length, Endian.little)
        ..setUint32(16, _at, Endian.little);
      await _sink.writeFrom(end.buffer.asUint8List());
    }
    await _sink.close();
  }
}

final _table = () {
  final t = Uint32List(256);
  for (var i = 0; i < 256; i++) {
    var c = i;
    for (var k = 0; k < 8; k++) {
      c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
    t[i] = c;
  }
  return t;
}();

int _crc(List<int> b, [int from = 0]) {
  var c = from ^ 0xffffffff;
  for (final x in b) {
    c = _table[(c ^ x) & 255] ^ (c >> 8);
  }
  return c ^ 0xffffffff;
}
