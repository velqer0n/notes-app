/// Looks for the beginnings of chapters in one long archive, and cuts it
/// there; what was cut is put together again just as it was.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/crypto.dart' show CorruptDataException;
import '../core/natural_sort.dart';
import '../data/chapter_cuts.dart';
import '../data/manga.dart';
import '../data/models.dart';
import '../data/page_words.dart';
import '../data/page_zip.dart';
import '../data/phone_folder.dart' show sealed;
import '../data/translate_text.dart' show guessLang;
import '../data/vault.dart';
import 'background_work.dart';
import 'comic_words.dart';
import 'platform_services.dart';
import 'text_eyes.dart';

/// What is known of one archive.
class CutsFound {
  final int pages;

  /// Told without reading any page.
  final List<Cut> quick;

  /// Weak ones, shown when nothing better is there.
  final List<Cut> weak;

  /// Put by hand.
  final hand = <Cut>[];
  final said = <int, Heading>{};
  final names = <String, String>{};

  /// Pages read for their headings, and those read whole.
  final read = <int>{}, whole = <int>{};
  CutsFound(this.pages, this.quick, this.weak);

  bool get done => read.length >= pages;

  List<Cut> get cuts {
    final l = joinCuts([quick, cutsBySaid(said, names: names)]);
    for (final c in hand) {
      l
        ..removeWhere((o) => o.page == c.page)
        ..add(c);
    }
    if (l.where((c) => c.on).length < 2) {
      for (final c in weak) {
        if (!l.any((o) => (o.page - c.page).abs() <= 1)) l.add(c);
      }
    }
    return l..sort((a, b) => a.page.compareTo(b.page));
  }
}

class ChapterFinder extends ChangeNotifier {
  ChapterFinder._(this.vault);
  static final _of = Expando<ChapterFinder>();
  static ChapterFinder of(Vault v) => _of[v] ??= ChapterFinder._(v);

  final Vault vault;
  final _found = <String, CutsFound>{};
  WorkTask? task;

  /// The archive being read.
  String? now;
  bool get working => task?.running ?? false;

  /// What the files themselves tell; at once.
  Future<CutsFound> look(Node n, Chapter c) async {
    if (_found[c.att] case final f?) return f;
    final z = await PageZip.open(sealed(vault, c.att));
    final pages = z.pages();
    final paper = <Cut>[];
    for (final e in z.entries) {
      final name = e.name.toLowerCase();
      if (!name.endsWith('.json') && !name.endsWith('comicinfo.xml')) continue;
      if (e.size > 4 << 20 || paper.isNotEmpty) continue;
      try {
        paper.addAll(
          cutsByPaper(
            name,
            utf8.decode(await z.read(e), allowMalformed: true),
            pages.length,
          ),
        );
      } on CorruptDataException {
        // Only a hint.
      }
    }
    final sizes = <(int, int)?>[];
    for (final e in pages) {
      try {
        sizes.add(await z.sizeOf(e));
      } catch (_) {
        sizes.add(null);
      }
    }
    SealedSource.forget();
    return _found[c.att] = CutsFound(
      pages.length,
      joinCuts([
        paper,
        cutsByNames([for (final e in pages) e.name]),
        cutsByTwin(pages.length, [
          for (final o in chaptersOf(n))
            if (o.id != c.id) o,
        ]),
      ]),
      cutsByLook(pages, sizes),
    );
  }

