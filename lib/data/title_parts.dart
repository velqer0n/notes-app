import 'episodes.dart';
import 'models.dart';
import 'templates.dart';

const partKinds = ['Сезон', 'Фильм', 'OVA / спешл', 'Эпилог', 'Том', 'Другое'];

/// Kinds that are extras unless set otherwise.
const extraKinds = {'OVA / спешл', 'Другое'};

/// One part of a title: a season, a film, an epilogue… with its own
/// episodes, year and rating. Episodes of all parts are numbered one after
/// another inside the title (1 сезон 1–12, 2 сезон 13–24…).
class TitlePart {
  final String id;
  String name;
  String kind;
  int count;
  String year;
  int rating;
  String note;

  /// Where the part came from (Shikimori "a12345"), to update it later.
  String src;

  /// Its own poster: an image attachment of the title.
  String poster;

  /// Days it was watched again on its own (yyyy-MM-dd, '' = don't remember).
  List<String> rewatches;

  /// The season this part belongs to ("Тысячелетняя кровавая война"):
  /// parts in a row with the same name are one season split in cours.
  String season;

  /// Announced, not out yet: no episodes counted, nothing to mark.
  bool soon;

  /// The number of episodes was set by hand: Shikimori does not change it.
  bool ownCount;

  /// Its season's own number (0 = counted): "2 сезон" when the first one
  /// is not in the note. Seasons after it go on from there.
  int seasonNo;

  /// Not going to watch it (a recap…): its episodes count as done, without
  /// a day in the diary; shown dimmed as "пропущу".
  bool skip;

  /// The day it comes out, when known (yyyy-MM-dd): «Сегодня выходит».
  /// Only the month known: yyyy-MM.
  String out;

  /// What it is about (Shikimori's description of this season or film).
  String about;

  /// «Доп — можно потом» set by hand (null: by its kind, OVA and specials
  /// are extras). An extra left unwatched does not keep the title from
  /// being «Просмотрено».
  bool? extraSet;

  /// Minutes an episode (a film: the whole film); from Shikimori unless
  /// set by hand ([ownMinutes]), then a refresh keeps it.
  int minutes;
  bool ownMinutes;

  /// Taken off by the user: «Обновить всю библиотеку» does not bring the
  /// poster or the description back (a fill of this very title does).
  bool noPoster;
  bool noAbout;
  TitlePart({
    String? id,
    this.name = '',
    this.kind = 'Сезон',
    this.count = 0,
    this.year = '',
    this.rating = 0,
    this.note = '',
    this.src = '',
    this.poster = '',
    List<String>? rewatches,
    this.season = '',
    this.soon = false,
    this.ownCount = false,
    this.seasonNo = 0,
    this.skip = false,
    this.out = '',
    this.about = '',
    this.extraSet,
    this.minutes = 0,
    this.ownMinutes = false,
    this.noPoster = false,
    this.noAbout = false,
  }) : id = id ?? newId(),
       rewatches = rewatches ?? [];

  Map<String, dynamic> toJson() => {
    'id': id,
    'n': name,
    'k': kind,
    if (count > 0) 'c': count,
    if (year.isNotEmpty) 'y': year,
    if (rating > 0) 'r': rating,
    if (note.isNotEmpty) 't': note,
    if (src.isNotEmpty) 's': src,
    if (poster.isNotEmpty) 'p': poster,
    if (rewatches.isNotEmpty) 'v': rewatches,
    if (season.isNotEmpty) 'g': season,
    if (soon) 'a': true,
    if (ownCount) 'o': true,
    if (seasonNo > 0) 'sn': seasonNo,
    if (skip) 'sk': true,
    if (out.isNotEmpty) 'od': out,
    if (about.isNotEmpty) 'ab': about,
    if (extraSet != null) 'x': extraSet,
    if (minutes > 0) 'm': minutes,
    if (ownMinutes) 'mo': true,
    if (noPoster && poster.isEmpty) 'np': true,
    if (noAbout && about.isEmpty) 'na': true,
  };

