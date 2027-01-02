import 'models.dart';
import 'templates.dart';
import 'title_parts.dart';

/// Quick feelings for an episode.
const episodeEmotions = ['😂', '😭', '😍', '🥰', '😱', '😡', '🔥', '🤯', '😴'];

/// One episode / chapter: own rating, filler, a note, and a little diary:
/// feelings, what happened, the best moment, a quote, photos and who stood
/// out.
class EpisodeMark {
  int rating; // 0 = not rated, 1–10
  bool filler;
  String note;
  List<String> emotions;
  String events;
  String best;
  String quote;
  List<String> photos; // attachment ids of the title
  List<String> people; // note ids (characters)

  /// Watched out of order (after a gap). Episodes up to "progress" are
  /// watched anyway; this marks ones further on.
  bool seen;

  /// "Не смотрю": not going to watch it (a filler…). Not watched, not
  /// counted in what is left, does not hold the title from "Завершено".
  bool skip;

  /// Own length in minutes (a long finale); 0 = as its part says.
  int minutes;
  EpisodeMark({
    this.rating = 0,
    this.filler = false,
    this.note = '',
    List<String>? emotions,
    this.events = '',
    this.best = '',
    this.quote = '',
    List<String>? photos,
    List<String>? people,
    this.seen = false,
    this.skip = false,
    this.minutes = 0,
  }) : emotions = emotions ?? [],
       photos = photos ?? [],
       people = people ?? [];

  bool get isEmpty =>
      rating == 0 &&
      !filler &&
      note.isEmpty &&
      emotions.isEmpty &&
      events.isEmpty &&
      best.isEmpty &&
      quote.isEmpty &&
      photos.isEmpty &&
      people.isEmpty &&
      !seen &&
      !skip &&
      minutes == 0;

  /// Has more than a rating: worth a dot on the grid.
  bool get hasStory =>
      note.isNotEmpty ||
      events.isNotEmpty ||
      best.isNotEmpty ||
      quote.isNotEmpty ||
      photos.isNotEmpty ||
      people.isNotEmpty;

  Map<String, dynamic> toJson() => {
    if (rating > 0) 'r': rating,
    if (filler) 'f': true,
    if (note.isNotEmpty) 'n': note,
    if (emotions.isNotEmpty) 'e': emotions,
    if (events.isNotEmpty) 'v': events,
    if (best.isNotEmpty) 'b': best,
    if (quote.isNotEmpty) 'q': quote,
    if (photos.isNotEmpty) 'p': photos,
    if (people.isNotEmpty) 'c': people,
    if (seen) 'w': true,
    if (skip) 'x': true,
    if (minutes > 0) 'm': minutes,
  };

  static List<String> _list(Object? v) => [
    for (final x in (v as List?) ?? const []) '$x',
  ];

  factory EpisodeMark.fromJson(Map j) => EpisodeMark(
    rating: (j['r'] as num?)?.toInt() ?? 0,
    filler: j['f'] == true,
    note: (j['n'] as String?) ?? '',
    emotions: _list(j['e']),
    events: (j['v'] as String?) ?? '',
    best: (j['b'] as String?) ?? '',
    quote: (j['q'] as String?) ?? '',
    photos: _list(j['p']),
    people: _list(j['c']),
    seen: j['w'] == true,
    skip: j['x'] == true,
    minutes: (j['m'] as num?)?.toInt() ?? 0,
  );
}

/// "11 декабря — серии 13–15": what was watched / read on one day.
class DiaryEntry {
  final String day; // yyyy-MM-dd
  final int from;
  final int to;

  /// Which time through the title: 1 = first watch, 2 = first rewatch…
  final int view;
  const DiaryEntry(this.day, this.from, this.to, {this.view = 1});

  int get count => to - from + 1;

  DiaryEntry withDay(String d) => DiaryEntry(d, from, to, view: view);

  Map<String, dynamic> toJson() => {
    'd': day,
    'a': from,
    'b': to,
    if (view > 1) 'v': view,
  };

  factory DiaryEntry.fromJson(Map j) => DiaryEntry(
    (j['d'] as String?) ?? '',
    (j['a'] as num?)?.toInt() ?? 0,
    (j['b'] as num?)?.toInt() ?? 0,
    view: (j['v'] as num?)?.toInt() ?? 1,
  );
}

/// One finished (or abandoned) time through a title, kept when it is
/// watched again: when, how it was rated then, how far it went.
class Viewing {
  String from; // yyyy-MM-dd or '' (don't remember)
  String to;
  int rating;
  int count;
  String note;
  Viewing({
    this.from = '',
    this.to = '',
    this.rating = 0,
    this.count = 0,
    this.note = '',
  });

