import 'episodes.dart';
import 'models.dart';
import 'title_parts.dart' show isRead;

/// A stretch of time for the statistics.
enum Period { week, month, year, all }

/// What was watched and read in one period, from the diaries.
class PeriodStats {
  final Period period;

  /// First day of the period (yyyy-MM-dd); '' for all time.
  final String from;

  /// Day after the period ('' for all time).
  final String to;

  int watched = 0; // episodes
  int read = 0; // chapters
  final Set<String> days = {};

  /// Bars: one per day (week, month), month (year) or year (all time).
  final Map<String, int> buckets = {};

  /// Titles by how much of them was seen in the period, most first.
  final List<(Node, int)> titles = [];
  String bestDay = '';
  int bestDayCount = 0;
  PeriodStats(this.period, this.from, this.to);

  /// Minutes watched: each episode's length where known, else about 24.
  int minutes = 0;

  int get hours => (minutes / 60).round();
  int get total => watched + read;
}

String _d(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// The period around [at]: the week from Monday, the calendar month, the
/// year, or everything.
(String, String) periodBounds(Period p, DateTime at) {
  final day = DateTime(at.year, at.month, at.day);
  return switch (p) {
    Period.week => (
      _d(day.subtract(Duration(days: day.weekday - 1))),
      _d(day.add(Duration(days: 8 - day.weekday))),
    ),
    Period.month => (
      _d(DateTime(at.year, at.month)),
      _d(DateTime(at.year, at.month + 1)),
    ),
    Period.year => (_d(DateTime(at.year)), _d(DateTime(at.year + 1))),
    Period.all => ('', ''),
  };
}

/// The same kind of period one step before (-1) or after (1) [at].
DateTime shiftPeriod(Period p, DateTime at, int step) => switch (p) {
  Period.week => at.add(Duration(days: 7 * step)),
  Period.month => DateTime(at.year, at.month + step, 1),
  Period.year => DateTime(at.year + step, 1, 1),
  Period.all => at,
};

bool _isTitle(Node n) =>
    n.type == NodeType.note && n.data['template'] == 'title';

/// Whether a diary day (exact, a month "2025-05", a year "2025" or '')
/// falls in [from, to).
bool _inPeriod(String day, String from, String to, Period p) {
  if (p == Period.all) return true;
  if (day.isEmpty) return false;
  if (day.length == 10) {
    return day.compareTo(from) >= 0 && day.compareTo(to) < 0;
  }
  // Rough dates count for the month or the year they name.
  return switch (p) {
    Period.month => day.length == 7 && from.startsWith(day),
    Period.year => from.startsWith(day.substring(0, 4)),
    _ => false,
  };
}

String _bucketOf(String day, Period p) => switch (p) {
  Period.week || Period.month => day.length == 10 ? day : '',
  Period.year => day.length >= 7 ? day.substring(0, 7) : '',
  Period.all => day.length >= 4 ? day.substring(0, 4) : '',
};

PeriodStats periodStats(Iterable<Node> all, Period p, DateTime at) {
  final (from, to) = periodBounds(p, at);
  final s = PeriodStats(p, from, to);
  final perDay = <String, int>{};
  // Every bar of the period, empty ones too (all time: from the first).
  if (p == Period.week || p == Period.month) {
    for (
      var d = DateTime.parse(from);
      _d(d).compareTo(to) < 0;
      d = d.add(const Duration(days: 1))
    ) {
      s.buckets[_d(d)] = 0;
    }
  } else if (p == Period.year) {
    for (var m = 1; m <= 12; m++) {
      s.buckets['${from.substring(0, 4)}-${m.toString().padLeft(2, '0')}'] = 0;
    }
  }
  for (final n in all.where(_isTitle)) {
    final reading = isRead(n);
    final length = reading ? null : episodeLengths(n);
    var mine = 0;
    for (final e in n.diary) {
      if (!_inPeriod(e.day, from, to, p)) continue;
      mine += e.count;
      if (length != null) {
        for (var i = e.from; i <= e.to; i++) {
          s.minutes += length(i) ?? 24;
        }
      }
      if (e.day.length == 10) {
        s.days.add(e.day);
        perDay[e.day] = (perDay[e.day] ?? 0) + e.count;
      }
      final b = _bucketOf(e.day, p);
      if (b.isNotEmpty) s.buckets[b] = (s.buckets[b] ?? 0) + e.count;
    }
    if (mine == 0) continue;
    if (reading) {
      s.read += mine;
    } else {
      s.watched += mine;
    }
    s.titles.add((n, mine));
  }
  s.titles.sort((a, b) => b.$2.compareTo(a.$2));
  for (final e in perDay.entries) {
    if (e.value > s.bestDayCount ||
        (e.value == s.bestDayCount && e.key.compareTo(s.bestDay) > 0)) {
      s.bestDayCount = e.value;
      s.bestDay = e.key;
    }
  }
  if (p == Period.all) {
    final keys = s.buckets.keys.toList()..sort();
    final sorted = {for (final k in keys) k: s.buckets[k]!};
    s.buckets
      ..clear()
      ..addAll(sorted);
  }
  return s;
}

/// Records of all time: the most in a day, a month, a year, and the
/// longest run of days in a row.
class Records {
  String day = '';
  int dayCount = 0;
  String month = ''; // yyyy-MM
  int monthCount = 0;
  int year = 0;
  int yearCount = 0;
  int streak = 0;
  String streakEnd = '';

  /// The title seen most in one day: (title, day, episodes).
  (Node, String, int)? binge;
}

Records records(Iterable<Node> all) {
  final r = Records();
  final days = <String, int>{}, months = <String, int>{}, years = <int, int>{};
  for (final n in all.where(_isTitle)) {
    final mine = <String, int>{};
    for (final e in n.diary) {
      if (e.day.length >= 4) {
        final y = int.tryParse(e.day.substring(0, 4));
        if (y != null) years[y] = (years[y] ?? 0) + e.count;
      }
      if (e.day.length >= 7) {
        final m = e.day.substring(0, 7);
        months[m] = (months[m] ?? 0) + e.count;
      }
      if (e.day.length == 10) {
        days[e.day] = (days[e.day] ?? 0) + e.count;
        mine[e.day] = (mine[e.day] ?? 0) + e.count;
      }
    }
    for (final e in mine.entries) {
      if (r.binge == null || e.value > r.binge!.$3) {
        r.binge = (n, e.key, e.value);
      }
    }
  }
  for (final e in days.entries) {
    if (e.value > r.dayCount) {
      r.day = e.key;
      r.dayCount = e.value;
    }
  }
  for (final e in months.entries) {
    if (e.value > r.monthCount) {
      r.month = e.key;
      r.monthCount = e.value;
    }
  }
  for (final e in years.entries) {
    if (e.value > r.yearCount) {
      r.year = e.key;
      r.yearCount = e.value;
    }
  }
  final sorted = days.keys.toList()..sort();
  var run = 0;
  DateTime? prev;
  for (final k in sorted) {
    final d = DateTime.parse(k);
    run = prev != null && d.difference(prev).inDays == 1 ? run + 1 : 1;
    if (run > r.streak) {
      r.streak = run;
      r.streakEnd = k;
    }
    prev = d;
  }
  return r;
}
