/// Cuts a manhwa between its pictures ([planScenes]) and writes the chapter
/// anew beside the old one, which is deleted only when the new one is
/// accepted. The translation, the phrases and the place of reading move along.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data' show BytesBuilder;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../core/avif.dart';
import '../core/image_size.dart';
import '../core/moving.dart';
import '../data/comic_info.dart' show isComicInfo;
import '../data/manga.dart';
import '../data/manga_archive.dart' show deleteChapters;
import '../data/models.dart';
import '../data/page_fix.dart' show chapterFile;
import '../data/page_order.dart' show ReadWay;
import '../data/page_words.dart';
import '../data/page_zip.dart';
import '../data/phone_folder.dart' show putChapter, sealed;
import '../data/photo_look.dart' show Box;
import '../data/strip_scenes.dart';
import '../data/vault.dart';
import 'background_work.dart';
import 'comic_words.dart';
import 'platform_services.dart';

/// A page looked over; [small]: the same picture [smallWide] points wide,
/// RGBA.
typedef StripPage = ({StripRows rows, Uint8List small, int smallHeight});

const smallWide = 180;

const _atOnce = 4000;

/// Null: the page does not open.
Future<StripPage?> lookAtStrip(PlatformServices s, Uint8List bytes) async {
  final size = imageSize(bytes);
  if (size != null) {
    final (w, h) = size;
    final got = <StripPage>[];
    final moves = isMoving(bytes);
    for (var top = 0; top < h; top += _atOnce) {
      final part = await s.imagePart(bytes, top, math.min(_atOnce, h - top));
      if (part == null) break;
      final (rgba, pw, ph) = (part.rgba, part.width, part.height);
      got.add(await _read(rgba, pw, ph));
    }
    if (got.isNotEmpty && got.fold(0, (a, x) => a + x.rows.height) == h) {
      final small = BytesBuilder(copy: false);
      for (final x in got) {
        small.add(x.small);
      }
      return (
        rows: joinedRows([for (final x in got) x.rows], moves: moves),
        small: small.takeBytes(),
        smallHeight: got.fold<int>(0, (a, x) => a + x.smallHeight),
      );
    }
    if (w <= 0) return null;
  }
  final x = await _whole(bytes);
  if (x == null) return null;
  final r = await _read(x.$1, x.$2, x.$3);
  return !isMoving(bytes)
      ? r
      : (
          rows: joinedRows([r.rows], moves: true),
          small: r.small,
          smallHeight: r.smallHeight,
        );
}

Future<StripPage> _read(Uint8List rgba, int w, int h) => Isolate.run(() {
  final sh = math.max(1, (h * smallWide / w).round());
  final small = Uint8List(smallWide * sh * 4);
  for (var y = 0; y < sh; y++) {
    final from = y * h ~/ sh, to = math.max(from + 1, (y + 1) * h ~/ sh);
    for (var x = 0; x < smallWide; x++) {
      final l = x * w ~/ smallWide;
      final r = math.max(l + 1, (x + 1) * w ~/ smallWide);
      // Four points of the field are enough for a small picture.
      var (cr, cg, cb) = (0, 0, 0);
      for (final (fx, fy) in [
        (l, from),
        (r - 1, from),
        (l, to - 1),
        (r - 1, to - 1),
      ]) {
        final o = (fy * w + fx) * 4;
        cr += rgba[o];
        cg += rgba[o + 1];
        cb += rgba[o + 2];
      }
      final o = (y * smallWide + x) * 4;
      small[o] = cr >> 2;
      small[o + 1] = cg >> 2;
      small[o + 2] = cb >> 2;
      small[o + 3] = 255;
    }
  }
  return (rows: readRows(rgba, w, h), small: small, smallHeight: sh);
});

Future<(Uint8List, int, int)?> _whole(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodecFromBuffer(
      await ui.ImmutableBuffer.fromUint8List(await drawable(bytes)),
    );
    final im = (await codec.getNextFrame()).image;
    final d = await im.toByteData();
    final out = d == null
        ? null
        : (d.buffer.asUint8List(), im.width, im.height);
    im.dispose();
    codec.dispose();
    return out;
  } catch (_) {
    return null;
  }
}