  Map<String, dynamic> toJson() => {
    if (from.isNotEmpty) 'a': from,
    if (to.isNotEmpty) 'b': to,
    if (rating > 0) 'r': rating,
    if (count > 0) 'c': count,
    if (note.isNotEmpty) 't': note,
  };

  factory Viewing.fromJson(Map j) => Viewing(
    from: '${j['a'] ?? ''}',
    to: '${j['b'] ?? ''}',
    rating: (j['r'] as num?)?.toInt() ?? 0,
    count: (j['c'] as num?)?.toInt() ?? 0,
    note: '${j['t'] ?? ''}',
  );
}

String dayKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// For tests.
DateTime Function() episodeClock = DateTime.now;

extension Episodes on Node {
  /// Kinds that have episodes / chapters worth a grid.
  bool get hasEpisodes =>
      template?.id == 'title' &&
      str('kind') != 'Игра' &&
      (data['tparts'] is List ||
          !const ['Фильм', 'Мультфильм'].contains(str('kind')));

  Map<int, EpisodeMark> get episodeMarks {
    final raw = data['eps'];
    if (raw is! Map) return {};
    return {
      for (final e in raw.entries)
        if (int.tryParse('${e.key}') != null && e.value is Map)
          int.parse('${e.key}'): EpisodeMark.fromJson(e.value as Map),
    };
  }

  EpisodeMark episode(int n) => episodeMarks[n] ?? EpisodeMark();

  void setEpisode(int n, EpisodeMark m) {
    final all = (data['eps'] is Map)
        ? Map<String, dynamic>.from(data['eps'] as Map)
        : <String, dynamic>{};
    if (m.isEmpty) {
      all.remove('$n');
    } else {
      all['$n'] = m.toJson();
    }
    if (all.isEmpty) {
      data.remove('eps');
    } else {
      data['eps'] = all;
    }
  }

  List<DiaryEntry> get diary => [
    for (final e in (data['diary'] as List?) ?? const [])
      if (e is Map) DiaryEntry.fromJson(e),
  ];

  set diary(List<DiaryEntry> v) {
    if (v.isEmpty) {
      data.remove('diary');
    } else {
      data['diary'] = [for (final e in v) e.toJson()];
    }
  }

  /// Earlier times through the title, oldest first.
  List<Viewing> get pastViews => [
    for (final e in (data['views'] as List?) ?? const [])
      if (e is Map) Viewing.fromJson(e),
  ];

  set pastViews(List<Viewing> v) {
    if (v.isEmpty) {
      data.remove('views');
    } else {
      data['views'] = [for (final e in v) e.toJson()];
    }
  }

  /// The current time through: 1 the first watch, 2 the first rewatch…
  int get viewNo => pastViews.length + 1;

  /// How many times it was watched through (or is being watched).
  int get timesWatched => pastViews.length + (watchedTotal(this) > 0 ? 1 : 0);
}

/// Day of the current time through: first and last diary days.
(String, String)? currentSpan(Node n) {
  final days = [
    for (final e in n.diary)
      if (e.view == n.viewNo && e.day.isNotEmpty) e.day,
  ]..sort();
  return days.isEmpty ? null : (days.first, days.last);
}

/// Starts watching again: the current time through is kept in the
/// history (dates, the score then, how far), "watched" marks are cleared,
/// episode ratings and notes stay.
void startRewatch(Node n) {
  final span = currentSpan(n);
  final views = n.pastViews
    ..add(
      Viewing(
        from: span?.$1 ?? '',
        to: span?.$2 ?? '',
        rating: n.shownRating,
        count: watchedTotal(n),
      ),
    );
  for (final e in n.episodeMarks.entries) {
    if (e.value.seen) {
      final m = e.value..seen = false;
      n.setEpisode(e.key, m);
    }
  }
  setProgress(n, 0);
  n.pastViews = views;
  n.data['status'] = 'В процессе';
}

/// "I watched it once more, earlier" without starting over.
void addPastViewing(Node n, Viewing v) {
  final views = n.pastViews..add(v);
  views.sort((a, b) {
    if (a.from.isEmpty || b.from.isEmpty) return 0;
    return a.from.compareTo(b.from);
  });
  n.pastViews = views;
}