  /// Reads the pages of [c] for «Глава 5» on them; goes on from where it was
  /// stopped.
  Future<void> run(PlatformServices s, Node n, Chapter c) async {
    final eyes = WordsMaker.openEyes();
    if (working || eyes == null) return;
    final f = await look(n, c);
    var stop = false;
    final work = BackgroundWork.instance;
    final t = task = work.start(
      s,
      'Ищу начала глав: «${n.displayTitle}»',
      onStop: () => stop = true,
    );
    bool ended() => stop || vault.isDisposed;
    now = c.att;
    notifyListeners();
    var bad = 0;
    try {
      final z = await PageZip.open(sealed(vault, c.att));
      final pages = z.pages();
      final langs = <String, int>{};
      Future<void> read(int i, {required bool all}) async {
        final e = pages[i];
        try {
          final p = await readable(
            await z.read(e),
            await z.sizeOf(e) ?? (1, 1),
          );
          if (p == null) {
            bad++;
          } else {
            final sure = langs.entries
                .where((x) => x.value >= 4)
                .map((x) => x.key)
                .firstOrNull;
            final l = await readPage(
              eyes,
              p,
              lang: langs.length == 1 ? sure : null,
              pick: all ? null : headingLines,
            );
            final lang = guessLang(l.map((x) => x.text).join(' '));
            if (lang != null) langs[lang] = (langs[lang] ?? 0) + 1;
            final h = pageHeading(l, names: f.names);
            if (h != null) f.said[i] = h;
          }
        } on CorruptDataException {
          bad++;
        }
        f.read.add(i);
        if (all) f.whole.add(i);
      }

      for (var i = 0; i < pages.length && !ended(); i++) {
        if (f.read.contains(i)) continue;
        await work.turn(t);
        if (ended()) break;
        work.update(
          t,
          line: 'страница ${i + 1} из ${pages.length}',
          progress: i / pages.length,
        );
        await read(i, all: false);
        notifyListeners();
      }
      // «Главу 19 не нашёл»: between 18 and 20 every line is read.
      if (!ended() && f.done) {
        final again = <int>{};
        final cuts = f.cuts.where((c) => c.on).toList();
        for (final (i, c) in cuts.indexed) {
          if (i == 0) continue;
          final a = double.tryParse(cuts[i - 1].number);
          final b = double.tryParse(c.number);
          if (a == null || b == null || b - a <= 1) continue;
          for (var p = cuts[i - 1].page + 1; p < c.page; p++) {
            if (!f.whole.contains(p)) again.add(p);
          }
        }
        for (final (k, i) in again.indexed) {
          await work.turn(t);
          if (ended()) break;
          work.update(
            t,
            line: 'смотрю внимательнее: ${k + 1} из ${again.length}',
            progress: k / again.length,
          );
          await read(i, all: true);
          notifyListeners();
        }
      }
      final many = f.cuts.where((c) => c.on).length;
      work.finish(
        t,
        result: stop
            ? 'Остановлено. Можно продолжить с этого места'
            : [
                many < 2 ? 'Начала глав не нашлись' : 'Нашлось глав: $many',
                if (bad > 0) 'не открылись страницы: $bad',
              ].join(', '),
      );
    } catch (e) {
      work.finish(t, failed: true, result: 'Поиск глав прервался: $e');
    } finally {
      now = null;
      SealedSource.forget();
      unawaited(eyes.close());
      if (!vault.isDisposed) notifyListeners();
    }
  }

  void changed() => notifyListeners();
  void forget(String att) => _found.remove(att);
}

/// Copies [l] into one archive as they are.
Future<void> _write(
  File f,
  List<(PageZip, ZipEntry, String)> l,
  void Function(int bytes)? on,
) async {
  final out = await ZipOut.create(f);
  var whole = false;
  try {
    for (final (z, e, name) in l) {
      await out.addStream(
        ZipEntry(
          name,
          e.method,
          e.packed,
          e.size,
          0,
          e.locked,
          crc: e.crc,
          flags: e.flags,
          stamp: e.stamp,
          attrs: e.attrs,
          extra: e.extra,
        ),
        z.raw(e),
      );
      on?.call(e.packed);
    }
    whole = true;
  } finally {
    await out.close(whole: whole);
  }
}

Attachment _file(Vault v, Chapter c) => Attachment(
  id: c.att,
  kind: AttachmentKind.file,
  name: '${c.label}.cbz',
  size: c.size,
  createdAt: v.clock(),
);