  factory TitlePart.fromJson(Map j) => TitlePart(
    id: j['id'] as String?,
    name: '${j['n'] ?? ''}',
    kind: '${j['k'] ?? 'Сезон'}',
    count: (j['c'] as num?)?.toInt() ?? 0,
    year: '${j['y'] ?? ''}',
    rating: (j['r'] as num?)?.toInt() ?? 0,
    note: '${j['t'] ?? ''}',
    src: '${j['s'] ?? ''}',
    poster: '${j['p'] ?? ''}',
    seasonNo: (j['sn'] as num?)?.toInt() ?? 0,
    rewatches: [for (final d in (j['v'] as List?) ?? const []) '$d'],
    season: '${j['g'] ?? ''}',
    soon: j['a'] == true,
    ownCount: j['o'] == true,
    skip: j['sk'] == true,
    out: '${j['od'] ?? ''}',
    about: '${j['ab'] ?? ''}',
    extraSet: j['x'] is bool ? j['x'] as bool : null,
    minutes: (j['m'] as num?)?.toInt() ?? 0,
    ownMinutes: j['mo'] == true,
    noPoster: j['np'] == true,
    noAbout: j['na'] == true,
  );

  /// When an announced part comes out, as far as known: «14 января 2027»,
  /// «в марте 2027», «в 2027»; empty when nothing is known.
  String get expected {
    const months = [
      'января',
      'февраля',
      'марта',
      'апреля',
      'мая',
      'июня',
      'июля',
      'августа',
      'сентября',
      'октября',
      'ноября',
      'декабря',
    ];
    const inMonths = [
      'январе',
      'феврале',
      'марте',
      'апреле',
      'мае',
      'июне',
      'июле',
      'августе',
      'сентябре',
      'октябре',
      'ноябре',
      'декабре',
    ];
    final m = RegExp(r'^(\d{4})-(\d\d)(?:-(\d\d))?$').firstMatch(out);
    if (m != null) {
      final mon = int.parse(m.group(2)!);
      if (mon >= 1 && mon <= 12) {
        return m.group(3) == null
            ? 'в ${inMonths[mon - 1]} ${m.group(1)}'
            : '${int.parse(m.group(3)!)} ${months[mon - 1]} ${m.group(1)}';
      }
    }
    return year.isNotEmpty ? 'в $year' : '';
  }

  /// A side story (OVA, special…) rather than the main one.
  bool get extra => extraSet ?? extraKinds.contains(kind);

  /// Episodes it adds to the title (an announced part adds none).
  int get aired => soon ? 0 : count;

  /// Not out yet: announced, or no episodes and a year still ahead.
  bool ahead(DateTime now) =>
      soon || (count == 0 && (int.tryParse(year) ?? 0) > now.year);
}

/// A part with where its episodes are in the title: [from]..[to].
typedef PartRange = ({TitlePart part, int from, int to});

extension TitleParts on Node {
  List<TitlePart> get titleParts => [
    for (final e in (data['tparts'] as List?) ?? const [])
      if (e is Map) TitlePart.fromJson(e),
  ];

  /// Saves the parts; the title's episode total follows their sum, and
  /// "Сезоны" become how many parts there are / are watched.
  set titleParts(List<TitlePart> v) {
    if (v.isEmpty) {
      data.remove('tparts');
      return;
    }
    data['tparts'] = [for (final p in v) p.toJson()];
    final sum = v.fold(0, (a, p) => a + p.aired);
    if (sum > 0) setProgressTotal(this, sum);
  }

  bool get hasParts =>
      data['tparts'] is List && (data['tparts'] as List).isNotEmpty;

  List<PartRange> get partRanges {
    final out = <PartRange>[];
    var at = 1;
    for (final p in titleParts) {
      out.add((part: p, from: at, to: at + p.aired - 1));
      at += p.aired;
    }
    return out;
  }
}

/// The part episode [i] belongs to, and the number it is shown by.
(PartRange, int)? partOf(Node t, int i) {
  for (final r in t.partRanges) {
    if (i >= r.from && i <= r.to) return (r, i - r.from + firstNumber(t, r));
  }
  return null;
}

/// Kinds whose chapters are numbered through all the volumes.
const _numberedThrough = {'Манга', 'Манхва', 'Маньхуа', 'Фанфик'};

/// What the first episode of a part is called by. Seasons begin with 1 each;
/// chapters of a manga go on; a part named «51–86» says it itself.
int firstNumber(Node t, PartRange r) {
  final said = RegExp(r'^(\d+)\s*[-–—]\s*(\d+)$')
      .firstMatch(r.part.name.trim());
  if (said != null) {
    final a = int.parse(said[1]!), b = int.parse(said[2]!);
    if (b - a == r.to - r.from) return a;
  }
  if (!_numberedThrough.contains(t.str('kind')) || r.part.extra) return 1;
  var before = 0;
  for (final p in t.titleParts) {
    if (p.id == r.part.id) break;
    if (!p.extra) before += p.aired;
  }
  return before + 1;
}

