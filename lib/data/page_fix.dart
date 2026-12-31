/// The pages of a chapter looked over and put right: which do not open,
/// which are poorer than the rest, better ones found in another file, and
/// the chapter written anew.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:path/path.dart' as p;

import '../core/avif.dart';
import '../core/image_size.dart';
import '../core/natural_sort.dart';
import '../services/platform_services.dart' show PlatformServices;
import 'manga.dart';
import 'models.dart';
import 'page_zip.dart';
import 'phone_folder.dart' show sealed;
import 'vault.dart';

/// A page wherever it lies: in the chapter, in another file, by itself.
class PageSource {
  final String name;
  final Future<Uint8List> Function() read;
  const PageSource(this.name, this.read);

  factory PageSource.of(PageZip z, ZipEntry e) =>
      PageSource(p.posix.basename(e.name), () => z.read(e));
  factory PageSource.file(File f, [String? name]) =>
      PageSource(name ?? p.basename(f.path), f.readAsBytes);
}

/// What a page turned out to be.
class PageFacts {
  final int bytes;
  final int width, height;
  final String format;

  /// Why it cannot be read well; '' = all of it is there.
  final String fault;

  /// How much is drawn on it: an empty page weighs little and is not poor.
  final double detail;

  /// Its look in 64 bits; null when it does not open.
  final int? hash;

  /// The share of points with a colour of their own: the yellow of old paper
  /// or a tint over the whole page is none.
  final double colour;
  const PageFacts({
    this.bytes = 0,
    this.width = 0,
    this.height = 0,
    this.format = '',
    this.fault = '',
    this.detail = 0,
    this.hash,
    this.colour = 0,
  });

  bool get coloured => colour > 0.03;

  bool get broken => fault.isNotEmpty;
  bool get measured => width > 0 && height > 0;

  /// Bytes for a point, 0 for kinds that lose nothing: there it speaks of
  /// the drawing, not of the quality.
  double get density =>
      measured && const {'JPEG', 'WebP', 'AVIF'}.contains(format)
      ? bytes / (width * height)
      : 0;
}

/// The kind of picture by its first bytes, not by its name; '' = none known.
String pictureFormat(Uint8List b) {
  bool at(int o, List<int> l) {
    if (b.length < o + l.length) return false;
    for (var i = 0; i < l.length; i++) {
      if (b[o + i] != l[i]) return false;
    }
    return true;
  }

  if (at(0, [0xFF, 0xD8])) return 'JPEG';
  if (at(0, [0x89, 0x50, 0x4E, 0x47])) return 'PNG';
  if (at(0, [0x47, 0x49, 0x46])) return 'GIF';
  if (at(0, [0x42, 0x4D])) return 'BMP';
  if (at(0, [0x52, 0x49, 0x46, 0x46]) && at(8, [0x57, 0x45, 0x42, 0x50])) {
    return 'WebP';
  }
  if (at(4, [0x66, 0x74, 0x79, 0x70])) return isAvif(b) ? 'AVIF' : 'HEIC';
  if (at(0, [0x49, 0x49, 0x2A, 0]) || at(0, [0x4D, 0x4D, 0, 0x2A])) {
    return 'TIFF';
  }
  return '';
}

/// Whether the file stops before its end: such a page may still open, with
/// its lower part grey.
bool cutShort(Uint8List b) {
  bool has(List<int> end) {
    // Other data may follow the end; an end at the very start is that of
    // the small picture inside.
    final from = math.max(2, b.length - 4096);
    for (var i = b.length - end.length; i >= from; i--) {
      var k = 0;
      while (k < end.length && b[i + k] == end[k]) {
        k++;
      }
      if (k == end.length) return true;
    }
    return false;
  }

  switch (pictureFormat(b)) {
    case 'JPEG':
      return !has(const [0xFF, 0xD9]);
    case 'PNG':
      return !has(ascii.encode('IEND'));
    case 'WebP':
      return ByteData.sublistView(b).getUint32(4, Endian.little) + 8 >
          b.length + 1;
    case 'BMP':
      return b.length > 6 &&
          ByteData.sublistView(b).getUint32(2, Endian.little) > b.length;
    case 'GIF':
      return !has(const [0x3B]);
    case 'AVIF' || 'HEIC':
      // Made of boxes: the last must end with the file.
      final d = ByteData.sublistView(b);
      for (var o = 0; o + 8 <= b.length;) {
        final n = d.getUint32(o);
        if (n < 8) return false;
        o += n;
        if (o > b.length) return true;
      }
      return false;
    default:
      return false;
  }
}