/// Moves progress to [value] and writes the step into the diary: today's
/// line grows ("серии 13–15"), going back trims it.
///
/// [day] is when it was watched (yyyy-MM-dd); null = today, '' = long ago,
/// not written into the diary.
void advanceProgress(Node n, int value, {String? day}) {
  final before = progressOf(n).done;
  setProgress(n, value);
  final after = progressOf(n).done;
  if (after == before || day == '') return;
  final today = day ?? dayKey(episodeClock());
  final view = n.viewNo;
  final list = n.diary;
  final last = list.isNotEmpty ? list.last : null;
  final same = last != null && last.day == today && last.view == view;
  if (after > before) {
    if (same && last.to == before) {
      list[list.length - 1] = DiaryEntry(today, last.from, after, view: view);
    } else {
      list.add(DiaryEntry(today, before + 1, after, view: view));
    }
  } else if (same) {
    // Undo today's steps.
    if (after < last.from) {
      list.removeLast();
    } else {
      list[list.length - 1] = DiaryEntry(today, last.from, after, view: view);
    }
  }
  list.sort((a, b) => a.day.compareTo(b.day));
  n.diary = list;
}

/// Episodes not to be watched: marked "не смотрю" one by one, or in a
/// part set to "пропущу".
Set<int> skippedEpisodes(Node n) {
  final out = <int>{
    for (final e in n.episodeMarks.entries)
      if (e.value.skip) e.key,
  };
  if (n.data['tparts'] is List) {
    for (final r in n.partRanges) {
      if (!r.part.skip) continue;
      for (var i = r.from; i <= r.to; i++) {
        out.add(i);
      }
    }
  }
  return out;
}

/// Episodes of extra parts (OVA, specials…): watching them is up to you,
/// so the title is «Просмотрено» without them. When every part is an
/// extra (an OVA series), none is.
Set<int> extraEpisodes(Node n) {
  if (n.data['tparts'] is! List) return const {};
  final ranges = n.partRanges;
  if (!ranges.any((r) => !r.part.extra && r.to >= r.from)) return const {};
  return {
    for (final r in ranges)
      if (r.part.extra && !r.part.skip)
        for (var i = r.from; i <= r.to; i++) i,
  };
}

/// Not needed for «всё просмотрено»: skipped, or extras.
Set<int> optionalEpisodes(Node n) => {
  ...skippedEpisodes(n),
  ...extraEpisodes(n),
};

/// Extras: (watched, all) — «допы 1 из 4».
({int done, int total}) extrasProgress(Node n) {
  final e = extraEpisodes(n);
  return (done: e.where((i) => isWatched(n, i)).length, total: e.length);
}

/// Skipped and not watched: what "не смотрю N" counts.
int skippedLeft(Node n) =>
    skippedEpisodes(n).where((i) => !isWatched(n, i)).length;

/// Every episode out is watched or skipped (and there is a total).
bool allDone(Node n) {
  final p = progressOf(n);
  if (p.total <= 0) return false;
  if (p.done >= p.total) return true;
  final marks = n.episodeMarks;
  final skipped = optionalEpisodes(n);
  for (var i = p.done + 1; i <= p.total; i++) {
    if (!(marks[i]?.seen ?? false) && !skipped.contains(i)) return false;
  }
  return true;
}

/// Sets "не смотрю" on episodes [from]..[to] that are not watched (a
/// watched one stays watched); off for all of them.
void setSkipped(Node n, int from, int to, bool skip) {
  for (var i = from; i <= to; i++) {
    if (skip && isWatched(n, i)) continue;
    final m = n.episode(i);
    if (m.skip == skip) continue;
    m.skip = skip;
    n.setEpisode(i, m);
  }
  refreshDone(n);
}

/// The status again after skips or marks changed: all left skipped →
/// finished (or waiting for a part to come); not any more → watching.
void refreshDone(Node n) {
  final status = n.data['status'];
  final done = progressOf(n).done;
  if (allDone(n) && !n.data.containsKey('airs')) {
    if (status != 'Брошено' && status != 'Отложено') {
      n.data['status'] = hasPartAhead(n) ? 'Жду' : 'Завершено';
    }
  } else if ((status == 'Завершено' && progressOf(n).total > 0) ||
      status == 'Жду') {
    if (done > 0 || watchedTotal(n) > 0) n.data['status'] = 'В процессе';
  }
}

/// Whether episode [i] is watched: up to the progress, or marked on its own.
bool isWatched(Node n, int i) =>
    i <= progressOf(n).done || (n.episodeMarks[i]?.seen ?? false);

/// How many of [from]..[to] are watched.
int watchedIn(Node n, int from, int to) {
  final done = progressOf(n).done;
  final marks = n.episodeMarks;
  var c = 0;
  for (var i = from; i <= to; i++) {
    if (i <= done || (marks[i]?.seen ?? false)) c++;
  }
  return c;
}

/// All watched episodes (for "всего N из M").
int watchedTotal(Node n) {
  final done = progressOf(n).done;
  return done +
      n.episodeMarks.entries.where((e) => e.key > done && e.value.seen).length;
}