/// How far a part is watched.
/// Episodes marked on their own count too; skipped ones are left out of
/// the total unless watched.
({int done, int total}) partProgress(Node t, PartRange r) {
  final skipped = skippedEpisodes(t);
  final upTo = progressOf(t).done;
  final marks = t.episodeMarks;
  var done = 0, total = 0;
  for (var i = r.from; i <= r.to; i++) {
    final w = i <= upTo || (marks[i]?.seen ?? false);
    if (w) done++;
    if (w || !skipped.contains(i)) total++;
  }
  return (done: done, total: total);
}

/// Average of a part's rated episodes (0 = none rated).
double partEpisodeAvg(Node t, PartRange r) {
  var sum = 0, n = 0;
  for (final e in t.episodeMarks.entries) {
    if (e.key < r.from || e.key > r.to || e.value.rating == 0) continue;
    sum += e.value.rating;
    n++;
  }
  return n == 0 ? 0 : sum / n;
}

/// A part's score: own rating, else the average of its episodes.
double partScore(Node t, PartRange r) =>
    r.part.rating > 0 ? r.part.rating.toDouble() : partEpisodeAvg(t, r);

/// Average over the parts that have a score.
double partsAverage(Node t) {
  final s = [
    for (final r in t.partRanges)
      if (partScore(t, r) > 0) partScore(t, r),
  ];
  return s.isEmpty ? 0 : s.reduce((a, b) => a + b) / s.length;
}

/// "Сезоны" of a title with parts: watched in full / all.
({int done, int total}) partsWatched(Node t) {
  final rs = t.partRanges;
  return (
    done: rs.where((r) {
      final p = partProgress(t, r);
      return p.total > 0 && p.done >= p.total;
    }).length,
    total: rs.length,
  );
}

/// Parts in a row with the same [TitlePart.season]: one season in cours.
/// Each run is (first index, last index); single parts are runs of one.
List<(int, int)> seasonRuns(List<TitlePart> parts) {
  final out = <(int, int)>[];
  for (var i = 0; i < parts.length; i++) {
    final g = parts[i].season;
    var j = i;
    while (g.isNotEmpty && j + 1 < parts.length && parts[j + 1].season == g) {
      j++;
    }
    out.add((i, j));
    i = j;
  }
  return out;
}

/// The season number of [p] ("2" in "2 сезон"): a season split in parts
/// counts once.
int seasonNumber(List<TitlePart> parts, TitlePart p) {
  var n = 0;
  for (final (a, b) in seasonRuns(parts)) {
    final first = parts[a];
    if (first.kind == 'Сезон' || first.season.isNotEmpty) {
      n++;
      for (var i = a; i <= b; i++) {
        if (parts[i].seasonNo > 0) {
          n = parts[i].seasonNo;
          break;
        }
      }
    }
    for (var i = a; i <= b; i++) {
      if (parts[i].id == p.id) return n;
    }
  }
  return n;
}

/// Kinds of titles that are read, not watched.
const readKinds = {'Манга', 'Манхва', 'Ранобэ', 'Книга', 'Фанфик'};

/// What a work of this kind is made as: works of one name but of different
/// make are different works. Null = the kind is not said.
String? mediumOf(String kind) => switch (kind) {
  '' => null,
  'Манга' || 'Манхва' => 'comic',
  'Ранобэ' || 'Книга' || 'Фанфик' => 'text',
  'Игра' => 'game',
  'Сериал' || 'Дорама' => 'series',
  // A film may well be of that anime.
  _ => 'anime',
};

bool isRead(Node t) => readKinds.contains(t.str('kind'));

/// Words for watching or reading [t]: "просмотрено" / "прочитано"…
typedef WatchWords = ({
  String done,
  String did,
  String didNot,
  String when,
  String again,
  String season,
});

WatchWords watchWords(Node t) => isRead(t)
    ? (
        done: 'прочитано',
        did: 'Прочитал',
        didNot: 'Не читал',
        when: 'Когда читал',
        again: 'Перечитал',
        season: 'том',
      )
    : (
        done: 'просмотрено',
        did: 'Посмотрел',
        didNot: 'Не смотрел',
        when: 'Когда смотрел',
        again: 'Пересмотрел',
        season: 'сезон',
      );

