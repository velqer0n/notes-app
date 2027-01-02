import '../core/natural_sort.dart';
import 'criteria.dart';
import 'episodes.dart';
import 'models.dart';
import 'profile.dart';
import 'templates.dart';
import 'title_parts.dart';

/// A line a character said, and where.
class Quote {
  String text;
  String when;
  Quote({this.text = '', this.when = ''});

  Map<String, dynamic> toJson() => {'t': text, if (when.isNotEmpty) 'w': when};
  factory Quote.fromJson(Map j) =>
      Quote(text: '${j['t'] ?? ''}', when: '${j['w'] ?? ''}');
}

/// Mark for "my favourite" of this character: Хасбандо for men.
String favMarkFor(Node n) =>
    n.str('gender') == 'Мужской' ? 'Хасбандо' : waifuMark;

extension NodeCharacter on Node {
  List<Quote> get quotes => [
    for (final e in (data['quotes'] as List?) ?? const [])
      if (e is Map) Quote.fromJson(e),
  ];
  set quotes(List<Quote> v) {
    final keep = v.where((q) => q.text.trim().isNotEmpty).toList();
    if (keep.isEmpty) {
      data.remove('quotes');
    } else {
      data['quotes'] = [for (final q in keep) q.toJson()];
    }
  }

  /// Parts of titles the character is in, set by hand: "titleId:partId".
  Set<String> get appears => {
    for (final e in (data['appears'] as List?) ?? const []) '$e',
  };
  set appears(Set<String> v) {
    if (v.isEmpty) {
      data.remove('appears');
    } else {
      data['appears'] = v.toList()..sort();
    }
  }

  List<String> get traits => [
    for (final t in (data['traits'] as List?) ?? const []) '$t',
  ];

  bool get isFavourite => hasMark(this, favMarkFor(this));
}

/// Turns the favourite mark (Вайфу / Хасбандо) on or off.
void setFavourite(Node n, bool on) {
  final mark = favMarkFor(n);
  final list = n.traits
    ..removeWhere((t) => t.toLowerCase() == mark.toLowerCase());
  if (on) list.add(mark);
  if (list.isEmpty) {
    n.data.remove('traits');
  } else {
    n.data['traits'] = list;
  }
}

/// Characters with the same favourite mark, best first: score, then name.
List<Node> favouritesLike(Iterable<Node> all, Node n) {
  final mark = favMarkFor(n);
  final out = [
    for (final x in all)
      if (!x.isTrashed && x.data['template'] == 'character' && hasMark(x, mark))
        x,
  ];
  out.sort((a, b) {
    final c = b.shownRating.compareTo(a.shownRating);
    return c != 0 ? c : naturalCompare(a.displayTitle, b.displayTitle);
  });
  return out;
}

/// Place among favourites: (1-based place, how many), or null. With a
/// tier list for the mark («Мои вайфу») its rows decide first; then the
/// score. Equal ones share a place (two 10s are both #1), never
/// alphabetical order.
(int, int)? favouriteRank(Iterable<Node> all, Node n) {
  if (!n.isFavourite) return null;
  final list = favouritesLike(all, n);
  if (!list.any((x) => x.id == n.id)) return null;
  final mark = favMarkFor(n).toLowerCase();
  final tier = all
      .where(
        (t) =>
            !t.isTrashed &&
            t.data['template'] == 'tier' &&
            t.str('tierTag').toLowerCase() == mark,
      )
      .firstOrNull;
  final row = <String, int>{};
  if (tier != null) {
    for (final (i, r) in tierRows(tier).indexed) {
      for (final e in r.items) {
        if (e.targetId != null) row.putIfAbsent(e.targetId!, () => i);
      }
    }
  }
  (int, int) key(Node x) => (row[x.id] ?? 1 << 20, -x.shownRating);
  int cmp((int, int) a, (int, int) b) =>
      a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2);
  final mine = key(n);
  final better = list.where((x) => cmp(key(x), mine) < 0).length;
  return (better + 1, list.length);
}