/// The first episode not watched yet.
int nextEpisode(Node n) {
  var i = progressOf(n).done + 1;
  final marks = n.episodeMarks;
  final skipped = optionalEpisodes(n);
  while ((marks[i]?.seen ?? false) || skipped.contains(i)) {
    i++;
  }
  return i;
}

void _setSeen(Node n, int i, bool v) {
  final m = n.episode(i);
  if (m.seen == v) return;
  m.seen = v;
  if (v) m.skip = false;
  n.setEpisode(i, m);
  final status = n.data['status'];
  if (v && (status == null || status == 'Хочу' || status == 'Может быть')) {
    n.data['status'] = 'В процессе';
  }
}

/// "Watched up to" swallows episodes marked on their own right after it.
void _settle(Node n) {
  var done = progressOf(n).done;
  final start = done;
  while (n.episodeMarks[done + 1]?.seen ?? false) {
    done++;
    _setSeen(n, done, false);
  }
  for (final e in n.episodeMarks.entries.toList()) {
    if (e.key <= done && e.value.seen) _setSeen(n, e.key, false);
  }
  // The absorbed ones were watched before and have their own lines (or
  // none): no new diary line for them.
  if (done != start) advanceProgress(n, done, day: '');
  // Only skipped ones left: done.
  if (allDone(n)) refreshDone(n);
}

/// Tap on an episode: watched ↔ not. Returns the unwatched gap before
/// [i] (from, to) when one was skipped, to offer marking it too.
(int, int)? toggleWatched(Node n, int i) {
  final done = progressOf(n).done;
  if (isWatched(n, i)) {
    if (i <= done) {
      // Unwatch just this one: the ones after it stay watched (with
      // their days in the diary).
      for (var k = i + 1; k <= done; k++) {
        _setSeen(n, k, true);
      }
      setProgress(n, i - 1);
    } else {
      _setSeen(n, i, false);
    }
    _dropDays(n, i, i);
    // An OVA left for later: the title stays finished.
    refreshDone(n);
    return null;
  }
  if (i == done + 1) {
    // Watched after all: not skipped any more.
    if (n.episode(i).skip) n.setEpisode(i, n.episode(i)..skip = false);
    advanceProgress(n, i);
    _settle(n);
    return null;
  }
  _setSeen(n, i, true);
  // Watched out of order: today all the same.
  setWatchDay(n, i, i, dayKey(episodeClock()));
  _settle(n);
  // The gap right before: unwatched episodes after the progress.
  var from = progressOf(n).done + 1;
  final marks = n.episodeMarks;
  final skipped = optionalEpisodes(n);
  while (from < i && ((marks[from]?.seen ?? false) || skipped.contains(from))) {
    from++;
  }
  // Only skipped ones in between: no gap to offer.
  var any = false;
  for (var k = from; k < i; k++) {
    if (!(marks[k]?.seen ?? false) && !skipped.contains(k)) any = true;
  }
  return from < i && any ? (from, i - 1) : null;
}

/// Marks [from]..[to] watched (a whole season, or a skipped gap).
/// [day] as in [advanceProgress].
void markWatched(Node n, int from, int to, {String? day}) {
  // Skipped episodes inside stay unwatched: mark the runs around them.
  final skipped = skippedEpisodes(n);
  if (skipped.any((i) => i >= from && i <= to)) {
    var a = from;
    while (a <= to) {
      while (a <= to && skipped.contains(a) && !isWatched(n, a)) {
        a++;
      }
      if (a > to) break;
      var b = a;
      while (b + 1 <= to &&
          !(skipped.contains(b + 1) && !isWatched(n, b + 1))) {
        b++;
      }
      _markRun(n, a, b, day: day);
      a = b + 1;
    }
    return;
  }
  _markRun(n, from, to, day: day);
}

void _markRun(Node n, int from, int to, {String? day}) {
  final done = progressOf(n).done;
  if (from <= done + 1) {
    // Clear own marks first so the diary counts the step once.
    for (var k = done + 1; k <= to; k++) {
      _setSeen(n, k, false);
    }
    if (to > done) advanceProgress(n, to, day: day);
  } else {
    for (var k = from; k <= to; k++) {
      _setSeen(n, k, true);
    }
    // Past a gap: the diary still learns when.
    if (day != '') setWatchDay(n, from, to, day ?? dayKey(episodeClock()));
  }
  _settle(n);
}

/// When [from]..[to] were watched (this time through): the diary lines
/// for them are replaced by one on [day] ('' = don't remember: none).
/// Marks them watched if they were not.
void setWatchDay(Node n, int from, int to, String day) {
  if (to < from) return;
  if (!List.generate(
    to - from + 1,
    (k) => isWatched(n, from + k),
  ).every((x) => x)) {
    markWatched(n, from, to, day: '');
  }
  final view = n.viewNo;
  final out = _without(n.diary, view, from, to);
  if (day.isNotEmpty) out.add(DiaryEntry(day, from, to, view: view));
  n.diary = _joined(out);
}

