import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'models.dart';
import 'sqlite_read.dart';
import 'translate_text.dart' show guessLang;

/// A word or a phrase with what it means, and how well it is known.
class Phrase {
  final String id;

  /// Said in the other language; in one's own; and what helps: how it is
  /// read, an example.
  final String said, means, note;

  /// 0 = new; after that each time it is remembered it waits longer.
  final int step;

  /// The day (of the epoch) it is to be asked again.
  final int day;
  const Phrase(
    this.id,
    this.said,
    this.means, {
    this.note = '',
    this.step = 0,
    this.day = 0,
  });

  static const _waits = [0, 1, 3, 7, 16, 35, 90];
  static const top = 6;
  bool get known => step >= 4;

  Phrase put({String? said, String? means, String? note}) => Phrase(
    id,
    said ?? this.said,
    means ?? this.means,
    note: note ?? this.note,
    step: step,
    day: day,
  );

  /// After it was asked on [today].
  Phrase answered(bool right, int today) {
    final s = right ? math.min(step + 1, top) : 1;
    return Phrase(
      id,
      said,
      means,
      note: note,
      step: s,
      day: today + (right ? _waits[s] : 0),
    );
  }

  Phrase forgotten() => Phrase(id, said, means, note: note);

  Map<String, dynamic> toJson() => {
    'id': id,
    'a': said,
    'b': means,
    if (note.isNotEmpty) 'n': note,
    if (step > 0) 's': step,
    if (day > 0) 'd': day,
  };
  static Phrase? fromJson(Object? j) =>
      j is Map && j['id'] is String && j['a'] is String && j['b'] is String
      ? Phrase(
          j['id'] as String,
          j['a'] as String,
          j['b'] as String,
          note: j['n'] as String? ?? '',
          step: (j['s'] as num?)?.toInt() ?? 0,
          day: (j['d'] as num?)?.toInt() ?? 0,
        )
      : null;
}

int dayOf(DateTime t) =>
    DateTime.utc(t.year, t.month, t.day).millisecondsSinceEpoch ~/ 86400000;

bool isPhrases(Node n) => n.data['template'] == 'phrases';

/// «Набор фраз»: kept in a note, so it lies in folders, is found by the
/// search and goes into the copies as they do.
class PhraseSet {
  /// The language of [Phrase.said] and of [Phrase.means].
  final String lang, own;
  final List<Phrase> items;
  const PhraseSet(this.items, {this.lang = 'en', this.own = 'ru'});

  static PhraseSet of(Node n) => switch (n.data['phrases']) {
    final Map j => PhraseSet(
      [for (final x in j['items'] as List? ?? const []) ?Phrase.fromJson(x)],
      lang: j['lang'] as String? ?? 'en',
      own: j['own'] as String? ?? 'ru',
    ),
    _ => const PhraseSet([]),
  };
  void into(Node n) => n.data['phrases'] = {
    'lang': lang,
    'own': own,
    'items': [for (final x in items) x.toJson()],
  };

  PhraseSet withItems(List<Phrase> l) => PhraseSet(l, lang: lang, own: own);

  int get known => items.where((x) => x.known).length;
  int get begun => items.where((x) => x.step > 0).length;
  List<Phrase> due(int today) => [
    for (final x in items)
      if (x.step > 0 && x.day <= today) x,
  ];

  /// What to ask now: what is due, then a few new ones. [all]: everything,
  /// the least known first.
  List<Phrase> round(int today, {bool all = false, int fresh = 10}) {
    if (all) {
      return [...items]..sort((a, b) => a.step.compareTo(b.step));
    }
    final d = due(today)..sort((a, b) => a.day.compareTo(b.day));
    return [
      ...d.take(30),
      ...items.where((x) => x.step == 0).take(d.length > 20 ? 0 : fresh),
    ];
  }

  static String _plain(String t) => t
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();

  /// Those of [more] that are not here yet.
  List<Phrase> fresh(Iterable<Phrase> more) {
    final have = {for (final x in items) _plain(x.said)};
    return [
      for (final x in more)
        if (have.add(_plain(x.said))) x,
    ];
  }
}

/// A list read from a file or pasted: columns to choose from.
class PhraseTable {
  final String name;
  final List<List<String>> rows;
  const PhraseTable(this.name, this.rows);

  int get columns => rows.fold(0, (a, r) => math.max(a, r.length));

  /// Which columns are the phrase, its meaning and the help.
  (int, int, int) get guess {
    final n = columns;
    if (n < 2) return (0, 0, -1);
    final ru = [for (var c = 0; c < n; c++) _share(c, 'ru')];
    final full = [for (var c = 0; c < n; c++) _share(c, null)];
    int best(List<double> l, [Set<int> not = const {}]) {
      var at = -1;
      for (var i = 0; i < n; i++) {
        if (!not.contains(i) && (at < 0 || l[i] > l[at] + .15)) at = i;
      }
      return at;
    }

    final means = ru.any((x) => x > .5) ? best(ru) : 1;
    final said = best(full, {means});
    final rest = [
      for (var c = 0; c < n; c++)
        if (c != means && c != said && full[c] > .5) c,
    ];
    return (said, means, rest.firstOrNull ?? -1);
  }