/// "2 сезон · Тысячелетняя кровавая война" for a season in parts.
String seasonTitle(List<TitlePart> parts, TitlePart p, {Node? title}) =>
    '${seasonNumber(parts, p)} ${title == null ? 'сезон' : watchWords(title).season} · ${p.season}';

/// Name shown for a part: own, else "2 сезон" / "Фильм"; inside a season
/// in parts — "Часть 2".
String partLabel(Node t, TitlePart p) {
  if (p.name.trim().isNotEmpty) return p.name.trim();
  final parts = t.titleParts;
  if (p.season.isNotEmpty) {
    final run = seasonRuns(parts).firstWhere(
      (r) => [for (var i = r.$1; i <= r.$2; i++) parts[i].id].contains(p.id),
    );
    if (run.$2 > run.$1) {
      return 'Часть ${parts.indexWhere((x) => x.id == p.id) - run.$1 + 1}';
    }
  }
  final same = parts.where((x) => x.kind == p.kind).toList();
  final n = same.indexWhere((x) => x.id == p.id) + 1;
  return switch (p.kind) {
    'Сезон' => '${seasonNumber(parts, p)} ${watchWords(t).season}',
    'Том' => '$n том',
    _ => same.length > 1 ? '${p.kind} $n' : p.kind,
  };
}

/// "1 сезон, серии 3–5" for a diary line, or null across parts.
String? partSpan(Node t, int from, int to) {
  final a = partOf(t, from);
  final b = partOf(t, to);
  if (a == null || b == null) return null;
  if (a.$1.part.id != b.$1.part.id) {
    // Across parts: "OVA · 3 сезон, 1–13".
    return [
      for (final r in t.partRanges)
        if (r.to >= r.from && r.to >= from && r.from <= to)
          () {
            final first = firstNumber(t, r);
            final x = (from > r.from ? from : r.from) - r.from + first;
            final y = (to < r.to ? to : r.to) - r.from + first;
            final name = partLabel(t, r.part);
            final whole = from <= r.from && to >= r.to;
            if (whole && r.from == r.to) return name;
            return x == y ? '$name, $x' : '$name, $x–$y';
          }(),
    ].join(' · ');
  }
  final name = partLabel(t, a.$1.part);
  return a.$2 == b.$2 ? '$name, ${a.$2}' : '$name, ${a.$2}–${b.$2}';
}

/// Changes the parts of [t] keeping every episode's marks and the watched
/// position with their part: removing "2 сезон" or moving "Фильм" up moves
/// the marks along instead of leaving them under other episodes.
void applyParts(Node t, List<TitlePart> next) {
  final before = {for (final r in t.partRanges) r.part.id: r};
  final marks = t.episodeMarks;
  final done = progressOf(t).done;
  final status = t.data['status'];
  t.titleParts = next;
  if (before.isEmpty) return;
  // Fewer episodes than «watched up to» looked like all watched: a dropped
  // title became a finished one. What is left is counted below.
  final guessed = t.data['status'] != status;
  if (status == null) {
    t.data.remove('status');
  } else {
    t.data['status'] = status;
  }
  final after = {for (final r in t.partRanges) r.part.id: r};
  final moved = <int, EpisodeMark>{};
  for (final e in marks.entries) {
    final at = _where(before, e.key);
    if (at == null) {
      moved[e.key] = e.value; // beyond all parts: stays
      continue;
    }
    final r = after[at.$1];
    if (r == null || at.$2 > r.to - r.from + 1) continue;
    moved[r.from + at.$2 - 1] = e.value;
  }
  t.data.remove('eps');
  for (final e in moved.entries) {
    t.setEpisode(e.key, e.value);
  }
  int? map(int i) {
    final at = _where(before, i);
    if (at == null) return i;
    final r = after[at.$1];
    if (r == null || at.$2 > r.to - r.from + 1) return null;
    return r.from + at.$2 - 1;
  }

  // «Watched up to N» goes with its episodes: a part put in among the
  // watched ones (an OVA between seasons) is not watched by that.
  if (done > 0) {
    final seen = {for (var i = 1; i <= done; i++) ?map(i)};
    var to = 0;
    while (seen.contains(to + 1)) {
      to++;
    }
    for (final j in seen) {
      if (j > to) {
        final m = t.episode(j);
        if (!m.seen) {
          m.seen = true;
          t.setEpisode(j, m);
        }
      }
    }
    if (to <= 0) {
      t.data.remove('progress');
    } else {
      t.data['progress'] = to;
    }
  }
  // The diary keeps its days on the same episodes.
  final diary = t.diary;
  if (diary.isNotEmpty) {
    final out = <DiaryEntry>[];
    for (final e in diary) {
      int? a;
      int? b;
      for (var i = e.from; i <= e.to; i++) {
        final j = map(i);
        if (j != null && b != null && j == b + 1) {
          b = j;
          continue;
        }
        if (a != null) out.add(DiaryEntry(e.day, a, b!, view: e.view));
        a = j;
        b = j;
      }
      if (a != null) out.add(DiaryEntry(e.day, a, b!, view: e.view));
    }
    t.diary = out;
  }
  if (guessed) settleExtras(t);
}