/// Writes [parts] of pages into [out] as one picture [width] points wide.
Future<void> writeScene(
  PlatformServices s,
  List<ScenePart> parts,
  int width,
  Future<Uint8List> Function(int page) read,
  File out,
) async {
  final rows = <RowsPart>[
    for (final x in parts)
      (picture: await read(x.page), top: x.top, rows: x.rows, height: x.height),
  ];
  if (await s.joinRows(rows, width: width, out: out)) return;
  // Kinds the phone does not read in pieces, and where there is no phone.
  final open = <(Uint8List, int, int)>[];
  for (final x in rows) {
    open.add(
      await _whole(x.picture) ??
          (throw const FormatException('страница не открывается')),
    );
  }
  final cut = [for (final x in rows) (x.top, x.rows, x.height)];
  await out.writeAsBytes(await _joined(open, cut, width));
}

Future<Uint8List> _joined(
  List<(Uint8List, int, int)> open,
  List<(int, int, int)> cut,
  int width,
) => Isolate.run(() {
  final whole = img.Image(
    width: width,
    height: cut.fold(0, (a, c) => a + c.$3),
  );
  var y = 0;
  for (final (i, (rgba, w, _)) in open.indexed) {
    final (top, rows, height) = cut[i];
    var part = img.Image.fromBytes(
      width: w,
      height: rows,
      bytes: Uint8List.sublistView(
        rgba,
        top * w * 4,
        (top + rows) * w * 4,
      ).sublist(0).buffer,
      numChannels: 4,
    );
    if (w != width || rows != height) {
      part = img.copyResize(
        part,
        width: width,
        height: height,
        interpolation: img.Interpolation.average,
      );
    }
    img.compositeImage(
      whole,
      part,
      dstX: 0,
      dstY: y,
      blend: img.BlendMode.direct,
    );
    y += height;
  }
  return img.encodeJpg(whole, quality: 95);
});

/// How a chapter is to be cut.
class SceneWay {
  final SceneMode mode;

  /// Long empty places are made short.
  final bool tight;
  const SceneWay(this.mode, {this.tight = false});
  double? get gap => tight ? 0.35 : null;

  ScenePlan plan(List<StripRows> l, {List<int>? at}) =>
      planScenes(l, mode: mode, gapMost: gap, at: at);

  Map<String, dynamic> toJson() => {
    'mode': mode.name,
    if (tight) 'tight': true,
  };
  factory SceneWay.fromJson(Map j) => SceneWay(
    SceneMode.values.asNameMap()[j['mode']] ?? SceneMode.seams,
    tight: j['tight'] == true,
  );
}

class SceneDone {
  /// Pages that were and that are; the same number and [cured] 0: nothing
  /// was to be done, and there is no [id] of a new chapter.
  final int was, now, cured, torn, doubt;
  final String? id;
  const SceneDone(
    this.was,
    this.now,
    this.cured, {
    this.torn = 0,
    this.doubt = 0,
    this.id,
  });
}

/// How a chapter to be looked at ([Chapter.of]) was made of the old one.
class SceneTry {
  final SceneWay way;

  /// Rows of the whole strip it is cut at.
  final List<int> cuts;

  /// Pages (from 0) whose end is worth a look.
  final List<int> doubt;
  final List<ScenePage> pages;
  final int width;

  /// The translations of the old chapter that were moved here.
  final Set<String> words;

  /// Cuts looked at by the user: not doubted any more.
  final Set<int> fine;
  const SceneTry(
    this.way,
    this.cuts,
    this.doubt,
    this.pages,
    this.width,
    this.words, [
    this.fine = const {},
  ]);

  Map<String, dynamic> toJson() => {
    ...way.toJson(),
    'cuts': cuts,
    'width': width,
    if (words.isNotEmpty) 'words': [...words],
    if (fine.isNotEmpty) 'fine': [...fine],
    if (doubt.isNotEmpty) 'doubt': doubt,
    'pages': [
      for (final x in pages)
        [
          for (final q in x.parts) [q.page, q.top, q.rows, q.height],
        ],
    ],
  };

