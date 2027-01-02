/// What to look for besides words: the kind, the score, genres and tags,
/// who made it, how long it is, when it was added… and in what order.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'age_states.dart';
import 'covers.dart';
import 'day_log.dart' show isSecret;
import 'episodes.dart';
import 'kind_groups.dart';
import 'makers.dart';
import 'manga.dart';
import 'models.dart';
import 'story.dart' show isStory, storyParts;
import 'templates.dart';
import 'vault.dart';

/// Values to pick from.
enum Facet {
  kind('Тип', single: true),
  marks('Жанры и теги'),
  people('Автор, художник, студия'),
  status('Статус', single: true),
  langs('Язык'),
  series('Серия, группа', single: true),
  age('Возраст', single: true),
  missing('Чего не хватает');

  final String label;

  /// A note has one of these: several picked mean any of them.
  final bool single;
  const Facet(this.label, {this.single = false});
}

/// Numbers and days, from and to.
enum Range {
  score('Моя оценка'),
  maker('Средняя оценка автора, студии'),
  parts('Серии и главы'),
  year('Год выхода'),
  added('Добавлено'),
  seen('Прочитано, просмотрено');

  final String label;
  const Range(this.label);

  bool get days => this == added || this == seen;
}

enum FoundOrder {
  best('По умолчанию'),
  score('По оценке'),
  maker('По оценке автора, студии'),
  name('По названию'),
  added('Сначала новые'),
  changed('Недавно изменённые'),
  year('По году выхода'),
  longest('Больше серий и глав'),
  shortest('Меньше серий и глав'),
  forgotten('Давно не открывал'),
  random('Вразнобой');

  final String label;
  const FoundOrder(this.label);
}

String _norm(String s) => s.trim().toLowerCase().replaceAll('ё', 'е');

class Pick {
  final Set<String> yes, no;

  /// One of [yes] is enough.
  bool any;
  Pick({Set<String>? yes, Set<String>? no, this.any = false})
    : yes = yes ?? {},
      no = no ?? {};

  bool get isEmpty => yes.isEmpty && no.isEmpty;
}

/// yyyymmdd.
int dayNumber(DateTime d) => d.year * 10000 + d.month * 100 + d.day;
DateTime dayOf(int n) => DateTime(n ~/ 10000, n ~/ 100 % 100, n % 100);

class NoteFilter {
  final Map<Facet, Pick> picks;

  /// Days are yyyymmdd; below zero, so many days back from today.
  final Map<Range, (int?, int?)> ranges;

  /// Notes without a score, alone or with those in the range of it.
  bool unrated;
  FoundOrder order;
  int seed = 1;

  NoteFilter({
    Map<Facet, Pick>? picks,
    Map<Range, (int?, int?)>? ranges,
    this.unrated = false,
    this.order = FoundOrder.best,
  }) : picks = picks ?? {},
       ranges = ranges ?? {};

  factory NoteFilter.of(Facet f, Iterable<String> yes, {bool any = false}) =>
      NoteFilter(
        picks: {
          f: Pick(yes: {...yes}, any: any),
        },
      );

  bool get isEmpty =>
      picks.values.every((p) => p.isEmpty) && ranges.isEmpty && !unrated;

  Pick pick(Facet f) => picks[f] ??= Pick(any: f.single);

  void clear() {
    picks.clear();
    ranges.clear();
    unrated = false;
  }

  void setTo(NoteFilter o) {
    clear();
    final x = NoteFilter.fromJson(o.toJson());
    picks.addAll(x.picks);
    ranges.addAll(x.ranges);
    unrated = x.unrated;
    order = x.order;
  }

  /// Not asked → must be there → must not → not asked.
  void turn(Facet f, String value) {
    final p = pick(f);
    if (p.yes.remove(value)) {
      p.no.add(value);
    } else if (!p.no.remove(value)) {
      p.yes.add(value);
    }
  }

  void setRange(Range r, int? from, int? to) {
    if (from == null && to == null) {
      ranges.remove(r);
    } else if (from != null && to != null && from > to && from >= 0) {
      ranges[r] = (to, from);
    } else {
      ranges[r] = (from, to);
    }
  }

