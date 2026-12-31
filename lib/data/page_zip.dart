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

  Stream<Uint8List> pieces(int from, int to) async* {
    final f = await file.open();
    try {
      await f.setPosition(from);
      for (var at = from; at < to;) {
        final b = await f.read(to - at < 1 << 20 ? to - at : 1 << 20);
        if (b.isEmpty) throw const CorruptDataException('файл обрезан');
        yield b;
        at += b.length;
      }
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
  final int crc;

  /// Kept as they are when it moves to another archive.
  final int flags, stamp, attrs;
  final Uint8List? extra;
  const ZipEntry(
    this.name,
    this.method,
    this.packed,
    this.size,
    this.at,
    this.locked, {
    this.crc = 0,
    this.flags = 0,
    this.stamp = 0x00210000,
    this.attrs = 0,
    this.extra,
  });

  bool get isDir => name.endsWith('/');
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
  '.jpe',
  '.heic',
  '.heif',
  '.tif',
  '.tiff',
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

  /// The note at the end of the archive.
  final String comment;
  PageZip._(this.source, this.entries, this.comment);

  /// Only the names of an archive of another kind: nothing is read from it.
  PageZip.listed(this.entries) : source = const _Nothing(), comment = '';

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
    var count = d.getUint16(e + 10, Endian.little);
    var size = d.getUint32(e + 12, Endian.little);
    var from = d.getUint32(e + 16, Endian.little);
    final said = d.getUint16(e + 20, Endian.little);
    var comment = '';
    if (said > 0 && e + 22 + said <= end.length) {
      comment = utf8.decode(
        Uint8List.sublistView(end, e + 22, e + 22 + said),
        allowMalformed: true,
      );
    }
    // Past 4 GB (or 65535 files) the numbers stand in a record of their own.
    if (count == 0xffff || size == 0xffffffff || from == 0xffffffff) {
      final l = e - 20;
      if (l >= 0 && d.getUint32(l, Endian.little) == 0x07064b50) {
        final r = await s.read(d.getUint64(l + 8, Endian.little), 56);
        final b = ByteData.sublistView(r);
        if (r.length < 56 || b.getUint32(0, Endian.little) != 0x06064b50) {
          throw const NotAZipException();
        }
        count = b.getUint64(32, Endian.little);
        size = b.getUint64(40, Endian.little);
        from = b.getUint64(48, Endian.little);
      }
    }
    if (from + size > length || size > 256 << 20) {
      throw const NotAZipException();
    }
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
      if (o + 46 + n + x > dir.length) break;
      final raw = Uint8List.sublistView(dir, o + 46, o + 46 + n);
      var packed = b.getUint32(o + 20, Endian.little);
      var whole = b.getUint32(o + 24, Endian.little);
      var at = b.getUint32(o + 42, Endian.little);
      final keep = BytesBuilder();
      for (var q = o + 46 + n; q + 4 <= o + 46 + n + x;) {
        final id = b.getUint16(q, Endian.little);
        final len = b.getUint16(q + 2, Endian.little);
        if (q + 4 + len > o + 46 + n + x) break;
        if (id == 1) {
          var w = q + 4;
          int next(int was) {
            if (was != 0xffffffff || w + 8 > q + 4 + len) return was;
            w += 8;
            return b.getUint64(w - 8, Endian.little);
          }

          whole = next(whole);
          packed = next(packed);
          at = next(at);
        } else if (id == 0x9901) {
          // How it is locked; the rest is of no use elsewhere.
          keep.add(Uint8List.sublistView(dir, q, q + 4 + len));
        }
        q += 4 + len;
      }
      list.add(
        ZipEntry(
          boxName(raw).replaceAll('\\', '/'),
          b.getUint16(o + 10, Endian.little),
          packed,
          whole,
          at,
          flags & 1 != 0,
          crc: b.getUint32(o + 16, Endian.little),
          flags: flags,
          stamp: b.getUint32(o + 12, Endian.little),
          attrs: b.getUint32(o + 38, Endian.little),
          extra: keep.isEmpty ? null : keep.takeBytes(),
        ),
      );
      o += 46 + n + x + c;
    }
    return PageZip._(s, list, comment);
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

  /// The bytes of [e] as they lie in the archive, [from]..[to] of them.
  Stream<Uint8List> raw(ZipEntry e, {int from = 0, int? to}) async* {
    final start = await _start(e);
    final end = to ?? e.packed;
    for (var at = from; at < end; at += 1 << 20) {
      final n = end - at < 1 << 20 ? end - at : 1 << 20;
      final b = await source.read(start + at, n);
      if (b.length != n) throw const CorruptDataException('архив обрезан');
      yield b;
    }
  }

  /// The file itself, piece by piece, however big.
  Stream<List<int>> plain(ZipEntry e) {
    if (e.locked) throw const CorruptDataException('архив под паролем');
    return switch (e.method) {
      0 => raw(e),
      8 => raw(e).cast<List<int>>().transform(ZLibDecoder(raw: true)),
      _ => throw const CorruptDataException('способ сжатия не поддерживается'),
    };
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

  /// Takes a file out into [target], piece by piece.
  Future<void> copyTo(ZipEntry e, File target) async {
    final out = await target.open(mode: FileMode.write);
    try {
      await for (final b in plain(e)) {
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
      // Packed: only its beginning is unpacked. All pages of a chapter
      // unpacked whole held the screen for a second.
      if (!e.locked && e.method == 8 && e.packed > 1 << 16) {
        final head = await source.read(await _start(e), 1 << 16);
        final f = RawZLibFilter.inflateFilter(raw: true)
          ..process(head, 0, head.length);
        final out = BytesBuilder(copy: false);
        for (List<int>? b; (b = f.processed(end: false)) != null;) {
          out.add(b!);
        }
        final s = imageSize(out.takeBytes());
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

  Future<void> addBytes(String name, Uint8List b) => addStream(
    ZipEntry(name, 0, b.length, b.length, 0, false),
    Stream.value(b),
  );

  Future<void> addFile(String name, File f) async {
    final size = await f.length();
    await addStream(
      ZipEntry(name, 0, size, size, 0, false),
      FileSource(f).pieces(0, size),
    );
  }

  /// [bytes] go in as they are: [about] says how they are packed. For a
  /// file not packed its sum is counted on the way (0 in [about]) or
  /// compared with what it says. Gives the sum of the bytes written.
  Future<int> addStream(ZipEntry about, Stream<List<int>> bytes) async {
    final n = utf8.encode(about.name);
    final extra = about.extra ?? Uint8List(0);
    final big = about.packed >= _far || about.size >= _far;
    final far = _at >= _far;
    // A lock made with the time of the file is checked by it only while
    // this bit is set; the sums then follow the file.
    final after = about.locked && about.flags & 8 != 0;
    final flags = 0x800 | (about.locked ? 1 : 0) | (after ? 8 : 0);
    ByteData head(int crc) => ByteData(26)
      ..setUint16(0, big || far ? 45 : 20, Endian.little)
      ..setUint16(2, flags, Endian.little)
      ..setUint16(4, about.method, Endian.little)
      ..setUint32(6, about.stamp, Endian.little)
      ..setUint32(10, crc, Endian.little)
      ..setUint32(14, big ? 0xffffffff : about.packed, Endian.little)
      ..setUint32(18, big ? 0xffffffff : about.size, Endian.little)
      ..setUint16(22, n.length, Endian.little);
    final sizes = big ? _wide([about.size, about.packed]) : Uint8List(0);
    final start = _at;
    final local = head(about.crc)
      ..setUint16(24, sizes.length + extra.length, Endian.little);
    await _sink.writeFrom([
      ...[0x50, 0x4b, 3, 4],
      ...local.buffer.asUint8List(),
      ...n,
      ...sizes,
      ...extra,
    ]);
    _at += 30 + n.length + sizes.length + extra.length;
    var sum = 0;
    var wrote = 0;
    await for (final b in bytes) {
      sum = crc32(b, sum);
      await _sink.writeFrom(b);
      wrote += b.length;
    }
    _at += wrote;
    if (wrote != about.packed) {
      throw CorruptDataException('«${about.name}» обрезан');
    }
    var crc = about.crc;
    if (about.method == 0 && !about.locked) {
      if (crc == 0 && sum != 0) {
        crc = sum;
        await _sink.setPosition(start + 14);
        await _sink.writeFrom(_u32(crc));
        await _sink.setPosition(_at);
      } else if (crc != sum) {
        throw CorruptDataException('«${about.name}» повреждён');
      }
    }
    if (after) {
      final d = ByteData(big ? 24 : 16)
        ..setUint32(0, 0x08074b50, Endian.little)
        ..setUint32(4, crc, Endian.little);
      if (big) {
        d
          ..setUint64(8, about.packed, Endian.little)
          ..setUint64(16, about.size, Endian.little);
      } else {
        d
          ..setUint32(8, about.packed, Endian.little)
          ..setUint32(12, about.size, Endian.little);
      }
      await _sink.writeFrom(d.buffer.asUint8List());
      _at += d.lengthInBytes;
    }
    final wide = big || far
        ? _wide([
            if (big) ...[about.size, about.packed],
            if (far) start,
          ])
        : Uint8List(0);
    final central = head(crc)
      ..setUint16(24, wide.length + extra.length, Endian.little);
    final rest = ByteData(14)
      ..setUint32(6, about.attrs, Endian.little)
      ..setUint32(10, far ? 0xffffffff : start, Endian.little);
    _dir
      ..add([0x50, 0x4b, 1, 2, 45, 0])
      ..add(central.buffer.asUint8List())
      ..add(rest.buffer.asUint8List())
      ..add(n)
      ..add(wide)
      ..add(extra);
    _count++;
    return sum;
  }

  static const _far = 0xffffffff;

  static Uint8List _wide(List<int> l) {
    final d = ByteData(4 + l.length * 8)
      ..setUint16(0, 1, Endian.little)
      ..setUint16(2, l.length * 8, Endian.little);
    for (final (i, x) in l.indexed) {
      d.setUint64(4 + i * 8, x, Endian.little);
    }
    return d.buffer.asUint8List();
  }

  static Uint8List _u32(int x) =>
      (ByteData(4)..setUint32(0, x, Endian.little)).buffer.asUint8List();

  Future<void> close({bool whole = true, String comment = ''}) async {
    if (whole) {
      final d = _dir.takeBytes();
      final said = utf8.encode(comment);
      await _sink.writeFrom(d);
      final far = _at >= _far || _count >= 0xffff || d.length >= _far;
      if (far) {
        final r = ByteData(76)
          ..setUint32(0, 0x06064b50, Endian.little)
          ..setUint64(4, 44, Endian.little)
          ..setUint16(12, 45, Endian.little)
          ..setUint16(14, 45, Endian.little)
          ..setUint64(24, _count, Endian.little)
          ..setUint64(32, _count, Endian.little)
          ..setUint64(40, d.length, Endian.little)
          ..setUint64(48, _at, Endian.little)
          ..setUint32(56, 0x07064b50, Endian.little)
          ..setUint64(64, _at + d.length, Endian.little)
          ..setUint32(72, 1, Endian.little);
        await _sink.writeFrom(r.buffer.asUint8List());
      }
      final end = ByteData(22)
        ..setUint32(0, 0x06054b50, Endian.little)
        ..setUint16(8, far ? 0xffff : _count, Endian.little)
        ..setUint16(10, far ? 0xffff : _count, Endian.little)
        ..setUint32(12, far ? _far : d.length, Endian.little)
        ..setUint32(16, far ? _far : _at, Endian.little)
        ..setUint16(20, said.length, Endian.little);
      await _sink.writeFrom(end.buffer.asUint8List());
      await _sink.writeFrom(said);
      await _sink.flush();
    }
    await _sink.close();
  }
}

/// Eight tables: eight bytes at a time, for files of gigabytes.
final _tables = () {
  final t = [for (var i = 0; i < 8; i++) Uint32List(256)];
  for (var i = 0; i < 256; i++) {
    var c = i;
    for (var k = 0; k < 8; k++) {
      c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
    t[0][i] = c;
  }
  for (var i = 0; i < 256; i++) {
    for (var k = 1; k < 8; k++) {
      final c = t[k - 1][i];
      t[k][i] = t[0][c & 255] ^ (c >> 8);
    }
  }
  return t;
}();

/// The usual sum of zip files; [from] = the sum of what came before.
int crc32(List<int> bytes, [int from = 0]) {
  final b = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  final [t0, t1, t2, t3, t4, t5, t6, t7] = _tables;
  var c = from ^ 0xffffffff;
  var i = 0;
  for (final to = b.length - 7; i < to; i += 8) {
    c ^= b[i] | b[i + 1] << 8 | b[i + 2] << 16 | b[i + 3] << 24;
    c =
        t7[c & 255] ^
        t6[c >> 8 & 255] ^
        t5[c >> 16 & 255] ^
        t4[c >> 24] ^
        t3[b[i + 4]] ^
        t2[b[i + 5]] ^
        t1[b[i + 6]] ^
        t0[b[i + 7]];
  }
  for (; i < b.length; i++) {
    c = t0[(c ^ b[i]) & 255] ^ (c >> 8);
  }
  return c ^ 0xffffffff;
}