/// By day; lines of one day that touch become one ("1–2", not "1" and "2").
List<DiaryEntry> _joined(List<DiaryEntry> out) {
  out.sort((a, b) {
    final d = a.day.compareTo(b.day);
    return d != 0 ? d : a.from.compareTo(b.from);
  });
  final merged = <DiaryEntry>[];
  for (final e in out) {
    final last = merged.isEmpty ? null : merged.last;
    if (last != null &&
        last.day == e.day &&
        last.view == e.view &&
        e.from <= last.to + 1) {
      merged[merged.length - 1] = DiaryEntry(
        e.day,
        last.from,
        e.to > last.to ? e.to : last.to,
        view: e.view,
      );
    } else {
      merged.add(e);
    }
  }
  return merged;
}

/// Marks what is not watched yet in [from]..[to] as watched on [day] (null =
/// today, '' = not remembered); what was watched keeps its own days.
void markRest(Node n, int from, int to, {String? day}) {
  final skipped = skippedEpisodes(n);
  final rest = [
    for (var i = from; i <= to; i++)
      if (!isWatched(n, i) && !skipped.contains(i)) i,
  ];
  for (var a = 0; a < rest.length;) {
    var b = a;
    while (b + 1 < rest.length && rest[b + 1] == rest[b] + 1) {
      b++;
    }
    setWatchDay(n, rest[a], rest[b], day ?? dayKey(episodeClock()));
    a = b + 1;
  }
}

/// What of [from]..[to] is watched was so on [day] ('' = not remembered); the
/// rest stays as it is.
void setDayOfWatched(Node n, int from, int to, String day) {
  for (var a = from; a <= to; a++) {
    if (!isWatched(n, a)) continue;
    var b = a;
    while (b < to && isWatched(n, b + 1)) {
      b++;
    }
    setWatchDay(n, a, b, day);
    a = b;
  }
}

/// Another day for the diary's [lines] (their places in it); '' takes only
/// the days away, what was watched stays so.
void setDiaryDay(Node n, Set<int> lines, String day) {
  final list = n.diary;
  n.diary = _joined([
    for (final (i, e) in list.indexed)
      if (!lines.contains(i)) e else if (day.isNotEmpty) e.withDay(day),
  ]);
}

/// The diary's [lines] go together with the ticks of their episodes. A line
/// of an earlier time through goes alone: today's ticks are not its own.
void unwatchDiary(Node n, Set<int> lines) {
  final list = n.diary;
  setDiaryDay(n, lines, '');
  for (final (i, e) in list.indexed) {
    if (lines.contains(i) && e.view == n.viewNo) {
      unmarkWatched(n, e.from, e.to);
    }
  }
}

/// [list] without episodes [from]..[to] of time through [view]: lines
/// around them are cut ("1–10" without 4 → "1–3", "5–10").
List<DiaryEntry> _without(List<DiaryEntry> list, int view, int from, int to) {
  final out = <DiaryEntry>[];
  for (final e in list) {
    if (e.view != view || e.to < from || e.from > to) {
      out.add(e);
      continue;
    }
    if (e.from < from) out.add(DiaryEntry(e.day, e.from, from - 1, view: view));
    if (e.to > to) out.add(DiaryEntry(e.day, to + 1, e.to, view: view));
  }
  return out;
}

/// Episodes [from]..[to] are not watched any more: out of the diary.
void _dropDays(Node n, int from, int to) {
  final list = n.diary;
  final out = _without(list, n.viewNo, from, to);
  if (out.length != list.length ||
      !List.generate(out.length, (k) => out[k] == list[k]).every((x) => x)) {
    n.diary = out;
  }
}

/// The first and the last day [from]..[to] were watched this time
/// through, by the diary (null when it has none for them).
(String, String)? watchSpanOf(Node n, int from, int to) {
  final view = n.viewNo;
  final days = [
    for (final e in n.diary)
      if (e.view == view && e.to >= from && e.from <= to && e.day.isNotEmpty)
        e.day,
  ]..sort();
  return days.isEmpty ? null : (days.first, days.last);
}

/// The day [from]..[to] were watched, if one line of the diary says so.
String? watchDayOf(Node n, int from, int to) {
  final view = n.viewNo;
  final days = {
    for (final e in n.diary)
      if (e.view == view && e.to >= from && e.from <= to) e.day,
  };
  return days.length == 1 ? days.first : null;
}