Future<PageFacts> lookAtPage(PageSource s) async {
  final Uint8List b;
  try {
    b = await s.read();
  } catch (_) {
    return const PageFacts(fault: 'не достаётся из файла главы');
  }
  final format = pictureFormat(b);
  var (w, h) = imageSize(b) ?? (0, 0);
  if (b.isEmpty || format.isEmpty) {
    return PageFacts(
      bytes: b.length,
      fault: b.isEmpty ? 'файл пустой' : 'внутри не картинка',
    );
  }
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(await drawable(b));
    final about = await ui.ImageDescriptor.encoded(buffer);
    w = about.width;
    h = about.height;
    final codec = await about.instantiateCodec(
      targetWidth: _wide,
      targetHeight: _tall,
    );
    final f = await codec.getNextFrame();
    final data = await f.image.toByteData();
    f.image.dispose();
    codec.dispose();
    about.dispose();
    buffer.dispose();
    final (hash, detail) = _lookOf(data!);
    final fault = cutShort(b)
        ? 'файл обрезан, часть страницы пропала'
        : _allGreen(data)
        ? 'цвета испорчены, страница вся зелёная'
        : '';
    return PageFacts(
      bytes: b.length,
      width: w,
      height: h,
      format: format,
      fault: fault,
      detail: detail,
      hash: hash,
      colour: _colourOf(data),
    );
  } catch (_) {
    return PageFacts(
      bytes: b.length,
      width: math.max(0, w),
      height: math.max(0, h),
      format: format,
      fault: cutShort(b) ? 'файл обрезан' : 'картинка испорчена',
    );
  }
}

const _wide = 90, _tall = 80;

/// What a site makes of a picture it did not understand: green all over, the
/// white too. A drawing of a wood has something else in it.
bool _allGreen(ByteData d) {
  var green = 0;
  for (var i = 0; i < _wide * _tall; i++) {
    final (r, g, b) = (
      d.getUint8(i * 4),
      d.getUint8(i * 4 + 1),
      d.getUint8(i * 4 + 2),
    );
    if (g > 60 && r < g * 0.45 && b < g * 0.45) green++;
  }
  return green >= _wide * _tall * 0.95;
}

/// The look (brighter than the field to the right, 9×8 fields) and how much
/// is drawn.
(int, double) _lookOf(ByteData d) {
  final grey = List.filled(_wide * _tall, 0);
  for (var i = 0; i < grey.length; i++) {
    grey[i] =
        (d.getUint8(i * 4) * 3 +
            d.getUint8(i * 4 + 1) * 6 +
            d.getUint8(i * 4 + 2)) ~/
        10;
  }
  final field = List.filled(72, 0);
  var drawn = 0;
  for (var y = 0; y < _tall; y++) {
    for (var x = 0; x < _wide; x++) {
      final g = grey[y * _wide + x];
      field[y ~/ 10 * 9 + x ~/ 10] += g;
      if (x > 0) drawn += (g - grey[y * _wide + x - 1]).abs();
    }
  }
  var hash = 0;
  for (var y = 0; y < 8; y++) {
    for (var x = 0; x < 8; x++) {
      final (a, b) = (field[y * 9 + x], field[y * 9 + x + 1]);
      // A little difference is the noise of packing.
      hash = (hash << 1) | (a > b + 100 ? 1 : 0);
    }
  }
  return (hash, drawn / grey.length);
}