  factory SceneTry.fromJson(Map j) {
    List<int> ints(Object? l) => [
      for (final x in l is List ? l : const []) (x as num).toInt(),
    ];
    return SceneTry(
      SceneWay.fromJson(j),
      ints(j['cuts']),
      ints(j['doubt']),
      [
        for (final x in j['pages'] as List? ?? const [])
          ScenePage([
            for (final q in (x as List).map(ints))
              (page: q[0], top: q[1], rows: q[2], height: q[3]),
          ]),
      ],
      (j['width'] as num?)?.toInt() ?? 0,
      {for (final x in j['words'] as List? ?? const []) '$x'},
      {...ints(j['fine'])},
    );
  }

  /// Where row [row] of the old page [page] is here.
  (int, double) placeOf(int page, double row) =>
      ScenePlan(0, pages, const []).placeOf(page, row);

  /// Which row of which old page stands at [y] of page [page] here.
  (int, double) oldPlace(int page, double y) {
    final l = pages[page.clamp(0, pages.length - 1)].parts;
    for (final q in l) {
      if (y < q.height) return (q.page, q.top + y * q.rows / q.height);
      y -= q.height;
    }
    return (l.last.page, l.last.top + l.last.rows - 1);
  }
}

const _tries = 'scenesTry';

/// Null: [id] is a chapter like any other.
SceneTry? tryOf(Node n, String id) {
  final c = chaptersOf(n).where((c) => c.id == id).firstOrNull;
  if (c == null || c.of.isEmpty) return null;
  return switch (n.data[_tries]) {
    final Map m when m[id] is Map => SceneTry.fromJson(m[id] as Map),
    _ => null,
  };
}

/// The chapters of [n] waiting to be looked at.
List<Chapter> triesOf(Node n) {
  final all = chaptersOf(n);
  return [
    for (final c in all)
      if (c.of.isNotEmpty && all.any((o) => o.id == c.of)) c,
  ];
}

void _setTry(Node n, String id, SceneTry? t) {
  final m = {
    if (n.data[_tries] case final Map old)
      for (final e in old.entries) '${e.key}': e.value,
  };
  t == null ? m.remove(id) : m[id] = t.toJson();
  m.isEmpty ? n.data.remove(_tries) : n.data[_tries] = m;
}

/// The rows of chapters looked at last: putting a cut right asks for them
/// again and again.
final _known = <String, List<StripRows>>{};

Future<List<StripRows>?> stripRowsOf(
  Vault v,
  PlatformServices s,
  Chapter c, {
  void Function(int done, int of)? progress,
  bool Function()? stopped,
}) async {
  final key = '${c.att}_${c.size}';
  if (_known.remove(key) case final l?) return _known[key] = l;
  final zip = await PageZip.open(sealed(v, c.att));
  final list = zip.pages();
  final rows = <StripRows>[];
  for (final (i, e) in list.indexed) {
    if (v.isDisposed || (stopped?.call() ?? false)) return null;
    progress?.call(i, list.length);
    final x = await lookAtStrip(s, await zip.read(e));
    if (x == null) throw FormatException('страница ${i + 1} не открывается');
    rows.add(x.rows);
  }
  keepStripRows(c, rows);
  return rows;
}

void keepStripRows(Chapter c, List<StripRows> rows) {
  _known['${c.att}_${c.size}'] = rows;
  while (_known.length > 2) {
    _known.remove(_known.keys.first);
  }
}