  /// How often a column is written (in [lang]).
  double _share(int c, String? lang) {
    final l = rows.take(200).toList();
    if (l.isEmpty) return 0;
    return l
            .where(
              (r) =>
                  c < r.length &&
                  r[c].isNotEmpty &&
                  (lang == null || guessLang(r[c]) == lang),
            )
            .length /
        l.length;
  }

  List<Phrase> take(int said, int means, int note, String Function() id) => [
    for (final r in rows)
      if (said < r.length &&
          means < r.length &&
          r[said].isNotEmpty &&
          r[means].isNotEmpty)
        Phrase(
          id(),
          r[said],
          r[means],
          note: note >= 0 && note < r.length ? r[note] : '',
        ),
  ];
}

String _clean(String t) => t
    .replaceAll(RegExp(r'\[sound:[^\]]*\]'), '')
    .replaceAll(RegExp(r'<br\s*/?>|</(div|p|li)>', caseSensitive: false), ' ')
    .replaceAll(RegExp(r'<style.*?</style>', dotAll: true), '')
    .replaceAll(RegExp(r'<[^>]*>'), '')
    .replaceAllMapped(RegExp(r'\{\{c\d+::(.*?)(::.*?)?\}\}'), (m) => m[1]!)
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// A list as people write and programs save them: tabs, semicolons, commas
/// in quotes, or «word — meaning» in each line.
PhraseTable readPhrases(String text, {String name = ''}) {
  final lines = const LineSplitter()
      .convert(text.replaceFirst('\ufeff', ''))
      .where((l) => l.trim().isNotEmpty)
      .toList();
  // Anki writes what it is made with at the top.
  final heads = lines.takeWhile((l) => l.startsWith('#')).toList();
  final body = lines.skip(heads.length).toList();
  var t = name;
  for (final h in heads) {
    if (h.toLowerCase().startsWith('#name:')) t = h.substring(6).trim();
  }
  int having(Pattern p) => body.where((l) => l.contains(p)).length;
  final most = body.length * .6;
  final List<List<String>> rows;
  if (having('\t') > most) {
    rows = [for (final l in body) l.split('\t')];
  } else if (having(';') > most) {
    rows = [for (final l in body) _quoted(l, ';')];
  } else if (having(RegExp(r'\s[—–=-]\s')) > most) {
    rows = [
      for (final l in body)
        if (RegExp(r'^(.*?)\s+[—–=-]\s+(.*)$').firstMatch(l) case final m?)
          [
            // «1. », «• » of a list.
            m[1]!.replaceFirst(RegExp(r'^\s*(\d+[.)]|[•*-])\s+'), ''),
            m[2]!,
          ],
    ];
  } else if (having(',') > most) {
    rows = [for (final l in body) _quoted(l, ',')];
  } else {
    rows = const [];
  }
  return PhraseTable(t, [
    for (final r in rows)
      if (r.length > 1) [for (final x in r) _clean(x)],
  ]);
}

List<String> _quoted(String l, String by) {
  final out = <String>[];
  final b = StringBuffer();
  var inside = false;
  for (var i = 0; i < l.length; i++) {
    final c = l[i];
    if (c == '"') {
      if (inside && i + 1 < l.length && l[i + 1] == '"') {
        b.write('"');
        i++;
      } else {
        inside = !inside;
      }
    } else if (c == by && !inside) {
      out.add(b.toString());
      b.clear();
    } else {
      b.write(c);
    }
  }
  return out..add(b.toString());
}

/// Cards of an Anki deck (.apkg). Null: made by a newer Anki, which packs
/// them another way.
PhraseTable? readAnki(Uint8List apkg, {String name = ''}) {
  final z = ZipDecoder().decodeBytes(apkg);
  if (z.findFile('collection.anki21b') != null) return null;
  final f = z.findFile('collection.anki21') ?? z.findFile('collection.anki2');
  final b = f?.readBytes();
  if (b == null) return null;
  final rows = [
    for (final r in SqliteRead(b).table('notes'))
      if (r.length > 6 && r[6] is String)
        [for (final x in (r[6]! as String).split('\x1f')) _clean(x)],
  ];
  return PhraseTable(name, rows);
}

/// The same as others read it: tabs, a phrase a line.
String phrasesText(PhraseSet s, String name) => [
  '#separator:tab',
  '#name:$name',
  for (final x in s.items)
    [
      x.said,
      x.means,
      if (x.note.isNotEmpty) x.note,
    ].map((t) => t.replaceAll(RegExp(r'[\t\n]+'), ' ')).join('\t'),
].join('\n');