/// Marks [from]..[to] not watched.
void unmarkWatched(Node n, int from, int to) {
  final done = progressOf(n).done;
  for (var k = from; k <= to; k++) {
    _setSeen(n, k, false);
  }
  if (from <= done) {
    for (var k = to + 1; k <= done; k++) {
      _setSeen(n, k, true);
    }
    setProgress(n, from - 1);
  }
  _dropDays(n, from, to);
  // Nothing of this time through is left: nor are lines about numbers the
  // title has no more (chapters taken out or counted anew).
  if (watchedTotal(n) == 0) {
    n.diary = [
      for (final e in n.diary)
        if (e.view != n.viewNo) e,
    ];
  }
  // Only допы left unwatched: still finished.
  refreshDone(n);
}

/// Episodes rated before this rule but not marked: watched (the day is
/// not known). Only on the first time through — a rewatch keeps the old
/// ratings on episodes not seen again yet. True when something changed.
bool watchRatedEpisodes(Node n) {
  // Once per note: later an episode can be unmarked on purpose.
  if (n.data['ratedSeen'] == true || n.viewNo > 1) return false;
  var changed = false;
  for (final e in n.episodeMarks.entries) {
    if (e.value.rating > 0 && !isWatched(n, e.key)) {
      _setSeen(n, e.key, true);
      changed = true;
    }
  }
  if (changed) {
    _settle(n);
    n.data['ratedSeen'] = true;
  }
  return changed;
}

/// Average of rated episodes, the best and the worst.
({double avg, int rated, int? best, int? worst, int fillers}) episodeStats(
  Node n,
) {
  final m = n.episodeMarks;
  var sum = 0, rated = 0, fillers = 0;
  int? best, worst;
  for (final e in m.entries) {
    if (e.value.filler) fillers++;
    final r = e.value.rating;
    if (r == 0) continue;
    sum += r;
    rated++;
    if (best == null || r > m[best]!.rating) best = e.key;
    if (worst == null || r < m[worst]!.rating) worst = e.key;
  }
  // A prologue and extras have scores as well.
  if (n.data['xeps'] case final Map extra) {
    for (final e in extra.values) {
      final r = e is Map
          ? EpisodeMark.fromJson(e['m'] as Map? ?? {}).rating
          : 0;
      if (r <= 0) continue;
      sum += r;
      rated++;
    }
  }
  return (
    avg: rated == 0 ? 0 : sum / rated,
    rated: rated,
    best: best,
    worst: worst,
    fillers: fillers,
  );
}

/// Feelings across a title's episodes, most frequent first.
List<(String, int)> emotionCounts(Node n) {
  final c = <String, int>{};
  for (final m in n.episodeMarks.values) {
    for (final e in m.emotions) {
      c[e] = (c[e] ?? 0) + 1;
    }
  }
  final out = [for (final e in c.entries) (e.key, e.value)]
    ..sort((a, b) => b.$2.compareTo(a.$2));
  return out;
}

/// Episodes where [characterId] stood out, by title: "Кагуя: 3, 7, 11".
List<(Node, List<int>)> episodesWith(Iterable<Node> all, String characterId) {
  final out = <(Node, List<int>)>[];
  for (final t in all) {
    if (t.isTrashed || t.data['eps'] is! Map) continue;
    final eps = [
      for (final e in t.episodeMarks.entries)
        if (e.value.people.contains(characterId)) e.key,
    ]..sort();
    if (eps.isNotEmpty) out.add((t, eps));
  }
  return out;
}

/// Photos kept by episodes (not shown among the title's attachments).
Set<String> episodePhotoIds(Node n) => {
  for (final m in n.episodeMarks.values) ...m.photos,
  if (n.data['xeps'] case final Map extra)
    for (final e in extra.values)
      if (e case {'m': {'p': final List l}})
        for (final x in l) '$x',
};

/// "64-109, 128–137, 140" (as filler lists are written) → ranges.
List<(int, int)> parseRanges(String text) {
  final out = <(int, int)>[];
  for (final m in RegExp(r'(\d+)\s*(?:[-–—]\s*(\d+))?').allMatches(text)) {
    // Twenty digits pasted by mistake are no number.
    final a = int.tryParse(m.group(1)!) ?? 0;
    final b = int.tryParse(m.group(2) ?? '') ?? a;
    if (a > 0 && b >= a && b - a <= 3000) out.add((a, b));
  }
  return out;
}

/// Marks episodes [from]..[to] as filler (or not).
void markFillers(Node n, int from, int to, bool filler) {
  for (var i = from; i <= to; i++) {
    final m = n.episode(i)..filler = filler;
    n.setEpisode(i, m);
  }
}