/// Makes of chapter [id] of [n] one more, cut anew, to stand beside it until
/// it is accepted. Null: stopped or gone. [at]: cut there, as put right by
/// hand; the one made before is replaced.
Future<SceneDone?> makeTry(
  Vault v,
  PlatformServices s,
  Node n,
  String id,
  SceneWay way, {
  List<int>? at,
  Set<int> fine = const {},
  void Function(String line, double share)? progress,
  bool Function()? stopped,
}) async {
  bool stop() => v.isDisposed || (stopped?.call() ?? false);
  final c = chaptersOf(n).where((c) => c.id == id).firstOrNull;
  if (c == null || c.away || c.of.isNotEmpty) return null;
  final zip = await PageZip.open(sealed(v, c.att));
  final list = zip.pages();
  final rows = await stripRowsOf(
    v,
    s,
    c,
    progress: (i, of) =>
        progress?.call('смотрю страницы ${i + 1} из $of', i / of * 0.4),
    stopped: stop,
  );
  if (rows == null || rows.isEmpty || stop()) return null;
  final plan = way.plan(rows, at: at);
  final before = triesOf(n).where((x) => x.of == id).firstOrNull;
  if (at == null &&
      plan.pages.length == list.length &&
      [for (var i = 0; i < list.length; i++) plan.same(i, rows)]
          .every((x) => x != null)) {
    return SceneDone(list.length, list.length, 0);
  }
  final free = await s.freeSpace();
  if (free != null && free < c.size * 3 + (50 << 20)) {
    throw const FileSystemException('мало места на телефоне');
  }
  // What did not change since the last time is not packed once more.
  final ready = <String, ZipEntry>{};
  PageZip? had;
  if (before != null) {
    if (tryOf(n, before.id) case final t?) {
      had = await PageZip.open(sealed(v, before.att));
      final l = had.pages();
      if (l.length == t.pages.length) {
        for (final (i, x) in t.pages.indexed) {
          ready['${x.parts}'] = l[i];
        }
      }
    }
  }
  final dir = (await s.tempDir()).path;
  final out = File('$dir/scenes_${newId()}.cbz');
  final one = File('$dir/scene_${newId()}.jpg');
  // Cuts and the pages they end stand in one order.
  final one2one = plan.pages.length == plan.cuts.length + 1;
  bool said(int i) => one2one && fine.contains(plan.cuts[i].$1);
  final doubt = {
    for (final i in plan.doubt)
      if (!said(i)) i,
  };
  try {
    final z = await ZipOut.create(out);
    var whole = false;
    // A page is asked for by two or three new ones in a row.
    final near = <int, Uint8List>{};
    Future<Uint8List> read(int page) async {
      near.removeWhere((k, _) => k < page - 1 || k > page + 1);
      return near[page] ??= await zip.read(list[page]);
    }

    try {
      final wide = math.max(3, '${plan.pages.length}'.length);
      for (final (i, x) in plan.pages.indexed) {
        if (stop()) return null;
        progress?.call(
          'собираю ${i + 1} из ${plan.pages.length}',
          0.4 + i / plan.pages.length * 0.6,
        );
        final name = '${i + 1}'.padLeft(wide, '0');
        final same = plan.same(i, rows);
        final made = ready['${x.parts}'];
        if (same != null) {
          await z.addBytes(
            '$name${p.extension(list[same].name).toLowerCase()}',
            await zip.read(list[same]),
          );
        } else if (made != null) {
          await z.addBytes('$name.jpg', await had!.read(made));
        } else {
          await writeScene(s, x.parts, plan.width, read, one);
          // Looked at once more as it came out: the old one may be deleted
          // for its sake.
          final got = await lookAtStrip(s, await one.readAsBytes());
          if (got == null || got.rows.height != x.height) {
            throw FormatException('страница ${i + 1} не собралась');
          }
          final busy = got.rows.busy;
          if (i + 1 < plan.pages.length &&
              !said(i) &&
              busy.length > 8 &&
              busy.sublist(busy.length - 2).any((b) => b > 25)) {
            doubt.add(i);
          }
          await z.addFile('$name.jpg', one);
        }
      }
      for (final e in zip.entries) {
        if (isPageName(e.name) || e.size == 0 || e.size > 1 << 20) continue;
        final b = await zip.read(e);
        await z.addBytes(
          e.name,
          isComicInfo(e.name) ? _counted(b, plan.pages.length) : b,
        );
      }
      whole = true;
    } finally {
      await z.close(whole: whole);
    }
    var now = v.isDisposed ? null : v.get(n.id);
    if (now == null || stop()) return null;
    final fresh = chaptersOf(now).where((x) => x.id == id).firstOrNull;
    if (fresh?.att != c.att || fresh?.size != c.size) {
      throw const FileSystemException('глава тем временем изменилась');
    }
    final t = SceneTry(
      way,
      [for (final x in plan.cuts) x.$1],
      doubt.toList()..sort(),
      plan.pages,
      plan.width,
      {...c.words.values},
      fine,
    );
    final last = before == null ? null : tryOf(now, before.id);
    final place = mangaPlace(now);
    final got = await v.importFile(out);
    if (before != null) await deleteChapters(v, now, {before.id});
    now = v.get(n.id);
    if (now == null) return null;
    final made = Chapter(
      // The same one: whoever reads it goes on.
      id: before?.id ?? newId(),
      volume: c.volume,
      number: c.number,
      name: [if (c.name.isNotEmpty) c.name, 'новая обрезка'].join(' · '),
      strip: true,
      of: id,
    );
    await putChapter(v, now, made, got);
    _setTry(now, made.id, t);
    final list2 = chaptersOf(now);
    list2.firstWhere((x) => x.id == made.id).read = before?.read ?? false;
    setChapters(now, list2);
    if (place != null && place.chapter == made.id && last != null) {
      // At the same picture as before.
      final x = last.pages[place.page.clamp(0, last.pages.length - 1)];
      final (page, row) = last.oldPlace(place.page, place.into * x.height);
      _goTo(now, made.id, t, page, row);
    }
    await v.save(now, touch: false);
    await _moveWords(v, s, now, c, made.id, list, [
      for (final x in rows) x.width,
    ], plan);
    return SceneDone(
      list.length,
      plan.pages.length,
      math.max(0, plan.bad.length - plan.torn),
      torn: plan.torn,
      doubt: t.doubt.length,
      id: made.id,
    );
  } finally {
    for (final f in [out, one]) {
      if (await f.exists()) await f.delete();
    }
  }
}

