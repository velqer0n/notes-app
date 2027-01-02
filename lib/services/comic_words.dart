import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../core/crypto.dart' show CorruptDataException;
import '../data/manga.dart';
import '../data/models.dart';
import '../data/page_looks.dart' show pagePixels;
import '../data/name_book.dart';
import '../data/page_order.dart';
import '../data/page_text.dart';
import '../data/page_words.dart';
import '../data/page_zip.dart';
import '../data/phone_folder.dart' show sealed;
import '../data/photo_look.dart';
import '../data/translate_text.dart';
import '../data/vault.dart';
import 'background_work.dart';
import 'extra_part.dart';
import 'light_translator.dart';
import 'smart_translator.dart';
import 'platform_services.dart';
import 'text_eyes.dart';

/// In place of a language: words read off the pages and not translated.
const readOnly = 'text';

/// What a page is known by in [ChapterWords].
String wordsKey(ZipEntry e) => '${e.crc.toRadixString(16)}_${e.size}';

/// The translation of [c] into [lang]; null: none, or its file is spoiled.
Future<ChapterWords?> readWords(Vault v, Chapter c, String lang) async {
  final id = c.words[lang];
  if (id == null) return null;
  try {
    return ChapterWords.fromBytes(await v.readAttachment(id));
  } catch (_) {
    return null;
  }
}

/// Keeps [w] as the translation of the chapter [id] of [n]; null takes the
/// translation into [lang] away.
Future<void> saveWords(
  Vault v,
  PlatformServices s,
  Node n,
  String id,
  String lang,
  ChapterWords? w,
) async {
  Attachment? fresh;
  if (w != null) {
    final dir = await s.tempDir();
    final f = File('${dir.path}/words_${newId()}.json');
    try {
      await f.writeAsBytes(w.toBytes());
      final got = await v.importFile(f);
      fresh = Attachment(
        id: got.id,
        kind: AttachmentKind.file,
        name: 'перевод.json',
        size: got.size,
        createdAt: v.clock(),
      );
    } finally {
      if (await f.exists()) await f.delete();
    }
  }
  final now = v.get(n.id);
  final list = now == null ? const <Chapter>[] : chaptersOf(now);
  final c = list.where((c) => c.id == id).firstOrNull;
  if (now == null || c == null) {
    // Deleted while it was being translated.
    if (fresh != null) await v.store.deleteAttachment(fresh.id);
    return;
  }
  final old = c.words[lang];
  c.words = {
    for (final e in c.words.entries)
      if (e.key != lang) e.key: e.value,
    lang: ?fresh?.id,
  };
  c.by = {
    for (final e in c.by.entries)
      if (e.key != lang) e.key: e.value,
    if (w != null && w.by != 'light') lang: w.by,
  };
  if (fresh != null) {
    fresh.name = wordsFileName(c, lang);
    now.attachments.add(fresh);
  }
  setChapters(now, list);
  await v.save(now, touch: false);
  if (old != null) await v.removeAttachment(now, old, touch: false);
}

/// The points of a page as they are read: fine enough for small letters,
/// and not more than the memory of a phone takes.
Future<Pixels?> readable(Uint8List bytes, (int, int) size) {
  final (w, h) = size;
  final most = math.sqrt(14e6 * w / math.max(1, h)).floor();
  return pagePixels(bytes, math.min(1600, math.max(320, most)));
}

Future<List<PageBubble>> _places(List<TextBlock> l, Pixels p, ReadWay way) =>
    Isolate.run(() => inOrder([for (final b in l) placeOf(b, p)], p, way));

/// [l] in the order it is said on the page [p].
List<PageBubble> inOrder(List<PageBubble> l, Pixels p, ReadWay way) {
  if (l.length < 2) return l;
  if (p.h > p.w * 2.4) way = ReadWay.down;
  return [
    for (final i in phraseOrder(
      [for (final b in l) b.box],
      framesOf(p, way),
      way,
    ))
      l[i],
  ];
}

/// Which way [n] is read: as said for it, else as the reader turns pages.
ReadWay wayOf(Vault v, Node n) =>
    ReadWay.values.asNameMap()[n.data['sayWay']] ??
    (n.data['mangaMode'] == 'strip'
        ? ReadWay.down
        : v.settings.manga['ltr'] == true
        ? ReadWay.left
        : ReadWay.right);

/// Reads and translates words of pictures: one place for the reader, a
/// photo and the work in the background.
class WordsMaker {
  final TextEyes eyes;
  final LightTranslator engine;
  WordsMaker(this.eyes, this.engine);

  /// For tests: how eyes are opened.
  @visibleForTesting
  static TextEyes Function()? makeEyes;

  /// Only to read; null: its files are not on the phone.
  static TextEyes? openEyes() =>
      makeEyes?.call() ??
      (ExtraPart.pages.dir == null ? null : OnnxTextEyes(ExtraPart.pages.dir!));

  static WordsMaker? open(PlatformServices s) {
    final engine = s.lightTranslator;
    if (engine == null) return null;
    return WordsMaker(
      makeEyes?.call() ?? OnnxTextEyes(ExtraPart.pages.dir!),
      engine,
    );
  }