(String, int)? _where(Map<String, PartRange> ranges, int i) {
  for (final r in ranges.values) {
    if (i >= r.from && i <= r.to) return (r.part.id, i - r.from + 1);
  }
  return null;
}

/// A new episode of an ongoing came out: one more in the last part (or
/// in the total when there are no parts).
void addAiredEpisode(Node t) {
  final parts = t.titleParts;
  if (parts.isEmpty) {
    setProgressTotal(t, progressOf(t).total + 1);
    return;
  }
  parts.last.count += 1;
  t.titleParts = parts;
}

/// A recap or an OVA that came out between two cours of one season does not
/// split it: such parts move right after the season's last cour.
List<TitlePart> seasonsTogether(List<TitlePart> parts) {
  final out = [...parts];
  for (final name in {for (final p in parts) p.season}) {
    if (name.isEmpty) continue;
    final idx = [
      for (final (i, p) in out.indexed)
        if (p.season == name) i,
    ];
    final first = idx.first, last = idx.last;
    if (last - first + 1 == idx.length) continue;
    final inside = out.sublist(first, last + 1);
    final members = [
      for (final p in inside)
        if (p.season == name) p,
    ];
    final others = [
      for (final p in inside)
        if (p.season != name) p,
    ];
    out.replaceRange(first, last + 1, [...members, ...others]);
  }
  return out;
}

/// Episodes with the highest and the lowest rating — all of them, not
/// one of each: (rating, episodes).
({(int, List<int>)? best, (int, List<int>)? worst}) ratingExtremes(Node t) {
  final byRating = <int, List<int>>{};
  for (final e in t.episodeMarks.entries) {
    if (e.value.rating > 0) {
      byRating.putIfAbsent(e.value.rating, () => []).add(e.key);
    }
  }
  if (byRating.isEmpty) return (best: null, worst: null);
  final keys = byRating.keys.toList()..sort();
  for (final l in byRating.values) {
    l.sort();
  }
  final hi = keys.last, lo = keys.first;
  return (
    best: (hi, byRating[hi]!),
    worst: lo == hi ? null : (lo, byRating[lo]!),
  );
}

/// "Часть 1 — 1–4, 8, 11 · Прощание — 1"; one episode: "Часть 1, 6-я
/// серия". More than [limit] numbers: "… и ещё N".
String episodesText(Node t, List<int> eps, {int limit = 8}) {
  if (eps.isEmpty) return '';
  if (eps.length == 1) {
    final at = partOf(t, eps.first);
    final w = isRead(t) ? 'глава' : 'серия';
    if (at == null) return '${eps.first}-я $w';
    return '${partLabel(t, at.$1.part)}, ${at.$2}-я $w';
  }
  final shown = eps.take(limit).toList();
  // By part, in order; runs as "1–4".
  final groups = <String, List<int>>{};
  for (final i in shown) {
    final at = partOf(t, i);
    groups
        .putIfAbsent(at == null ? '' : partLabel(t, at.$1.part), () => [])
        .add(at?.$2 ?? i);
  }
  String runs(List<int> l) {
    final out = <String>[];
    var a = l.first, b = l.first;
    for (final x in l.skip(1)) {
      if (x == b + 1) {
        b = x;
      } else {
        out.add(a == b ? '$a' : '$a–$b');
        a = b = x;
      }
    }
    out.add(a == b ? '$a' : '$a–$b');
    return out.join(', ');
  }

  final text = [
    for (final e in groups.entries)
      e.key.isEmpty ? runs(e.value) : '${e.key} — ${runs(e.value)}',
  ].join(' · ');
  final more = eps.length - shown.length;
  return more > 0 ? '$text и ещё $more' : text;
}