void _goTo(Node n, String id, SceneTry t, int page, double row) {
  final (to, y) = t.placeOf(page, row);
  setMangaPlace(n, (chapter: id, page: to, into: y / t.pages[to].height));
}

/// Puts [tryId] in place of the chapter it was made of; the old pages are
/// deleted.
Future<bool> acceptTry(
  Vault v,
  PlatformServices s,
  Node n,
  String tryId,
) async {
  var all = chaptersOf(n);
  var c = all.where((c) => c.id == tryId).firstOrNull;
  final old = c == null ? null : all.where((o) => o.id == c!.of).firstOrNull;
  if (c == null || old == null || c.away) return false;
  final t = tryOf(n, tryId);
  final z = await PageZip.open(sealed(v, c.att));
  if (z.pages().length != c.pages) return false;
  if (!old.away) {
    final h = await PageZip.open(sealed(v, old.att));
    final l = h.pages();
    if (t != null) {
      // Translated since then: that goes along too.
      final late = {
        for (final e in old.words.entries)
          if (!t.words.contains(e.value)) e.key,
      };
      if (late.isNotEmpty) {
        await _moveWords(
          v,
          s,
          n,
          old,
          tryId,
          l,
          [for (final e in l) (await h.sizeOf(e))?.$1 ?? t.width],
          ScenePlan(t.width, t.pages, const []),
          only: late,
        );
        all = chaptersOf(n);
        c = all.firstWhere((x) => x.id == tryId);
      }
    }
  }
  final at = mangaPlace(n);
  if (at != null && at.chapter == tryId) {
    setMangaPlace(n, (chapter: old.id, page: at.page, into: at.into));
  } else if (at != null && at.chapter == old.id) {
    final to = await otherPlace(v, n, old.id, at.page, at.into);
    if (to != null) {
      setMangaPlace(n, (chapter: old.id, page: to.page, into: to.into));
    }
  }
  final gone = {if (!old.away) old.att, ...old.words.values};
  final made = c;
  setChapters(n, [
    for (final x in all)
      if (x.id == old.id)
        Chapter(
          id: old.id,
          att: made.att,
          volume: old.volume,
          number: old.number,
          name: old.name,
          pages: made.pages,
          size: made.size,
          strip: true,
          read: old.read || made.read,
          words: made.words,
          by: made.by,
        )
      else if (x.id != tryId)
        x,
  ]);
  _setTry(n, tryId, null);
  if (chapterFile(n, chaptersOf(n).firstWhere((x) => x.id == old.id))
      case final a?) {
    a.name = '${old.label}.cbz';
  }
  await v.save(n);
  SealedSource.forget();
  for (final id in gone) {
    await v.removeAttachment(n, id);
  }
  return true;
}