  Map<String, dynamic> toJson() => {
    for (final MapEntry(:key, :value) in picks.entries)
      if (!value.isEmpty)
        key.name: {
          if (value.yes.isNotEmpty) 'y': [...value.yes],
          if (value.no.isNotEmpty) 'n': [...value.no],
          if (value.any) 'any': true,
        },
    for (final MapEntry(:key, :value) in ranges.entries)
      'r_${key.name}': [value.$1, value.$2],
    if (unrated) 'unrated': true,
    if (order != FoundOrder.best) 'order': order.name,
  };

  factory NoteFilter.fromJson(Map j) {
    Set<String> set(Object? l) => {
      if (l is List)
        for (final x in l) '$x',
    };
    return NoteFilter(
      picks: {
        for (final f in Facet.values)
          if (j[f.name] case final Map m)
            f: Pick(
              yes: set(m['y']),
              no: set(m['n']),
              any: f.single || m['any'] == true,
            ),
      },
      ranges: {
        for (final r in Range.values)
          if (j['r_${r.name}'] case [final int? a, final int? b])
            if (a != null || b != null) r: (a, b),
      },
      unrated: j['unrated'] == true,
      order:
          FoundOrder.values.asNameMap()['${j['order'] ?? ''}'] ??
          FoundOrder.best,
    );
  }

  bool sameAs(NoteFilter o) => jsonEncode(toJson()) == jsonEncode(o.toJson());

  /// Each condition in words, and how to take it off.
  List<({String said, void Function() drop})> get said => [
    for (final MapEntry(key: f, value: p) in picks.entries) ...[
      if (p.any && p.yes.length > 1)
        (said: p.yes.join(' или '), drop: p.yes.clear)
      else
        for (final x in p.yes) (said: x, drop: () => p.yes.remove(x)),
      for (final x in p.no)
        (
          said: f == Facet.missing ? 'не «$x»' : 'без «$x»',
          drop: () => p.no.remove(x),
        ),
    ],
    for (final r in ranges.keys)
      (said: rangeSaid(r)!, drop: () => ranges.remove(r)),
    if (unrated) (said: 'без оценки', drop: () => unrated = false),
  ];

  String? rangeSaid(Range r) {
    final v = ranges[r];
    if (v == null) return null;
    final (a, b) = v;
    String day(int n) =>
        '${'${n % 100}'.padLeft(2, '0')}.${'${n ~/ 100 % 100}'.padLeft(2, '0')}.${n ~/ 10000}';
    if (r.days) {
      final what = r == Range.added ? 'добавлено' : 'прочитано';
      return a != null && a < 0
          ? '$what за ${dayPresets[-a] ?? '${-a} дн.'}'
          : a == null
          ? '$what до ${day(b!)}'
          : b == null
          ? '$what с ${day(a)}'
          : a == b
          ? '$what ${day(a)}'
          : '$what ${day(a)}–${day(b)}';
    }
    final n = a == b
        ? '$a'
        : a == null
        ? 'до $b'
        : b == null
        ? 'от $a'
        : '$a–$b';
    return switch (r) {
      Range.score => '★ $n',
      Range.maker => 'автор ★ $n',
      Range.parts => '$n сер./гл.',
      _ => '$n г.',
    };
  }
}

const dayPresets = {7: 'неделю', 30: 'месяц', 90: '3 месяца', 365: 'год'};

/// How many episodes or chapters: all seasons written down together.
int partsOf(Node n) {
  final p = progressOf(n);
  return [
    p.total,
    p.done,
    chaptersOf(n).where((c) => c.of.isEmpty).length,
    if (isStory(n)) storyParts(n).length,
  ].reduce(math.max);
}

/// What the kind of a note is called; a manga with its pages here is a
/// comic as well.
List<String> kindsOf(Node n) => switch (n.template?.id) {
  'title' => [
    if (n.str('kind').isNotEmpty) n.str('kind') else 'Тайтл',
    if (chaptersOf(n).isNotEmpty) 'Комикс',
  ],
  'story' => const ['Рассказ'],
  'recipe' => const ['Рецепт'],
  null => [
    chaptersOf(n).isNotEmpty
        ? 'Комикс'
        : n.type != NodeType.note
        ? 'Другое'
        : n.attachments.any((a) => a.kind == AttachmentKind.image)
        ? 'Заметка с фото'
        : 'Заметка',
  ],
  _ => [kindGroupOf(n)],
};