/// What was watched / read on [day]: each title with its diary lines,
/// the latest changed title first.
List<(Node, DiaryEntry)> watchedOn(Iterable<Node> titles, String day) {
  final out = <(Node, DiaryEntry)>[];
  for (final t in titles) {
    if (t.data['template'] != 'title') continue;
    for (final e in t.diary) {
      if (e.day == day) out.add((t, e));
    }
  }
  out.sort((a, b) => b.$1.updatedAt.compareTo(a.$1.updatedAt));
  return out;
}

/// Days on which something was watched / read, with the count, across all
/// [titles] — for the diary heat map.
Map<String, int> diaryDays(Iterable<Node> titles) {
  final out = <String, int>{};
  for (final t in titles) {
    for (final e in t.diary) {
      out[e.day] = (out[e.day] ?? 0) + e.count;
    }
  }
  return out;
}

// ------------------------------------------------------------- forms

/// A form / transformation / power level of a character.
class PowerForm {
  String name;
  String note;
  String when;
  int level; // 0 = not given, 1–10
  PowerForm({this.name = '', this.note = '', this.when = '', this.level = 0});

  Map<String, dynamic> toJson() => {
    'name': name,
    if (note.isNotEmpty) 'note': note,
    if (when.isNotEmpty) 'when': when,
    if (level > 0) 'level': level,
  };

  factory PowerForm.fromJson(Map j) => PowerForm(
    name: (j['name'] as String?) ?? '',
    note: (j['note'] as String?) ?? '',
    when: (j['when'] as String?) ?? '',
    level: (j['level'] as num?)?.toInt() ?? 0,
  );
}

extension Forms on Node {
  List<PowerForm> get forms => [
    for (final e in (data['forms'] as List?) ?? const [])
      if (e is Map) PowerForm.fromJson(e),
  ];

  set forms(List<PowerForm> v) {
    if (v.isEmpty) {
      data.remove('forms');
    } else {
      data['forms'] = [for (final f in v) f.toJson()];
    }
  }

  /// Highest power level among the forms (0 = none given).
  int get peakLevel => forms.fold(0, (m, f) => f.level > m ? f.level : m);
}

const monthNames = [
  'январе', 'феврале', 'марте', 'апреле', 'мае', 'июне', //
  'июле', 'августе', 'сентябре', 'октябре', 'ноябре', 'декабре',
];

/// A title rewatched every year as a tradition: the month (1–12), 0 = none.
int traditionMonth(Node n) => (n.data['tradition'] as num?)?.toInt() ?? 0;

/// Time for the yearly rewatch: its month has come and it was not watched
/// yet this year.
bool traditionDue(Node n, DateTime now) {
  final m = traditionMonth(n);
  if (m == 0 || now.month < m) return false;
  if (n.str('status') == 'В процессе') return false;
  final year = '${now.year}';
  if (n.diary.any((e) => e.day.startsWith(year))) return false;
  if (n.pastViews.any((v) => v.to.startsWith(year))) return false;
  return true;
}

/// An ongoing title: when an episode aired or will air ('airs', local
/// yyyy-MM-ddTHH:mm); new ones come every week after it.
DateTime? airingAnchor(Node n) => DateTime.tryParse(n.str('airs'));

void setAiring(Node n, DateTime? at) {
  if (at == null) {
    n.data.remove('airs');
  } else {
    n.data['airs'] = at.toIso8601String().substring(0, 16);
  }
}

/// The next weekly airing from now on, or null when not airing.
DateTime? nextAiring(Node n, DateTime now) {
  var at = airingAnchor(n);
  if (at == null) return null;
  // Same day still counts until the day is over.
  final today = DateTime(now.year, now.month, now.day);
  while (DateTime(at!.year, at.month, at.day).isBefore(today)) {
    at = at.add(const Duration(days: 7));
  }
  return at;
}

const _weekdays = ['пн', 'вт', 'ср', 'чт', 'пт', 'сб', 'вс'];

/// «сегодня в 18:00», «завтра», «пт, 19.12».
String airingLabel(DateTime at, DateTime now) {
  final days = DateTime(
    at.year,
    at.month,
    at.day,
  ).difference(DateTime(now.year, now.month, now.day)).inDays;
  final time =
      '${at.hour.toString().padLeft(2, '0')}:'
      '${at.minute.toString().padLeft(2, '0')}';
  final withTime = at.hour != 0 || at.minute != 0;
  if (days == 0) return withTime ? 'сегодня в $time' : 'сегодня';
  if (days == 1) return withTime ? 'завтра в $time' : 'завтра';
  return '${_weekdays[at.weekday - 1]}, '
      '${at.day.toString().padLeft(2, '0')}.'
      '${at.month.toString().padLeft(2, '0')}';
}