  /// Everything that is said on [p], not translated yet.
  Future<List<PageBubble>> read(
    Pixels p, {
    String? from,
    ReadWay way = ReadWay.right,
  }) async {
    final lines = await readPage(eyes, p, lang: from);
    final l = blocksOf(lines).where(saysSomething).toList();
    return l.isEmpty ? const [] : _places(l, p, way);
  }

  /// The language of [l]: kana tells Japanese, a page of signs alone is of
  /// the same language as the pages before it.
  static String? langOf(List<PageBubble> l, {String known = ''}) {
    final g = guessLang(l.map((b) => b.text).join('\n'));
    return g == 'zh' && known == 'ja' ? 'ja' : g;
  }

  /// Fills [PageBubble.out] of [l]. [smart]: by the smart translator; what
  /// it would not say is said by the light one, if that is on the phone.
  Future<void> translate(
    List<PageBubble> l, {
    required String from,
    required String to,
    Fixes fixes = const [],
    bool smart = false,
    bool Function()? stop,
  }) async {
    final todo = [
      for (final b in l)
        if (!b.own) b,
    ];
    if (todo.isEmpty) return;
    if (smart) {
      final r = await smartLines(
        _services!.smartTranslator!,
        await SmartPart.fileFor(_services!, _choice),
        [
          for (final b in todo)
            calmCapitals(b.text.replaceAll('\n', ' ').trim()),
        ],
        from: from,
        to: to,
        comic: true,
        names: fixes,
        stop: stop,
      );
      final left = <PageBubble>[];
      for (final (i, b) in todo.indexed) {
        r[i] == null ? left.add(b) : b.out = withFixes(r[i]!, fixes);
      }
      if (left.isEmpty || (stop?.call() ?? false)) return;
      final spare = LightPart(lightWays(from, to));
      await spare.look(_services!);
      if (spare.ready) await translate(left, from: from, to: to, fixes: fixes);
      return;
    }
    final part = LightPart(lightWays(from, to));
    if (part.dir == null) await part.look(_services!);
    final r = (await translateText(
      [for (final b in todo) b.text.replaceAll('\n', ' ')].join('\n'),
      (lines) => engine.translate(part.dir!, part.ways, lines),
    )).split('\n');
    for (final (i, b) in todo.indexed) {
      b.out = withFixes(i < r.length ? r[i].trim() : '', fixes);
    }
  }

  PlatformServices? _services;

  /// Which of the smart ones was chosen.
  Object? _choice;
  WordsMaker on(PlatformServices s, [Object? choice]) {
    _services = s;
    _choice = choice;
    return this;
  }

  Future<void> close() => eyes.close();
}

/// Translates chapters while the app is used: goes on from the page where
/// it was stopped.
class ComicTranslator extends ChangeNotifier {
  ComicTranslator._(this.vault);
  static final _of = Expando<ComicTranslator>();
  static ComicTranslator of(Vault v) => _of[v] ??= ComicTranslator._(v);

  final Vault vault;

  /// Of each comic its own: they wait for one another in the queue.
  final _tasks = <String, WorkTask>{};
  WorkTask? lastOf(Node n) => _tasks[n.id];
  WorkTask? taskOf(Node n) => switch (_tasks[n.id]) {
    final t? when t.running => t,
    _ => null,
  };

  /// A translation was put right or taken away: shown anew.
  void changed() => notifyListeners();

  /// The chapter being translated.
  String? now;