/// Notes to look among: what each one has is found once.
class FilterPool {
  final Vault v;
  final List<Node> notes;
  FilterPool(this.v, this.notes);

  final _had = <Facet, Map<String, List<String>>>{};
  final _num = <Range, Map<String, int?>>{};

  late final Map<String, String> _read = () {
    final out = <String, String>{};
    for (final MapEntry(key: day, value: by) in v.log.read.entries) {
      for (final id in by.keys) {
        if (day.compareTo(out[id] ?? '') > 0) out[id] = day;
      }
    }
    return out;
  }();

  List<String> has(Node n, Facet f) => (_had[f] ??= {})[n.id] ??= _find(n, f);

  List<String> _find(Node n, Facet f) {
    List<String> list(String key) => switch (n.data[key]) {
      final List l => [
        for (final x in l)
          if ('$x'.trim().isNotEmpty) '$x'.trim(),
      ],
      final String s when s.trim().isNotEmpty => [s.trim()],
      _ => const [],
    };
    return switch (f) {
      Facet.kind => kindsOf(n),
      Facet.marks => {...list('genres'), ...n.tags}.toList(),
      Facet.people => {
        ...list('author'),
        ...list('artists'),
        ...list('director'),
      }.toList(),
      Facet.status => list('status'),
      Facet.langs => list('langs'),
      Facet.series => list('franchise'),
      Facet.age => [noteAgeState(v, n).label],
      Facet.missing => [
        if (n.template?.id == 'title' && n.str('author').isEmpty) 'Без автора',
        if (coverOf(v, n) == null) 'Без обложки',
        if (n.template?.id == 'title' && list('genres').isEmpty) 'Без жанров',
        if (n.tags.isEmpty) 'Без тегов',
      ],
    };
  }

  /// The average of each studio, author and artist, by [normTitle].
  late final Map<String, double> makers = () {
    final by = <String, Maker>{};
    for (final m in makersIn(v)) {
      if (m.rated > (by[m.key]?.rated ?? 0)) by[m.key] = m;
    }
    return {for (final m in by.values) m.key: m.score};
  }();

  /// Of the best of those who made it; 0 = none of their works has a score.
  double madeBy(Node n) =>
      makersOf(n).fold(0, (a, m) => math.max(a, makers[normTitle(m.$2)] ?? 0));

  int? number(Node n, Range r) {
    final by = _num[r] ??= {};
    return by.containsKey(n.id) ? by[n.id] : by[n.id] = _count(n, r);
  }

  int? _count(Node n, Range r) {
    switch (r) {
      case Range.score:
        return n.rating == 0 ? null : n.shownRating;
      case Range.maker:
        final x = madeBy(n);
        return x == 0 ? null : x.floor();
      case Range.parts:
        final p = partsOf(n);
        return p == 0 ? null : p;
      case Range.year:
        return int.tryParse(
          RegExp(r'\d{4}').firstMatch(n.str('year'))?.group(0) ?? '',
        );
      case Range.added:
        return dayNumber(n.createdAt);
      case Range.seen:
        var last = _read[n.id] ?? '';
        for (final d in [
          for (final e in n.diary) e.day,
          for (final x in n.pastViews) x.to,
        ]) {
          if (d.length == 10 && d.compareTo(last) > 0) last = d;
        }
        return int.tryParse(last.replaceAll('-', ''));
    }
  }

  bool _inRange(Node n, NoteFilter f, Range r) {
    final x = number(n, r);
    var (a, b) = f.ranges[r]!;
    if (x == null) return false;
    // «От 9 до 10», kept from before there was an 11, means the best too.
    if (r == Range.score && b == 10 && (a ?? 0) < 10) b = null;
    if (a != null && a < 0) {
      final now = v.clock();
      a = dayNumber(DateTime(now.year, now.month, now.day + a));
    }
    return (a == null || x >= a) && (b == null || x <= b);
  }

  bool _picked(Node n, Facet f, Pick p) {
    if (p.isEmpty) return true;
    final had = {for (final x in has(n, f)) _norm(x)};
    if (p.no.any((x) => had.contains(_norm(x)))) return false;
    if (p.yes.isEmpty) return true;
    return p.any || f.single
        ? p.yes.any((x) => had.contains(_norm(x)))
        : p.yes.every((x) => had.contains(_norm(x)));
  }