/// What is needed to make it one chapter again.
class CutUndo {
  final String node;
  final Chapter was;
  final List<String> ids;
  final MangaPlace? place;
  const CutUndo(this.node, this.was, this.ids, this.place);
}

/// Cuts the chapter [id] of [n] into the chapters [parts]. The pages are
/// copied as they are; the old archive goes only when all the new ones are
/// in their places. Null: stopped, nothing has changed.
Future<CutUndo?> cutChapter(
  Vault v,
  PlatformServices s,
  Node n,
  String id,
  List<({int page, int to, String number, String name, bool made})> parts, {
  void Function(double share)? progress,
  bool Function()? stopped,
}) async {
  final c = chaptersOf(n).firstWhere((c) => c.id == id);
  final z = await PageZip.open(sealed(v, c.att));
  final pages = z.pages();
  final paged = pages.toSet();
  final rest = [
    for (final e in z.entries)
      if (!paged.contains(e) && !e.name.endsWith('/')) e,
  ];
  final all = z.entries.fold(0, (a, e) => a + e.packed);
  final dir = await s.tempDir();
  final fresh = <Chapter>[];
  final files = <Attachment>[];
  final keys = {
    for (final o in chaptersOf(n))
      if (o.id != id) o.key,
  };
  var done = 0, kept = false;
  try {
    for (final (i, p) in parts.indexed) {
      if (stopped?.call() ?? false) return null;
      final f = File('${dir.path}/cut_${newId()}.cbz');
      try {
        await _write(f, [
          // What is not a page goes with the first: nothing is lost.
          if (i == 0)
            for (final e in rest) (z, e, e.name),
          for (final e in pages.sublist(p.page, p.to)) (z, e, e.name),
        ], (b) => progress?.call((done += b) / (all == 0 ? 1 : all)));
        final got = await v.importFile(f);
        var x = Chapter(
          id: newId(),
          att: got.id,
          volume: c.volume,
          number: p.number,
          name: p.name,
          pages: p.to - p.page,
          size: got.size,
          strip: c.strip,
          read: c.read,
        );
        // The same comic in another language is there already.
        final base = [x.label, c.label].join(' · ');
        for (var k = 1; !keys.add(x.key); k++) {
          x = x.renamed(
            volume: '',
            number: '',
            name: k == 1 ? base : '$base · $k',
          );
        }
        fresh.add(x);
        files.add(_file(v, x));
      } finally {
        if (await f.exists()) await f.delete();
      }
    }
    if (fresh.fold(0, (a, x) => a + x.pages) != pages.length) {
      throw StateError('страницы не сошлись');
    }
    final now = v.get(n.id);
    if (now == null || !chaptersOf(now).any((o) => o.id == id)) return null;
    final words = {for (final l in c.words.keys) l: await readWords(v, c, l)};
    final place = mangaPlace(now);
    now.attachments.addAll(files);
    setChapters(now, [
      for (final o in chaptersOf(now))
        if (o.id != id) o,
      ...fresh,
    ]);
    if (place != null && place.chapter == id) {
      for (final (i, p) in parts.indexed) {
        if (place.page >= p.page && place.page < p.to) {
          setMangaPlace(now, (
            chapter: fresh[i].id,
            page: place.page - p.page,
            into: place.into,
          ));
        }
      }
    }
    await v.save(now);
    kept = true;
    for (final e in words.entries) {
      final w = e.value;
      if (w == null) continue;
      for (final (i, p) in parts.indexed) {
        final part = ChapterWords(
          w.to,
          from: w.from,
          smart: {
            for (final x in pages.sublist(p.page, p.to))
              if (w.smart.contains(wordsKey(x))) wordsKey(x),
          },
          ordered: {...w.ordered},
        );
        for (final x in pages.sublist(p.page, p.to)) {
          if (w.pages[wordsKey(x)] case final l?) part.pages[wordsKey(x)] = l;
        }
        if (part.pages.isNotEmpty) {
          await saveWords(v, s, now, fresh[i].id, e.key, part);
        }
      }
    }
    SealedSource.forget();
    for (final old in [c.att, ...c.words.values]) {
      await v.removeAttachment(now, old);
    }
    ChapterFinder.of(v).forget(c.att);
    return CutUndo(n.id, c, [for (final x in fresh) x.id], place);
  } finally {
    if (!kept) {
      for (final a in files) {
        await v.store.deleteAttachment(a.id);
      }
    }
  }
}