/// Links of parts taken out by hand: the library update does not bring
/// them back.
const partsGoneKey = 'partsGone';

Set<String> partsGone(Node t) => {
  if (t.data[partsGoneKey] case final List l)
    for (final x in l) '$x',
};

/// The parts with these links are wanted again.
void keepParts(Node t, Set<String> links) {
  final left = partsGone(t).difference(links);
  if (left.isEmpty) {
    t.data.remove(partsGoneKey);
  } else {
    t.data[partsGoneKey] = [...left];
  }
}

/// Takes the parts [ids] out of [t] with their marks and diary days.
void removeParts(Node t, Set<String> ids) {
  final parts = t.titleParts;
  final gone = {
    ...partsGone(t),
    for (final p in parts)
      if (ids.contains(p.id) && p.src.isNotEmpty) p.src,
  };
  if (gone.isNotEmpty) t.data[partsGoneKey] = [...gone];
  applyParts(t, [
    for (final p in parts)
      if (!ids.contains(p.id)) p,
  ]);
  // The number of episodes was the parts' own.
  if (!t.hasParts) t.data.remove('count');
  // Only what was watched is left: it is finished now.
  settleExtras(t);
}

/// Parts set to "Пропущу" are done; those set back are not: their marks
/// follow. [before] is how the parts were (by id).
void syncSkipped(Node t, List<TitlePart> before) {
  // Skipped parts are just not counted (see skippedEpisodes): only the
  // status may change — all the rest seen → finished.
  final was = {for (final p in before) p.id: (p.skip, p.extra)};
  if (t.titleParts.any(
    (p) => (p.skip, p.extra) != (was[p.id] ?? (false, false)),
  )) {
    refreshDone(t);
  }
}

/// Before extras (OVA, specials) were optional, an unwatched one kept a
/// title «В процессе» (or «Жду» for an announced one). Once per note.
bool settleExtras(Node t) {
  // Every open, not once: «Смотрю» with all the main story watched (only
  // допы left) is «Завершено», however it came about.
  if (t.data['tparts'] is! List) return false;
  final status = t.data['status'];
  if ((status != 'В процессе' && status != 'Жду') || !allDone(t)) {
    return false;
  }
  refreshDone(t);
  return t.data['status'] != status;
}

/// Parts nothing was ever done with: not watched this time or before, no
/// score, note or mark. Those announced are not among them.
List<TitlePart> untouchedParts(Node t) {
  if (t.data['tparts'] is! List) return const [];
  final marks = t.episodeMarks.keys.toList();
  final diary = t.diary;
  bool within(int i, int from, int to) => i >= from && i <= to;
  return [
    for (final r in t.partRanges)
      if (!r.part.soon &&
          r.part.rating == 0 &&
          r.part.note.trim().isEmpty &&
          r.part.rewatches.isEmpty &&
          watchedIn(t, r.from, r.to) == 0 &&
          !marks.any((i) => within(i, r.from, r.to)) &&
          !diary.any((e) => e.from <= r.to && e.to >= r.from))
        r.part,
  ];
}

/// Допы by parts, as the parts list counts them: (watched parts, parts,
/// episodes still to watch).
({int done, int total, int left}) extraParts(Node t) {
  var done = 0, total = 0, left = 0;
  if (extraEpisodes(t).isEmpty) return (done: 0, total: 0, left: 0);
  for (final r in t.partRanges) {
    final p = r.part;
    if (!p.extra || p.skip || r.to < r.from) continue;
    total++;
    final seen = watchedIn(t, r.from, r.to);
    if (seen >= r.to - r.from + 1) done++;
    left += r.to - r.from + 1 - seen;
  }
  return (done: done, total: total, left: left);
}

/// Parts skipped before «не смотрю» was its own thing were marked watched
/// with no day: they are not watched. Once per note.
bool unwatchOldSkips(Node t) {
  if (t.data['skip2'] == true || t.data['tparts'] is! List) return false;
  var changed = false;
  for (final r in t.partRanges) {
    if (!r.part.skip || r.to < r.from) continue;
    final days = watchSpanOf(t, r.from, r.to);
    if (days == null && watchedIn(t, r.from, r.to) == r.to - r.from + 1) {
      unmarkWatched(t, r.from, r.to);
      changed = true;
    }
  }
  t.data['skip2'] = true;
  if (changed) refreshDone(t);
  return changed;
}