/// These cuts were looked at and are good.
Future<void> markFine(Vault v, Node n, String tryId, Set<int> cuts) async {
  final t = tryOf(n, tryId);
  if (t == null) return;
  final fine = {...t.fine, ...cuts};
  _setTry(
    n,
    tryId,
    SceneTry(
      t.way,
      t.cuts,
      [
        for (final i in t.doubt)
          if (i >= t.cuts.length || !fine.contains(t.cuts[i])) i,
      ],
      t.pages,
      t.width,
      t.words,
      fine,
    ),
  );
  await v.save(n, touch: false);
}

/// The same picture in the other of the two: the new cutting for the old
/// chapter and back.
Future<MangaPlace?> otherPlace(
  Vault v,
  Node n,
  String id,
  int page,
  double into,
) async {
  final all = chaptersOf(n);
  final c = all.where((c) => c.id == id).firstOrNull;
  if (c == null) return null;
  final made = c.of.isNotEmpty
      ? c
      : triesOf(n).where((x) => x.of == id).firstOrNull;
  final t = made == null ? null : tryOf(n, made.id);
  final old = all.where((o) => o.id == made?.of).firstOrNull;
  if (made == null || t == null || t.pages.isEmpty) return null;
  if (old == null || old.away) return null;
  final z = await PageZip.open(sealed(v, old.att));
  final l = z.pages();
  Future<int> tall(int i) async =>
      i < l.length ? (await z.sizeOf(l[i]))?.$2 ?? 0 : 0;
  if (c.of.isEmpty) {
    final (to, y) = t.placeOf(page, into * await tall(page));
    return (chapter: made.id, page: to, into: y / t.pages[to].height);
  }
  final at = page.clamp(0, t.pages.length - 1);
  final (p, row) = t.oldPlace(at, into * t.pages[at].height);
  final h = await tall(p);
  return (chapter: old.id, page: p, into: h == 0 ? 0.0 : row / h);
}

/// Throws the try away; the old chapter was never touched.
Future<void> dropTry(Vault v, Node n, String tryId) async {
  final c = chaptersOf(n).where((c) => c.id == tryId).firstOrNull;
  if (c == null) return;
  final at = mangaPlace(n);
  if (at != null && at.chapter == tryId) {
    final to = await otherPlace(v, n, tryId, at.page, at.into);
    if (to != null) setMangaPlace(n, to);
  }
  _setTry(n, tryId, null);
  await deleteChapters(v, n, {tryId});
}

/// The note of the file on itself tells how many pages there must be.
Uint8List _counted(Uint8List b, int pages) {
  try {
    return utf8.encode(
      utf8
          .decode(b)
          .replaceAll(
            RegExp(r'<PageCount>\s*\d+\s*</PageCount>'),
            '<PageCount>$pages</PageCount>',
          )
          .replaceAll(RegExp(r'<Pages>.*?</Pages>', dotAll: true), ''),
    );
  } on FormatException {
    return b;
  }
}

/// What was read and translated on the old pages, put on the new ones.
Future<void> _moveWords(
  Vault v,
  PlatformServices s,
  Node n,
  Chapter was,
  String id,
  List<ZipEntry> old,
  List<int> widths,
  ScenePlan plan, {
  Set<String>? only,
}) async {
  if (was.words.isEmpty) return;
  final c = chaptersOf(n).firstWhere((c) => c.id == id);
  final now = (await PageZip.open(sealed(v, c.att))).pages();
  for (final lang in was.words.keys.toList()) {
    if (only != null && !only.contains(lang)) continue;
    final w = await readWords(v, was, lang);
    if (w == null) continue;
    final made = <int, List<PageBubble>>{};
    for (final (i, e) in old.indexed) {
      final l = w.pages[wordsKey(e)];
      if (l == null) continue;
      final wide = widths[i];
      for (final b in l) {
        final (page, y) = plan.placeOf(i, b.box.t * wide);
        final off = y / plan.width - b.box.t;
        Box put(Box x) => Box(x.l, x.t + off, x.r, x.b + off);
        (made[page] ??= []).add(
          PageBubble(
            lines: [for (final x in b.lines) put(x)],
            room: put(b.room),
            size: b.size,
            upright: b.upright,
            paper: b.paper,
            text: b.text,
            out: b.out,
            on: b.on,
            own: b.own,
            said: b.said,
          ),
        );
      }
    }
    for (final (k, x) in plan.pages.indexed) {
      final from = {for (final q in x.parts) wordsKey(old[q.page])};
      // A page of which not all was read is read anew.
      if (k >= now.length || !from.every(w.pages.containsKey)) continue;
      final key = wordsKey(now[k]);
      w.pages[key] = made[k] ?? [];
      if (from.every(w.smart.contains)) w.smart.add(key);
      for (final way in ReadWay.values) {
        if (from.every((f) => w.isOrdered(f, way))) w.setOrder(key, way);
      }
    }
    // Those of the old pages belong to the old chapter.
    final here = {for (final e in now) wordsKey(e)};
    w.pages.removeWhere((k, _) => !here.contains(k));
    await saveWords(v, s, n, id, lang, w);
  }
}