  /// [from] '' = by the letters of the pages.
  Future<void> run(
    PlatformServices s,
    Node n,
    List<Chapter> chapters, {
    String from = '',
    required String to,
    bool smart = false,
  }) async {
    if (taskOf(n) != null) return;
    var stop = false;
    final work = BackgroundWork.instance;
    final t = _tasks[n.id] = work.start(
      s,
      to == readOnly
          ? 'Читаю надписи «${n.displayTitle}»'
          : 'Перевожу «${n.displayTitle}»',
      onStop: () => stop = true,
    );
    bool ended() => stop || vault.isDisposed;
    var pages = 0, said = 0, same = 0, bad = 0;
    final need = <String>{};
    WordsMaker? maker;
    try {
      await work.turn(t);
      maker = WordsMaker.open(s)?.on(s, vault.settings.views['translator']);
      if (maker == null && !ended()) {
        throw StateError('нет файлов распознавания');
      }
      for (final (at, c) in chapters.indexed) {
        if (ended()) break;
        if (c.away) continue;
        now = c.id;
        notifyListeners();
        final z = await PageZip.open(sealed(vault, c.att));
        final list = z.pages();
        final w = await readWords(vault, c, to) ?? ChapterWords(to, from: from);
        var unsaved = 0;
        final since = Stopwatch()..start();
        Future<void> keep() async {
          if (unsaved == 0 || vault.isDisposed) return;
          unsaved = 0;
          since.reset();
          await saveWords(vault, s, n, c.id, to, w);
          notifyListeners();
        }

        try {
          for (final (i, e) in list.indexed) {
            if (ended()) break;
            final key = wordsKey(e);
            final had = w.pages[key];
            if (had != null &&
                (!smart || w.smart.contains(key) || had.isEmpty)) {
              continue;
            }
            await work.turn(t);
            if (ended()) break;
            now = c.id;
            work.update(
              t,
              line:
                  '${chapters.length > 1 ? '${c.label}: ' : ''}'
                  'страница ${i + 1} из ${list.length}',
              progress: (at + i / list.length) / chapters.length,
            );
            // Read already for the light one: only said anew.
            var l = had;
            if (l == null) {
              final Pixels? p;
              try {
                p = await readable(
                  await z.read(e),
                  await z.sizeOf(e) ?? (1, 1),
                );
              } on CorruptDataException {
                bad++;
                continue;
              }
              if (p == null) {
                bad++;
                continue;
              }
              l = await maker!.read(
                p,
                from: from.isEmpty ? null : from,
                way: wayOf(vault, vault.get(n.id) ?? n),
              );
              w.setOrder(key, wayOf(vault, vault.get(n.id) ?? n));
            }
            if (ended()) break;
            final lang = from.isEmpty
                ? WordsMaker.langOf(l, known: w.from)
                : from;
            if (to == readOnly) {
              if (w.from.isEmpty && lang != null) w.from = lang;
              said += l.length;
            } else if (l.isNotEmpty && lang != null) {
              if (lang == to) {
                same++;
                l.clear();
              } else {
                if (w.from.isEmpty || lang == 'ja') w.from = lang;
                if (!smart) {
                  final part = LightPart(lightWays(lang, to));
                  await part.look(s);
                  if (!part.ready) {
                    need.add(lang);
                    continue;
                  }
                }
                await maker!.translate(
                  l,
                  from: lang,
                  to: to,
                  fixes: fixesFor(vault, vault.get(n.id) ?? n),
                  smart: smart,
                  stop: ended,
                );
                // Half said: the page is begun anew next time.
                if (smart && ended()) break;
                said += l.length;
              }
            }
            if (smart) w.smart.add(key);
            w.pages[key] = l;
            pages++;
            unsaved++;
            // What is ready is seen in the reader at once.
            if (since.elapsed.inSeconds >= 20 || w.pages.length == 1) {
              await keep();
            }
          }
        } finally {
          await keep();
        }
      }
      work.finish(
        t,
        failed: need.isNotEmpty && pages == 0,
        result: need.isNotEmpty
            ? 'Для языка «${need.map((l) => translateLangs[l] ?? l).join(', ')}» '
                  'нет файлов переводчика. Нажмите «Перевести» ещё раз — '
                  'предложу скачать'
            : stop
            ? 'Остановлено. Переведённое сохранено, продолжить можно с этого '
                  'места'
            : pages == 0
            ? to == readOnly
                  ? 'Всё уже было прочитано'
                  : 'Всё уже было переведено'
            : same == pages
            ? 'Здесь и так этот язык'
            : [
                to == readOnly
                    ? 'Прочитано страниц: $pages'
                    : 'Переведено страниц: $pages',
                if (said == 0) 'надписей не нашлось',
                if (bad > 0) 'не открылись: $bad',
              ].join(', '),
      );
    } on PlatformException {
      work.finish(
        t,
        failed: true,
        result:
            'Не хватило памяти телефона. Переведённое сохранено: закройте '
            'другие приложения и продолжите',
      );
    } catch (e) {
      work.finish(t, failed: true, result: 'Перевод прервался: $e');
    } finally {
      now = null;
      SealedSource.forget();
      if (maker != null) unawaited(maker.close());
      if (smart) unawaited(s.smartTranslator?.close());
      if (!vault.isDisposed) notifyListeners();
    }
  }
}

/// The language of the pages of [l]: by the first of them that say enough.
Future<String?> guessComicLang(
  Vault v,
  PlatformServices s,
  List<Chapter> l,
) async {
  final maker = WordsMaker.open(s)?.on(s);
  if (maker == null) return null;
  var known = '', looked = 0;
  try {
    for (final c in l) {
      if (c.away) continue;
      final z = await PageZip.open(sealed(v, c.att));
      // The cover often has a title in another language.
      for (final e in z.pages().skip(z.pages().length > 3 ? 1 : 0)) {
        if (looked++ >= 6) return known.isEmpty ? null : known;
        final p = await readable(await z.read(e), await z.sizeOf(e) ?? (1, 1));
        if (p == null) continue;
        final got = await maker.read(p);
        if (got.length < 2) continue;
        known = WordsMaker.langOf(got, known: known) ?? known;
        // Signs alone may be of either; kana settles it.
        if (known.isNotEmpty && known != 'zh') return known;
      }
    }
  } finally {
    SealedSource.forget();
    unawaited(maker.close());
  }
  return known.isEmpty ? null : known;
}

/// [w] as text, for a look at everything said in a chapter.
String wordsAsText(ChapterWords w) => const LineSplitter()
    .convert(
      [for (final l in w.pages.values) ...l.map((b) => b.out)].join('\n'),
    )
    .where((l) => l.isNotEmpty)
    .join('\n');