double _colourOf(ByteData d) {
  const n = _wide * _tall;
  (int, int) tint(int i) {
    final g = d.getUint8(i * 4 + 1);
    return (d.getUint8(i * 4) - g, d.getUint8(i * 4 + 2) - g);
  }

  var red = 0, blue = 0;
  for (var i = 0; i < n; i++) {
    final (r, b) = tint(i);
    red += r;
    blue += b;
  }
  var own = 0;
  for (var i = 0; i < n; i++) {
    final (r, b) = tint(i);
    if ((r - red / n).abs() > 28 || (b - blue / n).abs() > 28) own++;
  }
  return own / n;
}

int differ(int a, int b) {
  var x = a ^ b, n = 0;
  while (x != 0) {
    x &= x - 1;
    n++;
  }
  return n;
}

/// What a page of the chapter usually is, by its better ones: half of them
/// may be poor.
class PageNorm {
  final int width;
  final double density, detail;
  const PageNorm(this.width, this.density, this.detail);

  static double _at(List<double> l, double share) =>
      l.isEmpty ? 0 : (l..sort())[((l.length - 1) * share).floor()];

  static double _dense(List<double> l) => l.length < 4 ? 0 : _at(l, 0.8);

  /// [least]: the width of the other chapters, when known.
  factory PageNorm.of(Iterable<PageFacts?> all, {int least = 0}) {
    final l = [
      for (final f in all)
        if (f != null && !f.broken && f.measured) f,
    ];
    // Two pages in one picture are wider for that alone.
    final upright = l.where((f) => f.width <= f.height).toList();
    final of = upright.isEmpty ? l : upright;
    return PageNorm(
      math.max(least, _at([for (final f in of) f.width * 1.0], 0.8).round()),
      _dense([
        for (final f in l)
          if (f.density > 0) f.density,
      ]),
      _at([for (final f in l) f.detail], 0.5),
    );
  }

  /// Why [f] is poorer than the others; '' = it is not.
  String poor(PageFacts f) {
    if (f.broken || !f.measured) return '';
    if (f.width < width * 0.75) {
      return 'мельче остальных: ширина ${f.width} вместо $width';
    }
    if (f.density > 0 &&
        f.density < density * 0.3 &&
        f.detail >= detail * 0.6) {
      return 'сжата сильнее остальных, может быть мутной';
    }
    return '';
  }
}

/// For each of [mine] the page of [theirs] that shows the same, or null.
/// Pages that do not open are found by their neighbours. The second is false
/// when the two hardly look alike: then it goes by the count, if at all.
/// [like]: another measure than the look, up to 20; below 0 is no pair.
/// [few]: only the ends may overlap, what was found is given as it is.
(List<int?>, bool) matchPages(
  List<int?> mine,
  List<int?> theirs, {
  double Function(int i, int j)? like,
  bool few = false,
}) {
  final n = mine.length, m = theirs.length;
  // The best way through both in order: a like pair is worth more the more
  // alike it is, a page that does not open a little with anything.
  double pair(int i, int j) {
    final (a, b) = (mine[i], theirs[j]);
    if (a == null || b == null) return 1;
    if (like != null) return like(i, j);
    final d = differ(a, b);
    return d <= 14 ? 20.0 - d : -4;
  }

  final best = List.generate(n + 1, (_) => List.filled(m + 1, 0.0));
  // Following the pair before is worth a little: no holes without need.
  final run = List.generate(n + 1, (_) => List.filled(m + 1, false));
  for (var i = 1; i <= n; i++) {
    for (var j = 1; j <= m; j++) {
      final s = pair(i - 1, j - 1);
      final on =
          best[i - 1][j - 1] + s + (run[i - 1][j - 1] || i + j == 2 ? 0.5 : 0);
      final off = math.max(best[i - 1][j], best[i][j - 1]);
      run[i][j] = on > off;
      best[i][j] = math.max(on, off);
    }
  }
  final out = List<int?>.filled(n, null);
  var alike = 0;
  for (var i = n, j = m; i > 0 && j > 0;) {
    if (run[i][j]) {
      i--;
      j--;
      if (pair(i, j) >= 0) {
        out[i] = j;
        if (mine[i] != null && theirs[j] != null) alike++;
      }
    } else if (best[i - 1][j] >= best[i][j - 1]) {
      i--;
    } else {
      j--;
    }
  }
  final seen = mine.nonNulls.length;
  if (few || seen > 0 && alike * 2 >= math.min(seen, theirs.nonNulls.length)) {
    return (out, true);
  }
  // Nothing to go by but the count.
  return ([for (var i = 0; i < n; i++) n == m ? i : null], seen == 0 && n == m);
}