/// The picture at row [row] of page [page], whole, whatever pages it lies
/// on; [read] gives the pages. Null: it cannot be put together.
Future<Uint8List?> wholeScene(
  PlatformServices s,
  int pages,
  int page,
  double share,
  Future<Uint8List> Function(int page) read,
) async {
  final rows = <int, StripRows>{};
  Future<bool> look(int i) async {
    if (rows.containsKey(i)) return true;
    final x = await lookAtStrip(s, await read(i));
    if (x == null) return false;
    rows[i] = x.rows;
    return true;
  }

  if (!await look(page)) return null;
  var (from, to) = (page, page);
  late ScenePage scene;
  while (true) {
    scene = sceneAt(
      [for (var i = from; i <= to; i++) rows[i]!],
      page - from,
      (share.clamp(0, 0.999) * rows[page]!.height).floor(),
    );
    // It reaches the edge of what was looked at: the next page may go on.
    final first = scene.parts.first, last = scene.parts.last;
    final up = first.page == 0 && first.top == 0 && from > 0;
    final down =
        last.page == to - from &&
        last.top + last.rows >= rows[to]!.height &&
        to < pages - 1;
    var more = false;
    if (up && page - from < 6 && await look(from - 1)) {
      from--;
      more = true;
    }
    if (down && to - page < 6 && await look(to + 1)) {
      to++;
      more = true;
    }
    if (!more) break;
  }
  final width = scene.parts
      .map((x) => rows[from + x.page]!.width)
      .reduce(math.max);
  final f = File('${(await s.tempDir()).path}/scene_${newId()}.jpg');
  try {
    // Heights are given for the commonest width.
    final base = planScenes([for (var i = from; i <= to; i++) rows[i]!]).width;
    await writeScene(
      s,
      scene.parts,
      width == base ? width : base,
      (i) => read(from + i),
      f,
    );
    return await f.readAsBytes();
  } finally {
    if (await f.exists()) await f.delete();
  }
}

/// «Новые главы собирать сразу».
class AutoScenes {
  final SceneWay way;
  final Set<String> known;
  const AutoScenes(this.way, this.known);
}

AutoScenes? autoScenesOf(Node n) => switch (n.data['scenesAuto']) {
  final Map m => AutoScenes(SceneWay.fromJson(m), {
    for (final x in m['known'] as List? ?? const []) '$x',
  }),
  _ => null,
};

Future<void> setAutoScenes(Vault v, Node n, AutoScenes? a) async {
  if (a == null) {
    n.data.remove('scenesAuto');
  } else {
    n.data['scenesAuto'] = {
      ...a.way.toJson(),
      'known': [...a.known],
    };
  }
  await v.save(n, touch: false);
}

/// Cuts chapters one after another in the background.
class SceneMaker extends ChangeNotifier {
  final Vault vault;
  SceneMaker._(this.vault);
  static final _all = Expando<SceneMaker>();
  static SceneMaker of(Vault v) => _all[v] ??= SceneMaker._(v);

  final _tasks = <String, WorkTask>{};
  final _begun = <String>{};

  /// Chapters told to be put in place or thrown away, one after another.
  Future<int> settle(
    PlatformServices s,
    Node n,
    List<String> ids, {
    required bool take,
  }) async {
    var done = 0;
    for (final id in ids) {
      final now = vault.isDisposed ? null : vault.get(n.id);
      if (now == null) break;
      if (!take) {
        await dropTry(vault, now, id);
        done++;
      } else if (await acceptTry(vault, s, now, id)) {
        done++;
      }
      notifyListeners();
    }
    return done;
  }

