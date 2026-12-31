/// Cuts a manhwa between its pictures ([planScenes]) and writes the chapter
/// anew. The pages as they were are kept beside it, the translation, the
/// phrases and the place of reading move along.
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
import '../data/comic_info.dart' show isComicInfo;
import '../data/manga.dart';
import '../data/models.dart';
import '../data/page_fix.dart';
import '../data/page_order.dart' show ReadWay;
import '../data/page_words.dart';
import '../data/page_zip.dart';
import '../data/phone_folder.dart' show sealed;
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
        rows: joinedRows([for (final x in got) x.rows]),
        small: small.takeBytes(),
        smallHeight: got.fold<int>(0, (a, x) => a + x.smallHeight),
      );
    }
    if (w <= 0) return null;
  }
  final x = await _whole(bytes);
  return x == null ? null : await _read(x.$1, x.$2, x.$3);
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

  ScenePlan plan(List<StripRows> l) => planScenes(l, mode: mode, gapMost: gap);
}

class SceneDone {
  /// Pages that were and that are; the same number and [cured] 0: nothing
  /// was to be done.
  final int was, now, cured, torn;
  const SceneDone(this.was, this.now, this.cured, this.torn);
}

/// Cuts chapter [id] of [n] anew. Null: stopped or gone. [looked]: its pages,
/// when they were looked at already.
Future<SceneDone?> recutChapter(
  Vault v,
  PlatformServices s,
  Node n,
  String id,
  SceneWay way, {
  List<StripRows>? looked,
  void Function(String line, double share)? progress,
  bool Function()? stopped,
}) async {
  bool stop() => v.isDisposed || (stopped?.call() ?? false);
  final c = chaptersOf(n).where((c) => c.id == id).firstOrNull;
  if (c == null || c.away) return null;
  final zip = await PageZip.open(sealed(v, c.att));
  final list = zip.pages();
  final rows = [...?looked];
  if (rows.length != list.length) {
    rows.clear();
    for (final (i, e) in list.indexed) {
      if (stop()) return null;
      progress?.call(
        'смотрю страницы ${i + 1} из ${list.length}',
        i / list.length / 2,
      );
      final x = await lookAtStrip(s, await zip.read(e));
      if (x == null) throw FormatException('страница ${i + 1} не открывается');
      rows.add(x.rows);
    }
  }
  if (rows.isEmpty) return null;
  final plan = way.plan(rows);
  if (plan.pages.length == list.length &&
      [for (var i = 0; i < list.length; i++) plan.same(i, rows)]
          .every((x) => x != null)) {
    return SceneDone(list.length, list.length, 0, 0);
  }
  final free = await s.freeSpace();
  if (free != null && free < c.size * 4 + (50 << 20)) {
    throw const FileSystemException('мало места на телефоне');
  }
  final dir = (await s.tempDir()).path;
  final out = File('$dir/scenes_${newId()}.cbz');
  final one = File('$dir/scene_${newId()}.jpg');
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
          0.5 + i / plan.pages.length / 2,
        );
        final name = '${i + 1}'.padLeft(wide, '0');
        final same = plan.same(i, rows);
        if (same != null) {
          await z.addBytes(
            '$name${p.extension(list[same].name).toLowerCase()}',
            await zip.read(list[same]),
          );
        } else {
          await writeScene(s, x.parts, plan.width, read, one);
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
    final now = v.isDisposed ? null : v.get(n.id);
    if (now == null || stop()) return null;
    final fresh = chaptersOf(now).where((x) => x.id == id).firstOrNull;
    if (fresh?.att != c.att ||
        fresh?.size != c.size ||
        fresh?.pages != c.pages) {
      throw const FileSystemException('глава тем временем изменилась');
    }
    final at = mangaPlace(now);
    await putPages(v, now, id, out, placeOf: (was) => plan.placeOf(was, 0).$1);
    if (at != null && at.chapter == id && at.page < rows.length) {
      final (page, y) = plan.placeOf(at.page, at.into * rows[at.page].height);
      setMangaPlace(now, (
        chapter: id,
        page: page,
        into: y / plan.pages[page].height,
      ));
      await v.save(now, touch: false);
    }
    await _moveWords(v, s, now, id, list, rows, plan);
    return SceneDone(
      list.length,
      plan.pages.length,
      math.max(0, plan.bad.length - plan.torn),
      plan.torn,
    );
  } finally {
    for (final f in [out, one]) {
      if (await f.exists()) await f.delete();
    }
  }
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
  String id,
  List<ZipEntry> old,
  List<StripRows> rows,
  ScenePlan plan,
) async {
  final c = chaptersOf(n).firstWhere((c) => c.id == id);
  if (c.words.isEmpty) return;
  final now = (await PageZip.open(sealed(v, c.att))).pages();
  for (final lang in c.words.keys.toList()) {
    final w = await readWords(v, c, lang);
    if (w == null) continue;
    final made = <int, List<PageBubble>>{};
    for (final (i, e) in old.indexed) {
      final l = w.pages[wordsKey(e)];
      if (l == null) continue;
      final wide = rows[i].width;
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
  final Map m => AutoScenes(
    SceneWay(
      SceneMode.values.asNameMap()[m['mode']] ?? SceneMode.seams,
      tight: m['tight'] == true,
    ),
    {for (final x in m['known'] as List? ?? const []) '$x'},
  ),
  _ => null,
};

Future<void> setAutoScenes(Vault v, Node n, AutoScenes? a) async {
  if (a == null) {
    n.data.remove('scenesAuto');
  } else {
    n.data['scenesAuto'] = {
      'mode': a.way.mode.name,
      if (a.way.tight) 'tight': true,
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
        if (!c.away && !a.known.contains(c.id) && !_begun.contains(c.id)) c,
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
    Map<String, List<StripRows>> looked = const {},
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
    var done = 0, cured = 0, torn = 0, was = 0, now = 0;
    final bad = <String>[];
    var why = '';
    for (final (i, id) in ids.indexed) {
      await work.turn(t);
      if (stop || vault.isDisposed) break;
      final at = vault.get(n.id);
      if (at == null) break;
      try {
        final r = await recutChapter(
          vault,
          s,
          at,
          id,
          way,
          looked: looked[id],
          progress: (line, x) => work.update(
            t,
            line: ids.length > 1 ? '${names[id]}: $line' : line,
            progress: (i + x) / ids.length,
          ),
          stopped: () => stop,
        );
        if (r == null) continue;
        done++;
        cured += r.cured;
        torn += r.torn;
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
        if (done > 0)
          was == now && cured == 0
              ? 'Разрезанных кадров не нашлось'
              : 'Готово: страниц было $was, стало $now'
                    '${cured > 0 ? ', целых стыков +$cured' : ''}'
                    '${torn > 0 ? '. Слишком длинных кадров, что пришлось разделить: $torn' : ''}',
        if (bad.isNotEmpty)
          'Не вышло: ${bad.length == 1 ? bad.first : 'глав ${bad.length}'} ($why)',
        if (done == 0 && bad.isEmpty && !stop) 'Глав с тех пор не стало',
      ].join(' '),
      failed: bad.isNotEmpty,
    );
    notifyListeners();
  }
}
