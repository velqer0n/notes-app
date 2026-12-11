import 'models.dart';
import 'templates.dart';

/// One episode / chapter: own rating, filler, a short note.
class EpisodeMark {
  int rating; // 0 = not rated, 1–10
  bool filler;
  String note;
  EpisodeMark({this.rating = 0, this.filler = false, this.note = ''});

  bool get isEmpty => rating == 0 && !filler && note.isEmpty;

  Map<String, dynamic> toJson() => {
    if (rating > 0) 'r': rating,
    if (filler) 'f': true,
    if (note.isNotEmpty) 'n': note,
  };

  factory EpisodeMark.fromJson(Map j) => EpisodeMark(
    rating: (j['r'] as num?)?.toInt() ?? 0,
    filler: j['f'] == true,
    note: (j['n'] as String?) ?? '',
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
      !const ['Игра', 'Фильм', 'Мультфильм'].contains(str('kind'));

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