/// Makes one chapter of [ids] in this order; [as] says what it
/// is called and what was read. The new chapter, or null when some of them
/// are not here any more.
Future<Chapter?> joinChapters(
  Vault v,
  PlatformServices s,
  Node n,
  List<String> ids, {
  Chapter? as,
  MangaPlace? place,
  void Function(double share)? progress,
}) async {
  final by = {for (final c in chaptersOf(n)) c.id: c};
  final list = [for (final id in ids) ?by[id]];
  if (list.length != ids.length || list.any((c) => c.away)) return null;
  final zips = [for (final c in list) await PageZip.open(sealed(v, c.att))];
  final pages = [
    for (final z in zips)
      for (final e in z.pages()) (z, e),
  ];
  // Under their own names when they stay in order so; else each chapter in
  // a folder of its own.
  final names = [for (final (_, e) in pages) e.name];
  final sorted = [...names]..sort(naturalCompare);
  final plain =
      {
            for (final z in zips)
              for (final e in z.entries) e.name,
          }.length ==
          zips.fold(0, (a, z) => a + z.entries.length) &&
      listEquals(names, sorted);
  final all = zips.fold(
    0,
    (a, z) => a + z.entries.fold(0, (b, e) => b + e.packed),
  );
  final f = File('${(await s.tempDir()).path}/join_${newId()}.cbz');
  final ({String id, int size}) got;
  var done = 0;
  try {
    await _write(f, [
      for (final (i, z) in zips.indexed)
        for (final e in z.entries)
          if (!e.name.endsWith('/'))
            (z, e, plain ? e.name : '${'${i + 1}'.padLeft(4, '0')}/${e.name}'),
    ], (b) => progress?.call((done += b) / (all == 0 ? 1 : all)));
    got = await v.importFile(f);
  } finally {
    if (await f.exists()) await f.delete();
  }
  final a = list.first;
  final one = Chapter(
    id: as?.id ?? newId(),
    att: got.id,
    volume: as?.volume ?? a.volume,
    number: as?.number ?? a.number,
    name: as?.name ?? a.name,
    pages: pages.length,
    size: got.size,
    strip: a.strip,
    read: as?.read ?? list.every((c) => c.read),
  );
  final words = <String, ChapterWords>{};
  for (final c in list) {
    for (final l in c.words.keys) {
      final w = await readWords(v, c, l);
      if (w == null) continue;
      (words[l] ??= ChapterWords(w.to, from: w.from))
        ..smart.addAll(w.smart)
        ..ordered.addAll(w.ordered)
        ..pages.addAll(w.pages);
    }
  }
  final now = v.get(n.id);
  if (now == null) {
    await v.store.deleteAttachment(got.id);
    return null;
  }
  final at = mangaPlace(now);
  now.attachments.add(_file(v, one));
  setChapters(now, [
    for (final o in chaptersOf(now))
      if (!ids.contains(o.id)) o,
    one,
  ]);
  if (at != null && ids.contains(at.chapter)) {
    var before = 0;
    for (final c in list) {
      if (c.id == at.chapter) break;
      before += c.pages;
    }
    setMangaPlace(
      now,
      place ?? (chapter: one.id, page: before + at.page, into: at.into),
    );
  }
  await v.save(now);
  for (final e in words.entries) {
    await saveWords(v, s, now, one.id, e.key, e.value);
  }
  SealedSource.forget();
  for (final c in list) {
    for (final old in [c.att, ...c.words.values]) {
      await v.removeAttachment(now, old);
    }
  }
  return one;
}