  /// The pages of a chapter became others.
  void changed() => notifyListeners();
  WorkTask? taskOf(Node n) => switch (_tasks[n.id]) {
    final t? when t.running => t,
    _ => null,
  };

  List<Chapter> _fresh(Node n) {
    final a = autoScenesOf(n);
    if (a == null ||
        vault.isGuest(n) ||
        vault.isHidden(n) ||
        vault.isBehindLock(n)) {
      return const [];
    }
    return [
      for (final c in chaptersOf(n))
        if (!c.away &&
            c.of.isEmpty &&
            !a.known.contains(c.id) &&
            !_begun.contains(c.id))
          c,
    ];
  }

  bool get anyNew => vault.everyNote.any((n) => _fresh(n).isNotEmpty);

  /// Chapters that came to comics told to cut new ones at once.
  Future<void> cutNew(PlatformServices s) async {
    for (final n in vault.everyNote.toList()) {
      if (vault.isDisposed) return;
      final l = _fresh(n), a = autoScenesOf(n);
      if (l.isEmpty || a == null || taskOf(n) != null) continue;
      _begun.addAll(l.map((c) => c.id));
      await run(s, n, [for (final c in l) c.id], a.way);
      final now = vault.isDisposed ? null : vault.get(n.id);
      final auto = now == null ? null : autoScenesOf(now);
      if (now == null || auto == null) continue;
      await setAutoScenes(
        vault,
        now,
        AutoScenes(auto.way, {...auto.known, ...l.map((c) => c.id)}),
      );
    }
  }

  Future<void> run(
    PlatformServices s,
    Node n,
    List<String> ids,
    SceneWay way, {
    List<int>? at,
    Set<int> fine = const {},
  }) async {
    if (taskOf(n) != null) return;
    var stop = false;
    final work = BackgroundWork.instance;
    final t = _tasks[n.id] = work.start(
      s,
      vault.isHidden(n) || vault.isBehindLock(n)
          ? 'Собираю кадры'
          : 'Собираю кадры «${n.displayTitle}»',
      onStop: () => stop = true,
    );
    notifyListeners();
    final names = {for (final c in chaptersOf(n)) c.id: c.label};
    var done = 0, whole = 0, cured = 0, was = 0, now = 0, ask = 0;
    final bad = <String>[];
    var why = '';
    for (final (i, id) in ids.indexed) {
      await work.turn(t);
      if (stop || vault.isDisposed) break;
      final note = vault.get(n.id);
      if (note == null) break;
      try {
        final r = await makeTry(
          vault,
          s,
          note,
          id,
          way,
          at: at,
          fine: fine,
          progress: (line, x) => work.update(
            t,
            line: ids.length > 1 ? '${names[id]}: $line' : line,
            progress: (i + x) / ids.length,
          ),
          stopped: () => stop,
        );
        if (r == null) continue;
        done++;
        if (r.id == null) whole++;
        ask += r.doubt;
        cured += r.cured;
        was += r.was;
        now += r.now;
        notifyListeners();
      } catch (e) {
        bad.add(names[id] ?? '');
        why = e is FormatException
            ? e.message
            : e is FileSystemException
            ? e.message
            : '$e';
      }
    }
    work.finish(
      t,
      result: [
        if (stop) 'Остановлено.',
        if (done > 0 && whole == done)
          'Разрезанных кадров нет, менять нечего'
        else if (done > 0)
          at != null
              ? 'Исправлено, посмотрите это место'
              : 'Новая обрезка готова${done - whole > 1 ? ', глав: ${done - whole}' : ''}: '
                    'страниц было $was, стало $now'
                    '${cured > 0 ? ', собрано разрезанных кадров: $cured' : ''}. '
                    '${ask > 0 ? 'Мест, на которые стоит взглянуть: $ask. ' : ''}'
                    'Она лежит рядом со старой, проверьте и замените',
        if (bad.isNotEmpty)
          'Не вышло: ${bad.length == 1 ? bad.first : 'глав ${bad.length}'} ($why)',
        if (done == 0 && bad.isEmpty && !stop) 'Глав с тех пор не стало',
      ].join(' '),
      failed: bad.isNotEmpty,
    );
    notifyListeners();
  }
}
