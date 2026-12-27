/// How long was read, by days and books. Kept with the log of the app;
/// nothing of folders with a password gets here.
library;

import 'day_log.dart' show isSecret;
import 'models.dart';
import 'vault.dart';

String readingDay(DateTime d) =>
    '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

/// [seconds] more of reading [n] today.
void addReading(Vault v, Node n, int seconds) {
  if (seconds <= 0 || v.isDisposed || v.isGuest(n) || isSecret(v, n)) return;
  final day = v.log.read[readingDay(v.clock())] ??= {};
  day[n.id] = (day[n.id] ?? 0) + seconds;
  v.saveLog();
}

class ReadingSum {
  /// Seconds of the last seven days, the oldest first.
  final List<(DateTime, int)> week;

  /// Days in a row up to today (or yesterday: today is not over).
  final int streak;
  final int days, total;

  /// By books, the longest read first.
  final List<(Node, int)> books;
  const ReadingSum(this.week, this.streak, this.days, this.total, this.books);

  int get today => week.last.$2;

  /// Seconds a day over the week.
  int get pace => week.fold(0, (a, d) => a + d.$2) ~/ week.length;
}

ReadingSum readingSum(Vault v) {
  final by = <String, int>{};
  final books = <String, int>{};
  for (final MapEntry(:key, :value) in v.log.read.entries) {
    for (final MapEntry(key: id, value: s) in value.entries) {
      final n = v.get(id);
      // Put behind a password since: it is not told of any more.
      if (n != null && isSecret(v, n)) continue;
      by[key] = (by[key] ?? 0) + s;
      if (n != null && !v.isHidden(n)) books[id] = (books[id] ?? 0) + s;
    }
  }
  final now = v.clock();
  DateTime back(int days) => DateTime(now.year, now.month, now.day - days);
  int at(int days) => by[readingDay(back(days))] ?? 0;
  // A moment's look is no day of reading.
  bool counts(int days) => at(days) >= 60;
  var streak = 0;
  for (var d = counts(0) ? 0 : 1; counts(d); d++) {
    streak++;
  }
  return ReadingSum(
    [for (var d = 6; d >= 0; d--) (back(d), at(d))],
    streak,
    by.values.where((s) => s >= 60).length,
    by.values.fold(0, (a, b) => a + b),
    [for (final e in books.entries) (v.get(e.key)!, e.value)]
      ..sort((a, b) => b.$2.compareTo(a.$2)),
  );
}

/// «1 ч 20 мин».
String spentWords(int seconds) {
  final m = (seconds / 60).round();
  if (m < 1) return seconds > 0 ? 'меньше минуты' : '0 мин';
  return m < 60
      ? '$m мин'
      : '${m ~/ 60} ч${m % 60 == 0 ? '' : ' ${m % 60} мин'}';
}