const _zodiac = [
  // (month, first day of the next sign), sign before that day.
  (1, 20, '♑ Козерог', '♒ Водолей'),
  (2, 19, '♒ Водолей', '♓ Рыбы'),
  (3, 21, '♓ Рыбы', '♈ Овен'),
  (4, 20, '♈ Овен', '♉ Телец'),
  (5, 21, '♉ Телец', '♊ Близнецы'),
  (6, 21, '♊ Близнецы', '♋ Рак'),
  (7, 23, '♋ Рак', '♌ Лев'),
  (8, 23, '♌ Лев', '♍ Дева'),
  (9, 23, '♍ Дева', '♎ Весы'),
  (10, 23, '♎ Весы', '♏ Скорпион'),
  (11, 22, '♏ Скорпион', '♐ Стрелец'),
  (12, 22, '♐ Стрелец', '♑ Козерог'),
];

/// "♑ Козерог" for a day of a month.
String zodiacSign(int month, int day) {
  final z = _zodiac[month - 1];
  return day < z.$2 ? z.$3 : z.$4;
}

const _monthsShort = [
  'янв',
  'фев',
  'мар',
  'апр',
  'мая',
  'июн',
  'июл',
  'авг',
  'сен',
  'окт',
  'ноя',
  'дек',
];

/// Big numbers under a character's photo: age, height, birthday…
/// (value, caption), the ones that are filled in.
List<(String, String)> characterFacts(Node n) {
  final out = <(String, String)>[];
  String num(String v, String unit) =>
      v.replaceAll(RegExp('\\s*$unit\\.?\$'), '').trim();
  final age = n.str('age').isNotEmpty
      ? n.str('age')
      : n.profileValue('Возраст');
  if (age.isNotEmpty) out.add((num(age, 'лет'), 'лет'));
  final h = n.profileValue('Рост');
  if (h.isNotEmpty) out.add((num(h, 'см'), 'см'));
  final bd = characterBirthday(n);
  if (bd != null) {
    final (m, d) = bd;
    out.add(('$d ${_monthsShort[m - 1]}', zodiacSign(m, d)));
  }
  final w = n.profileValue('Вес');
  if (w.isNotEmpty) out.add((num(w, 'кг'), 'кг'));
  final blood = n.profileValue('Группа крови');
  if (blood.isNotEmpty) out.add((blood, 'кровь'));
  return out.take(4).toList();
}

/// One part of a title for "Появления".
typedef Appearance = ({Node title, TitlePart part, String key, bool on});

/// Parts of [titles] and whether the character is in each: marked by hand,
/// or else it stood out in one of the part's episodes.
List<Appearance> appearancesOf(Node ch, List<Node> titles) {
  final set = ch.appears;
  final out = <Appearance>[];
  for (final t in titles) {
    final eps = {
      for (final e in t.episodeMarks.entries)
        if (e.value.people.contains(ch.id)) e.key,
    };
    for (final r in t.partRanges) {
      final key = '${t.id}:${r.part.id}';
      final auto = eps.any((i) => i >= r.from && i <= r.to);
      final on = set.contains(key) || (auto && !set.contains('!$key'));
      out.add((title: t, part: r.part, key: key, on: on));
    }
  }
  return out;
}

/// Says the character is (or is not) in a part, even against the episodes.
void toggleAppearance(Node ch, Appearance a) {
  final set = ch.appears
    ..remove(a.key)
    ..remove('!${a.key}');
  set.add(a.on ? '!${a.key}' : a.key);
  ch.appears = set;
}

/// Genres where techniques and power forms make sense.
const _powerGenres = {
  'экшен',
  'фэнтези',
  'сёнэн',
  'сенэн',
  'боевые искусства',
  'супер сила',
  'суперсила',
  'меха',
  'сверхъестественное',
  'магия',
  'военное',
  'самураи',
  'вампиры',
  'демоны',
  'исекай',
  'приключения',
  'фантастика',
  'космос',
  'ужасы',
  'action',
  'fantasy',
  'shounen',
  'super power',
  'martial arts',
  'mecha',
  'supernatural',
};

/// Whether «Техники» and «Формы и уровень силы» are shown for [ch]: set by
/// hand, or there is something in them already, or the title is about
/// fights (by its genres). Everyday titles (Кагуя) don't show them.
bool showsPowers(
  Node ch, {
  required Node? source,
  required bool hasTechniques,
}) {
  final own = ch.data['powers'];
  if (own is bool) return own;
  if (hasTechniques || ch.forms.isNotEmpty) return true;
  final genres = [
    for (final g in (source?.data['genres'] as List?) ?? const [])
      '$g'.toLowerCase(),
  ];
  if (source == null || genres.isEmpty) return true;
  return genres.any(_powerGenres.contains);
}