/// For each of [mine] the most alike of [theirs], in whatever order they
/// stand: illustrations of a book. False = none is alike.
(List<int?>, bool) likePictures(List<int?> mine, List<int?> theirs) {
  final (inOrder, _) = matchPages(mine, theirs);
  int far(int? a, int j) =>
      a == null || theirs[j] == null ? 99 : differ(a, theirs[j]!);
  final out = <int?>[];
  for (final (i, a) in mine.indexed) {
    // Its place in the order settles between two that look the same.
    var best = inOrder[i];
    var d = best == null ? 11 : far(a, best);
    for (var j = 0; j < theirs.length; j++) {
      if (far(a, j) < d) (best, d) = (j, far(a, j));
    }
    out.add(d <= 10 ? best : null);
  }
  return (out, out.any((x) => x != null));
}

/// The chapter written into [out] with [pages] in this order. A page that
/// cannot be got out of the old file keeps its place, still unreadable.
Future<void> writePages(
  File out,
  List<PageSource> pages, {
  PageZip? rest,
  void Function(int done)? onPage,
}) async {
  final z = await ZipOut.create(out);
  final wide = math.max(3, '${pages.length}'.length);
  var whole = false;
  try {
    for (final (i, s) in pages.indexed) {
      Uint8List b;
      try {
        b = await s.read();
      } catch (_) {
        b = Uint8List(0);
      }
      if (b.isEmpty) b = utf8.encode('?');
      final e = switch (pictureFormat(b)) {
        'JPEG' => '.jpg',
        '' => isPageName(s.name) ? p.extension(s.name).toLowerCase() : '.jpg',
        final f => '.${f.toLowerCase()}',
      };
      await z.addBytes('${'${i + 1}'.padLeft(wide, '0')}$e', b);
      onPage?.call(i + 1);
    }
    // What says whose chapter it is (ComicInfo.xml) goes along.
    for (final e in rest?.entries ?? const <ZipEntry>[]) {
      if (isPageName(e.name) || e.size == 0 || e.size > 1 << 20) continue;
      try {
        await z.addBytes(e.name, await rest!.read(e));
      } catch (_) {
        // Not a page: the chapter does without it.
      }
    }
    whole = true;
  } finally {
    await z.close(whole: whole);
  }
}

Attachment? chapterFile(Node n, Chapter c) =>
    n.attachments.where((a) => a.id == c.att).firstOrNull;

/// Puts [f] in place of the pages of chapter [id]; the pages as they were
/// stay beside it for [oldPagesBack]. [placeOf]: where the page of the old
/// number is now.
Future<void> putPages(
  Vault v,
  Node n,
  String id,
  File f, {
  int Function(int page)? placeOf,
}) async {
  final c = chaptersOf(n).firstWhere((c) => c.id == id);
  final a = chapterFile(n, c)!;
  final now = await v.replaceEdited(n, a, f, name: a.name);
  if (!await v.sameContent(f, now.id)) {
    // Written badly (no room, a worn memory): as it was.
    await v.revertEdited(now);
    SealedSource.forget();
    throw const FileSystemException('глава не записалась');
  }
  await _tell(v, n, id, now, placeOf);
}

