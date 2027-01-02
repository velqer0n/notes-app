/// What chapters are called, read off their own pages: «Глава 2 …» on one of
/// the first, a table of contents, «Конец 1 тома» on the last.
library;

import '../core/crypto.dart' show CorruptDataException;
import '../data/chapter_cuts.dart';
import '../data/manga.dart';
import '../data/models.dart';
import '../data/page_text.dart';
import '../data/page_zip.dart';
import '../data/photo_look.dart' show Pixels;
import '../data/phone_folder.dart' show sealed;
import '../data/vault.dart';
import 'comic_words.dart';
import 'text_eyes.dart';

final _volume = RegExp(
  r'(?:^|\s)(?:том|volume|vol\.?)\s*(\d{1,3})\s*$',
  caseSensitive: false,
);
final _volumeEnd = RegExp(
  r'(?:конец|end of)\s+(?:(\d{1,3})(?:\s*-?\s*(?:го|ого))?\s+тома|'
  r'(?:тома|volume|vol\.?)\s*(\d{1,3}))',
  caseSensitive: false,
);

/// Who made the translation, not what the chapter is called.
final _makers = RegExp(
  r'перев[её]?|клин|тайп|редакт|команд|старал|автор|рисов|групп|translat|'
  r'scan|typeset|\bteam\b|vk\.|t\.me|discord|https?:|www\.|@',
  caseSensitive: false,
);

/// What the lines of one page tell.
typedef PageTells = ({
  Heading? heading,
  Map<String, String> names,
  String volume,
});

PageTells pageTells(List<TextLine> l) {
  final names = <String, String>{};
  var h = pageHeading(l, names: names);
  String tidy(String s) {
    // «Имя……………47» of a table of contents.
    final t = s.replaceFirst(RegExp(r'[\s.…·_]{2,}\d*\s*$'), '').trim();
    return t.length < 3 || _makers.hasMatch(t) ? '' : t;
  }

  if (h != null) {
    h = (number: h.number, name: tidy(h.name), ends: h.ends, said: h.said);
  }
  var volume = '';
  for (final x in l) {
    final m = _volumeEnd.firstMatch(x.text);
    if (m != null) return (heading: h, names: const {}, volume: m[1] ?? m[2]!);
    if (x.text.length < 40) volume = _volume.firstMatch(x.text)?[1] ?? volume;
  }
  return (
    heading: h,
    names: {
      for (final e in names.entries)
        if (tidy(e.value) case final t when t.isNotEmpty) e.key: t,
    },
    volume: volume,
  );
}

/// Reads the page [i] of [c]; negative: from the end.
typedef PageAsk = Future<List<TextLine>> Function(Chapter c, int i);

/// Fills what is empty in the chapters [ids] of [n]: nothing that is said
/// there already is changed. How many were filled.
Future<int> nameChapters(
  Vault v,
  Node n,
  List<String> ids,
  PageAsk ask, {
  required bool Function() stopped,
  void Function(int i, int all)? on,
}) async {
  final names = <String, String>{}, volumes = <String, String>{};
  final filled = <String, ({String volume, String number, String name})>{};
  // «Глава 5» that the app itself has put for want of anything.
  String nameOf(Chapter c) =>
      c.number.isEmpty && RegExp(r'^Глава \d+$').hasMatch(c.name) ? '' : c.name;
  final line = [
    for (final c in chaptersOf(n))
      if (ids.contains(c.id) &&
          !c.away &&
          (c.number.isEmpty || nameOf(c).isEmpty))
        c,
  ];
  var vain = 0;
  for (final (i, c) in line.indexed) {
    // Three without a word: this comic does not write it.
    if (stopped() || vain >= 3) break;
    on?.call(i, line.length);
    if (c.number.isNotEmpty && names.containsKey(c.number)) continue;
    var volume = '', number = '', name = '';
    for (var p = 0; p < 6 && !stopped(); p++) {
      final t = pageTells(await ask(c, p));
      if (t.volume.isNotEmpty && volume.isEmpty) volume = t.volume;
      for (final e in t.names.entries) {
        names[e.key] ??= e.value;
        if (volume.isNotEmpty) volumes[e.key] ??= volume;
      }
      final h = t.heading;
      if (h != null &&
          !h.ends &&
          h.number.isNotEmpty &&
          (c.number.isEmpty || c.number == h.number)) {
        number = h.number;
        name = h.name;
      }
      if (number.isNotEmpty || names.containsKey(c.number)) break;
    }
    if (c.volume.isEmpty && volume.isEmpty) {
      for (var p = -1; p > -4 && volume.isEmpty && !stopped(); p--) {
        volume = pageTells(await ask(c, p)).volume;
      }
    }
    vain = volume.isEmpty && number.isEmpty && !names.containsKey(c.number)
        ? vain + 1
        : 0;
    filled[c.id] = (volume: volume, number: number, name: name);
  }
  if (v.isDisposed || v.get(n.id) == null) return 0;
  final all = chaptersOf(n);
  final keys = {for (final c in all) c.key};
  var done = 0;
  final out = <Chapter>[];
  for (final c in all) {
    final f = filled[c.id];
    final number = c.number.isEmpty ? f?.number ?? '' : c.number;
    final volume = c.volume.isNotEmpty
        ? c.volume
        : f != null && f.volume.isNotEmpty
        ? f.volume
        : volumes[number] ?? '';
    final own = ids.contains(c.id) ? nameOf(c) : c.name;
    final name = own.isNotEmpty
        ? own
        : f != null && f.name.isNotEmpty
        ? f.name
        : names[number] ?? c.name;
    final x = c.renamed(volume: volume, number: number, name: name);
    final same =
        x.volume == c.volume && x.number == c.number && x.name == c.name;
    if (same || x.key != c.key && !keys.add(x.key)) {
      out.add(c);
      continue;
    }
    out.add(x);
    done++;
  }
  if (done > 0) {
    setChapters(n, out);
    await v.save(n, touch: false);
  }
  return done;
}

/// All that is written on a page: the name of a chapter may be small and in a
/// corner. Drawn letters «ГЛАВА» pass for Latin «TAABA»: with no heading, and
/// nothing of the East there, it is read as Russian too.
Future<List<TextLine>> readForNames(TextEyes eyes, Pixels px) async {
  final l = await readPage(eyes, px);
  final t = pageTells(l);
  if (l.isEmpty ||
      t.heading != null ||
      t.names.isNotEmpty ||
      l.any((x) => _notLatin.hasMatch(x.text))) {
    return l;
  }
  final ru = await readPage(eyes, px, lang: 'ru');
  return pageTells(ru).heading != null ? ru : l;
}

/// Read by the network of the East as its own, or Russian already.
final _notLatin = RegExp(r'[\u3040-\u30ff\u3400-\u9fff]{2}|[а-яё]{4}');

/// Pages of [v] read by [eyes].
PageAsk pagesBy(Vault v, TextEyes eyes) {
  String? att;
  PageZip? zip;
  return (c, i) async {
    try {
      if (att != c.att) {
        zip = await PageZip.open(sealed(v, c.att));
        att = c.att;
      }
      final z = zip!, pages = z.pages();
      // A short chapter: its last ones were read among the first.
      final k = i < 0 ? pages.length + i : i;
      if (k < 0 || k >= pages.length || i < 0 && k < 6) return const [];
      final px = await readable(
        await z.read(pages[k]),
        await z.sizeOf(pages[k]) ?? (1, 1),
      );
      if (px == null) return const [];
      return await readForNames(eyes, px);
    } on CorruptDataException {
      return const [];
    }
  };
}