/// «Хватит»: the parts of the main story not watched to the end — after
/// them the title is over for you (SAO after two seasons).
List<TitlePart> partsToStop(Node t) {
  if (t.data['tparts'] is! List) return const [];
  // Only between parts (SAO after season 2): in the middle of a season it
  // is «Брошено», not «finished here».
  final next = nextEpisode(t);
  final at = partOf(t, next);
  if (at == null || at.$2 != 1) return const [];
  final out = <TitlePart>[];
  for (final r in t.partRanges) {
    final p = r.part;
    if (p.skip || p.extra || r.to < r.from) continue;
    if (watchedIn(t, r.from, r.to) < r.to - r.from + 1) out.add(p);
  }
  return out;
}

/// Stops here: [partsToStop] become «не смотрю», the title «Завершено»,
/// and it says how far you went. [unfinish] takes it back.
void finishHere(Node t) {
  final stop = {for (final p in partsToStop(t)) p.id};
  if (stop.isEmpty) return;
  final parts = t.titleParts;
  var last = '';
  for (final r in t.partRanges) {
    if (r.part.extra || r.part.skip || r.to < r.from) continue;
    final seen = watchedIn(t, r.from, r.to);
    if (seen == 0) continue;
    final all = r.to - r.from + 1;
    last = partLabel(t, r.part) + (seen < all ? ' ($seen из $all)' : '');
  }
  for (final p in parts) {
    if (stop.contains(p.id)) p.skip = true;
  }
  t.titleParts = parts;
  t.data['stoppedAt'] = last;
  t.data['stoppedParts'] = stop.toList();
  refreshDone(t);
}

/// Back to watching after [finishHere].
void unfinish(Node t) {
  final ids = {
    ...((t.data['stoppedParts'] as List?) ?? const []).map((e) => '$e'),
  };
  final parts = t.titleParts;
  for (final p in parts) {
    if (ids.contains(p.id)) p.skip = false;
  }
  t.titleParts = parts;
  t.data.remove('stoppedAt');
  t.data.remove('stoppedParts');
  refreshDone(t);
  if (t.str('status') == 'Завершено') t.data['status'] = 'В процессе';
}

/// Where you stopped, for a list line: «на 2 сезон, 5» for a dropped or
/// paused title, «до 2 сезон» after «Хватит — закончить здесь».
String? stoppedWhere(Node t) {
  if (t.data['stoppedAt'] case final String at when at.isNotEmpty) {
    return 'до: $at';
  }
  final status = t.str('status');
  if (status != 'Брошено' && status != 'Отложено') return null;
  if (watchedTotal(t) == 0) return null;
  final last = nextEpisode(t) - 1;
  if (last <= 0) return null;
  final at = partOf(t, last);
  if (at == null) return 'на $last';
  return 'на ${partLabel(t, at.$1.part)}, ${at.$2}';
}

/// Folder names people give their status lists.
const statusFolderNames = {
  'Брошено': [
    'забросил',
    'заброшено',
    'заброшенное',
    'брошено',
    'брошенное',
    'дропнул',
    'дроп',
  ],
  'Завершено': [
    'смотрел',
    'посмотрел',
    'просмотрено',
    'просмотренное',
    'завершено',
    'прочитано',
    'прочитал',
    'читал',
    'пройдено',
    'прошёл',
  ],
  'В процессе': ['смотрю', 'читаю', 'играю', 'в процессе'],
  'Хочу': ['хочу', 'хочу посмотреть', 'в планах', 'планы', 'запланировано'],
  'Отложено': ['отложено', 'отложил', 'на паузе'],
  'Может быть': ['может быть', 'может посмотрю'],
  'Жду': ['жду', 'жду продолжения'],
};

String _norm(String s) => s.trim().toLowerCase().replaceAll('ё', 'е');

/// The status a folder is named after, if any («Забросил» → Брошено).
String? statusOfFolderName(String name) {
  final n = _norm(name);
  for (final e in statusFolderNames.entries) {
    if (e.value.any((v) => _norm(v) == n)) return e.key;
  }
  return null;
}
