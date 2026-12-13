import 'models.dart';
import 'templates.dart';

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
      !seen;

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
  );
}

/// "11 декабря — серии 13–15": what was watched / read on one day.
class DiaryEntry {
  final String day; // yyyy-MM-dd
  final int from;
  final int to;
  const DiaryEntry(this.day, this.from, this.to);

  int get count => to - from + 1;

  Map<String, dynamic> toJson() => {'d': day, 'a': from, 'b': to};

  factory DiaryEntry.fromJson(Map j) => DiaryEntry(
    (j['d'] as String?) ?? '',
    (j['a'] as num?)?.toInt() ?? 0,
    (j['b'] as num?)?.toInt() ?? 0,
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
}

/// Moves progress to [value] and writes the step into the diary: today's
/// line grows ("серии 13–15"), going back trims it.
void advanceProgress(Node n, int value) {
  final before = progressOf(n).done;
  setProgress(n, value);
  final after = progressOf(n).done;
  if (after == before) return;
  final today = dayKey(episodeClock());
  final list = n.diary;
  final last = list.isNotEmpty ? list.last : null;
  if (after > before) {
    if (last != null && last.day == today && last.to == before) {
      list[list.length - 1] = DiaryEntry(today, last.from, after);
    } else {
      list.add(DiaryEntry(today, before + 1, after));
    }
  } else if (last != null && last.day == today) {
    // Undo today's steps.
    if (after < last.from) {
      list.removeLast();
    } else {
      list[list.length - 1] = DiaryEntry(today, last.from, after);
    }
  }
  n.diary = list;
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
  while (marks[i]?.seen ?? false) {
    i++;
  }
  return i;
}

void _setSeen(Node n, int i, bool v) {
  final m = n.episode(i);
  if (m.seen == v) return;
  m.seen = v;
  n.setEpisode(i, m);
  final status = n.data['status'];
  if (v && (status == null || status == 'Хочу')) {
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
  if (done != start) advanceProgress(n, done);
}

/// Tap on an episode: watched ↔ not. Returns the unwatched gap before
/// [i] (from, to) when one was skipped, to offer marking it too.
(int, int)? toggleWatched(Node n, int i) {
  final done = progressOf(n).done;
  if (isWatched(n, i)) {
    if (i <= done) {
      // Unwatch just this one: the ones after it stay watched.
      for (var k = i + 1; k <= done; k++) {
        _setSeen(n, k, true);
      }
      advanceProgress(n, i - 1);
    } else {
      _setSeen(n, i, false);
    }
    return null;
  }
  if (i == done + 1) {
    advanceProgress(n, i);
    _settle(n);
    return null;
  }
  _setSeen(n, i, true);
  _settle(n);
  // The gap right before: unwatched episodes after the progress.
  var from = progressOf(n).done + 1;
  final marks = n.episodeMarks;
  while (from < i && (marks[from]?.seen ?? false)) {
    from++;
  }
  return from < i ? (from, i - 1) : null;
}

/// Marks [from]..[to] watched (a whole season, or a skipped gap).
void markWatched(Node n, int from, int to) {
  final done = progressOf(n).done;
  if (from <= done + 1) {
    // Clear own marks first so the diary counts the step once.
    for (var k = done + 1; k <= to; k++) {
      _setSeen(n, k, false);
    }
    if (to > done) advanceProgress(n, to);
  } else {
    for (var k = from; k <= to; k++) {
      _setSeen(n, k, true);
    }
  }
  _settle(n);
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
    advanceProgress(n, from - 1);
  }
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
};

/// Marks episodes [from]..[to] as filler (or not).
void markFillers(Node n, int from, int to, bool filler) {
  for (var i = from; i <= to; i++) {
    final m = n.episode(i)..filler = filler;
    n.setEpisode(i, m);
  }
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