/// [f] in place of page [page] of chapter [c]; the pages as they were are
/// kept for [oldPagesBack].
Future<void> replacePage(
  Vault v,
  PlatformServices s,
  Node n,
  Chapter c,
  int page,
  File f,
) async {
  final zip = await PageZip.open(sealed(v, c.att));
  final free = await s.freeSpace();
  if (free != null && free < c.size * 2 + (50 << 20)) {
    throw const FileSystemException('No space');
  }
  final out = File('${(await s.tempDir()).path}/pages_${newId()}.zip');
  try {
    await writePages(out, [
      for (final (i, e) in zip.pages().indexed)
        i == page ? PageSource.file(f) : PageSource.of(zip, e),
    ], rest: zip);
    await putPages(v, n, c.id, out);
  } finally {
    if (await out.exists()) await out.delete();
  }
}

Future<void> _tell(
  Vault v,
  Node n,
  String id,
  Attachment now,
  int Function(int page)? placeOf,
) async {
  SealedSource.forget();
  final z = await PageZip.open(sealed(v, now.id));
  final pages = z.pages().length;
  final list = chaptersOf(n);
  for (final c in list) {
    if (c.id != id) continue;
    c
      ..att = now.id
      ..size = now.size
      ..pages = pages
      // The copy in the archive has the other pages: freeing the room by it
      // would lose these.
      ..sent = 0;
  }
  setChapters(n, list);
  if (mangaPlace(n) case final at? when at.chapter == id) {
    final int to = (placeOf?.call(at.page) ?? at.page).clamp(
      0,
      math.max(0, pages - 1),
    );
    setMangaPlace(n, (
      chapter: id,
      page: to,
      into: to == at.page ? at.into : 0,
    ));
  }
  await v.save(n);
}

/// The pages of chapter [id] as they were before the first change.
Future<bool> oldPagesBack(Vault v, Node n, String id) async {
  final c = chaptersOf(n).where((c) => c.id == id).firstOrNull;
  final a = c == null ? null : chapterFile(n, c);
  final was = a == null ? null : await v.revertEdited(a);
  if (was == null) return false;
  await _tell(v, n, id, was, null);
  return true;
}

/// Chapters of [n] whose former pages are still kept, and their weight.
Map<String, int> oldPagesOf(Node n) => {
  for (final c in chaptersOf(n))
    if (chapterFile(n, c) case Attachment(orig: _?, :final origSize))
      c.id: origSize ?? 0,
};

Future<void> dropOldPages(Vault v, Node n, Iterable<String> ids) async {
  for (final c in chaptersOf(n)) {
    if (!ids.contains(c.id)) continue;
    if (chapterFile(n, c) case final a?) await v.dropOriginal(a);
  }
}

/// Pictures of [files] in the order of their names; an archive gives its
/// pages, one that holds several folders each of them apart.
Future<List<(String, List<PageSource>)>> donorsIn(
  List<(File, String)> files,
) async {
  final loose = <PageSource>[];
  final out = <(String, List<PageSource>)>[];
  for (final (f, name) in [
    ...files,
  ]..sort((a, b) => naturalCompare(a.$2, b.$2))) {
    if (isPageName(name)) {
      loose.add(PageSource.file(f, name));
      continue;
    }
    final z = await PageZip.open(FileSource(f));
    final base = p.basenameWithoutExtension(name);
    for (final d in z.folders) {
      out.add((
        z.folders.length == 1 ? base : '$base / ${p.posix.basename(d)}',
        [for (final e in z.pages(d)) PageSource.of(z, e)],
      ));
    }
  }
  if (loose.isNotEmpty) out.insert(0, ('Картинки', loose));
  return out;
}