/// Lines of one time through that cover the same episodes: the later line
/// gives up the repeat ("13 дек. 25–38" over "27 июн. 26–38" → "13 дек. 25").
/// True when something changed.
bool fixDiaryOverlaps(Node n) {
  final list = n.diary;
  final order = [...list]
    ..sort((a, b) {
      final d = a.day.compareTo(b.day);
      return d != 0 ? d : a.from.compareTo(b.from);
    });
  final covered = <int, List<(int, int)>>{};
  final out = <DiaryEntry>[];
  var changed = false;
  for (final e in order) {
    final have = covered.putIfAbsent(e.view, () => []);
    var bits = [(e.from, e.to)];
    for (final (a, b) in have) {
      bits = [
        for (final (x, y) in bits) ...[
          if (b < x || a > y) (x, y),
          if (!(b < x || a > y) && x < a) (x, a - 1),
          if (!(b < x || a > y) && y > b) (b + 1, y),
        ],
      ];
    }
    if (bits.length != 1 || bits.first != (e.from, e.to)) changed = true;
    for (final (x, y) in bits) {
      out.add(DiaryEntry(e.day, x, y, view: e.view));
    }
    have.add((e.from, e.to));
  }
  if (changed) n.diary = out;
  return changed;
}

/// Score ranges of the episode filter: label → (from, to).
const episodeScoreRanges = {
  '★9–10': (9, 10),
  '★7–8': (7, 8),
  '★5–6': (5, 6),
  '★1–4': (1, 4),
};

/// Episodes with a card that fit: score within [score] and the emotion
/// [emotion] (null = any), in order.
List<int> filterEpisodes(Node t, {(int, int)? score, String? emotion}) {
  final out = <int>[];
  final marks = t.episodeMarks;
  final keys = marks.keys.toList()..sort();
  for (final i in keys) {
    final m = marks[i]!;
    if (score != null && (m.rating < score.$1 || m.rating > score.$2)) {
      continue;
    }
    if (emotion != null && !m.emotions.contains(emotion)) continue;
    if (score == null &&
        emotion == null &&
        m.rating == 0 &&
        m.emotions.isEmpty) {
      continue;
    }
    out.add(i);
  }
  return out;
}

/// Minutes of episode [i] of [t]: its own, else its part's, else the
/// title's; null when nobody knows.
int? episodeMinutes(Node t, int i) => _Lengths(t).of(i);

/// [episodeMinutes] for many episodes of one title, read once.
int? Function(int) episodeLengths(Node t) => _Lengths(t).of;

/// What lengths a title knows, read once for many episodes.
class _Lengths {
  final Map<int, EpisodeMark> marks;
  final List<PartRange> ranges;
  final int title;
  _Lengths(Node t)
    : marks = t.episodeMarks,
      ranges = t.partRanges,
      title = (t.data['epMin'] as num?)?.toInt() ?? 0;

  int? of(int i) {
    final own = marks[i]?.minutes ?? 0;
    if (own > 0) return own;
    for (final r in ranges) {
      if (i >= r.from && i <= r.to) {
        if (r.part.minutes > 0) return r.part.minutes;
        break;
      }
    }
    return title > 0 ? title : null;
  }
}

/// One day of the watch calendar, across all titles.
class WatchDay {
  int episodes = 0, chapters = 0, minutes = 0;

  /// Episodes whose length nobody knows (not in [minutes]).
  int unknown = 0;
  final List<(Node, DiaryEntry)> lines = [];
}

/// Days from [from] to [to] (yyyy-MM-dd, [to] not included) with what was
/// watched on each: episodes, chapters, minutes as far as known.
Map<String, WatchDay> watchDays(Iterable<Node> titles, String from, String to) {
  final out = <String, WatchDay>{};
  for (final t in titles) {
    if (t.data['template'] != 'title') continue;
    final read = isRead(t);
    _Lengths? lengths;
    for (final e in t.diary) {
      if (e.day.compareTo(from) < 0 || e.day.compareTo(to) >= 0) continue;
      final d = out.putIfAbsent(e.day, WatchDay.new);
      d.lines.add((t, e));
      if (read) {
        d.chapters += e.count;
        continue;
      }
      d.episodes += e.count;
      lengths ??= _Lengths(t);
      for (var i = e.from; i <= e.to; i++) {
        final m = lengths.of(i);
        if (m == null) {
          d.unknown++;
        } else {
          d.minutes += m;
        }
      }
    }
  }
  return out;
}

/// «1 ч 12 мин», «45 мин».
String minutesText(int m) {
  if (m < 60) return '$m мин';
  final h = m ~/ 60, r = m % 60;
  return r == 0 ? '$h ч' : '$h ч $r мин';
}