  /// [but]: this one is not asked, for the numbers beside its values.
  bool fits(Node n, NoteFilter f, {Facet? but}) {
    for (final MapEntry(:key, :value) in f.picks.entries) {
      if (key == but) {
        // What is left out stays left out.
        if (value.no.isNotEmpty && !_picked(n, key, Pick(no: value.no))) {
          return false;
        }
      } else if (!_picked(n, key, value)) {
        return false;
      }
    }
    for (final r in f.ranges.keys) {
      if (r == Range.score && f.unrated && n.rating == 0) continue;
      if (!_inRange(n, f, r)) return false;
    }
    return !f.unrated || n.rating == 0 || f.ranges.containsKey(Range.score);
  }

  List<Node> found(NoteFilter f) => [
    for (final n in notes)
      if (fits(n, f)) n,
  ];

  /// The values of [facet] with how many would be found with each, the
  /// frequent first. The same word in small and big letters is one.
  List<(String, int)> counts(NoteFilter f, Facet facet) {
    final p = f.picks[facet];
    // «Any of»: a value adds its own; «all»: it narrows what is found.
    final loose = facet.single || (p?.any ?? false);
    final n = <String, int>{};
    final spelt = <String, Map<String, int>>{};
    void name(String x, int by) {
      final m = spelt[_norm(x)] ??= {};
      m[x] = (m[x] ?? 0) + by;
    }

    for (final x in {...?p?.yes, ...?p?.no}) {
      n[_norm(x)] = 0;
      name(x, 1 << 30);
    }
    for (final e in notes) {
      final had = has(e, facet);
      if (had.isEmpty) continue;
      final ok = fits(e, f, but: loose ? facet : null);
      final seen = <String>{};
      for (final x in had) {
        name(x, 1);
        if (ok && seen.add(_norm(x))) n[_norm(x)] = (n[_norm(x)] ?? 0) + 1;
      }
    }
    String said(String k) =>
        (spelt[k]!.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
            .first
            .key;
    return [for (final e in n.entries) (said(e.key), e.value)]..sort(
      (a, b) => b.$2 != a.$2
          ? b.$2 - a.$2
          : a.$1.toLowerCase().compareTo(b.$1.toLowerCase()),
    );
  }

  /// «аниме 4 · манга 3».
  String kinds(Iterable<Node> l) {
    final by = <String, int>{};
    for (final n in l) {
      final k = has(n, Facet.kind).first;
      by[k] = (by[k] ?? 0) + 1;
    }
    final s = by.entries.toList()..sort((a, b) => b.value - a.value);
    return [for (final e in s) '${e.key.toLowerCase()} ${e.value}'].join(' · ');
  }

  /// Nothing is found: which condition to take off, and what it gives.
  List<({String said, int gives, void Function() drop})> easier(
    NoteFilter f, {
    bool words = false,
  }) {
    final out = <({String said, int gives, void Function() drop})>[];
    final all = f.said;
    for (var i = 0; i < all.length; i++) {
      final less = NoteFilter()..setTo(f);
      less.said[i].drop();
      // Without words nothing asked for is no search.
      if (less.isEmpty && !words) continue;
      final gives = notes.where((n) => fits(n, less)).length;
      if (gives > 0) {
        out.add((said: all[i].said, gives: gives, drop: all[i].drop));
      }
    }
    return out..sort((a, b) => b.gives - a.gives);
  }

  /// Sorted by the order of [f]; [FoundOrder.best] leaves [l] as it is.
  void sort(List<Node> l, NoteFilter f) {
    int down(int? a, int? b) => (b ?? -1).compareTo(a ?? -1);
    int name(Node a, Node b) =>
        a.displayTitle.toLowerCase().compareTo(b.displayTitle.toLowerCase());
    final opened = v.log.opened;
    int last(Node n) => math.max(
      opened[n.id] ?? 0,
      n.updatedAt.millisecondsSinceEpoch ~/ 60000,
    );
    final int Function(Node, Node)? by = switch (f.order) {
      FoundOrder.best => null,
      FoundOrder.score => (a, b) => down(a.shownRating, b.shownRating),
      FoundOrder.maker => (a, b) => madeBy(b).compareTo(madeBy(a)),
      FoundOrder.name => name,
      FoundOrder.added => (a, b) => b.createdAt.compareTo(a.createdAt),
      FoundOrder.changed => (a, b) => b.updatedAt.compareTo(a.updatedAt),
      FoundOrder.year => (a, b) => down(
        number(a, Range.year),
        number(b, Range.year),
      ),
      FoundOrder.longest => (a, b) => down(
        number(a, Range.parts),
        number(b, Range.parts),
      ),
      FoundOrder.shortest =>
        (a, b) => (number(a, Range.parts) ?? 1 << 40).compareTo(
          number(b, Range.parts) ?? 1 << 40,
        ),
      FoundOrder.forgotten => (a, b) => last(a).compareTo(last(b)),
      FoundOrder.random => null,
    };
    if (f.order == FoundOrder.random) l.shuffle(math.Random(f.seed));
    if (by == null) return;
    l.sort((a, b) {
      final x = by(a, b);
      return x != 0 ? x : name(a, b);
    });
  }
}

// ---------------------------------------------------------------- history

const filtersKept = 10;

/// Whether each name asked for stands on a note that is no secret: what is
/// only behind a password is told nowhere.
bool _open(FilterPool p, NoteFilter f) {
  final want = {
    for (final MapEntry(:key, :value) in f.picks.entries)
      if (key == Facet.marks ||
          key == Facet.people ||
          key == Facet.series ||
          key == Facet.kind)
        for (final x in {...value.yes, ...value.no}) (key, _norm(x)),
  };
  if (want.isEmpty) return true;
  for (final n in p.notes) {
    if (isSecret(p.v, n)) continue;
    want.removeWhere((w) => p.has(n, w.$1).any((x) => _norm(x) == w.$2));
    if (want.isEmpty) return true;
  }
  return false;
}

/// The last filters used, one condition or eight alike.
void keepFilter(Vault v, NoteFilter f) {
  if (f.isEmpty) return;
  if (!_open(FilterPool(v, v.allNotes()), f)) return;
  final kept = NoteFilter()..setTo(f);
  v.log.filters = [
    kept,
    for (final x in v.log.filters)
      if (!x.sameAs(kept)) x,
  ].take(filtersKept).toList();
  v.saveLog();
}

/// Without those that name something not to be seen now.
List<NoteFilter> filtersShown(FilterPool p) => [
  for (final f in p.v.log.filters)
    if (_open(p, f)) f,
];

// ------------------------------------------------------------------- tags

/// «#школа -#драма кит» → the tags asked for and the words left. [typing]:
/// a tag being typed now, null if none is.
({String rest, List<String> yes, List<String> no, String? typing, bool minus})
splitTags(String text, {bool done = false}) {
  final yes = <String>[], no = <String>[], rest = <String>[];
  String? typing;
  var minus = false;
  final words = text.split(' ');
  for (final (i, w) in words.indexed) {
    final m = RegExp(r'^(-?)#(.*)$').firstMatch(w);
    if (m == null) {
      rest.add(w);
      continue;
    }
    final tag = m.group(2)!.trim();
    if (i == words.length - 1 && !done) {
      typing = tag;
      minus = m.group(1)!.isNotEmpty;
    } else if (tag.isNotEmpty) {
      (m.group(1)!.isEmpty ? yes : no).add(tag);
    }
  }
  return (rest: rest.join(' '), yes: yes, no: no, typing: typing, minus: minus);
}

/// Tags to offer for what is typed after «#»: the frequent first, those
/// that begin so before those that only have it inside.
List<(String, int)> tagOffers(FilterPool p, NoteFilter f, String typed) {
  final q = _norm(typed);
  final had = f.picks[Facet.marks];
  final all = [
    for (final x in p.counts(f, Facet.marks))
      if (x.$2 > 0 &&
          !(had?.yes.contains(x.$1) ?? false) &&
          !(had?.no.contains(x.$1) ?? false))
        x,
  ];
  if (q.isEmpty) return all.take(10).toList();
  return [
    ...all.where((x) => _norm(x.$1).startsWith(q)),
    ...all.where((x) => !_norm(x.$1).startsWith(q) && _norm(x.$1).contains(q)),
  ].take(60).toList();
}

/// The tag as it is written in the notes.
String tagWritten(FilterPool p, String typed) => p
    .counts(NoteFilter(), Facet.marks)
    .map((x) => x.$1)
    .firstWhere((x) => _norm(x) == _norm(typed), orElse: () => typed);
