/// When a folder or a comic is looked at on its site by itself: «по средам
/// в 19:00 и 22:00».
library;

import 'dart:math' as math;

import 'models.dart';
import 'vault.dart';

const _key = 'webWatch';

class WebWatch {
  /// 1 = Monday … 7; empty = every day.
  final Set<int> days;

  /// Minutes from midnight.
  final List<int> times;

  /// Reminded of by the phone while the app is closed.
  final bool tell;

  /// When it was looked at last.
  final DateTime last;
  WebWatch({
    this.days = const {},
    this.times = const [19 * 60, 22 * 60],
    this.tell = true,
    required this.last,
  });

  WebWatch copyWith({
    Set<int>? days,
    List<int>? times,
    bool? tell,
    DateTime? last,
  }) => WebWatch(
    days: days ?? this.days,
    times: times ?? this.times,
    tell: tell ?? this.tell,
    last: last ?? this.last,
  );

  Map<String, Object?> toJson() => {
    if (days.isNotEmpty) 'd': days.toList()..sort(),
    't': times,
    if (!tell) 'q': true,
    'l': last.millisecondsSinceEpoch,
  };

  static WebWatch? of(Node n) {
    final j = n.data[_key];
    if (j is! Map) return null;
    List<int> ints(Object? l, int from, int to) => [
      for (final x in l is List ? l : const [])
        if (x is num && x >= from && x <= to) x.toInt(),
    ];
    final times = ints(j['t'], 0, 1439)..sort();
    if (times.isEmpty) return null;
    return WebWatch(
      days: ints(j['d'], 1, 7).toSet(),
      times: times,
      tell: j['q'] != true,
      last: DateTime.fromMillisecondsSinceEpoch((j['l'] as num?)?.toInt() ?? 0),
    );
  }

  bool _on(DateTime d) => days.isEmpty || days.contains(d.weekday);

  /// The next [n] times after [from].
  List<DateTime> next(DateTime from, [int n = 1]) => [
    for (var i = 0; i < 15; i++)
      for (final t in times)
        if (DateTime(from.year, from.month, from.day + i, t ~/ 60, t % 60)
            case final at when _on(at) && at.isAfter(from))
          at,
  ].take(n).toList();

  /// Its time has come since it was looked at last. Of several that were
  /// missed one look is enough.
  bool due(DateTime now) {
    // A clock that was put back would keep it silent for long.
    if (last.isAfter(now.add(const Duration(days: 1)))) return true;
    for (var i = 0; i < 8; i++) {
      for (final t in times.reversed) {
        final at = DateTime(now.year, now.month, now.day - i, t ~/ 60, t % 60);
        if (_on(at) && !at.isAfter(now)) return at.isAfter(last);
      }
    }
    return false;
  }

  static String clock(int t) => '${t ~/ 60}:${'${t % 60}'.padLeft(2, '0')}';
  static const dayNames = ['пн', 'вт', 'ср', 'чт', 'пт', 'сб', 'вс'];

  /// «ср, пт в 19:00 и 22:00».
  String get words {
    final d = days.isEmpty || days.length == 7
        ? 'каждый день'
        : [for (final x in days.toList()..sort()) dayNames[x - 1]].join(', ');
    final t = [for (final x in times) clock(x)];
    return '$d в ${t.length < 2 ? t.join() : '${t.take(t.length - 1).join(', ')} и ${t.last}'}';
  }
}

Future<void> keepWatch(Vault v, Node n, WebWatch? w) async {
  w == null ? n.data.remove(_key) : n.data[_key] = w.toJson();
  await v.save(n, touch: false);
}

/// Folders and comics that are looked at by themselves; nothing behind a
/// password is among them.
List<(Node, WebWatch)> watchedOf(Vault v) => [
  for (final n in v.all)
    if (n.data.containsKey(_key) &&
        !n.isTrashed &&
        !v.isHidden(n) &&
        !v.isBehindLock(n))
      if (WebWatch.of(n) case final w?) (n, w),
]..sort((a, b) => a.$1.displayTitle.compareTo(b.$1.displayTitle));

/// Who looks after [n]: itself, or the nearest folder that does.
Node? watcherOf(Vault v, Node n) {
  Node? at = n;
  for (var i = 0; at != null && i < 64; i++) {
    if (WebWatch.of(at) != null) return at;
    at = at.parentId == null ? null : v.get(at.parentId!);
  }
  return null;
}

/// When to remind of them: a little later than the time itself, as an open
/// app will have looked by then. Each moment once, however many there are.
List<DateTime> watchReminders(Vault v, DateTime now, {int most = 12}) {
  final l = <DateTime>{
    for (final (_, w) in watchedOf(v))
      if (w.tell)
        for (final at in w.next(now.subtract(const Duration(minutes: 5)), most))
          at.add(const Duration(minutes: 5)),
  }.toList()..sort();
  return l.sublist(0, math.min(most, l.length));
}
