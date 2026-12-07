import 'models.dart';
import 'templates.dart';

// ----------------------------------------------------------------- dates

/// Dates in template fields are stored as "yyyy-MM-dd".
DateTime? parseDay(Object? raw) {
  if (raw is! String || raw.isEmpty) return null;
  final d = DateTime.tryParse(raw);
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

String storeDay(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${_pad2(d.month)}-${_pad2(d.day)}';

String showDay(DateTime d) => '${_pad2(d.day)}.${_pad2(d.month)}.${d.year}';

String _pad2(int v) => v.toString().padLeft(2, '0');

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// "через 12 дн.", "сегодня", "истёк 3 дн. назад".
String daysLeftLabel(DateTime day, DateTime now, {String past = 'истёк'}) {
  final n = _day(day).difference(_day(now)).inDays;
  if (n == 0) return 'сегодня';
  if (n > 0) return 'через ${_days(n)}';
  return '$past ${_days(-n)} назад';
}

String _days(int n) {
  if (n >= 60) return '${(n / 30).round()} мес.';
  return '$n дн.';
}

/// A date field with a deadline: document expiry, insurance, medicine…
class Deadline {
  final Node node;
  final TemplateField field;
  final DateTime day;
  const Deadline(this.node, this.field, this.day);

  /// "Паспорт: срок действия до 01.03.2027".
  String get text => '${field.label}: ${showDay(day)}';
}

/// Date fields of [n] that warn before they come.
List<Deadline> deadlinesOf(Node n) {
  final t = n.template;
  if (t == null) return const [];
  return [
    for (final f in t.fields)
      if (f.kind == FieldKind.date && f.remindDays > 0)
        if (parseDay(n.data[f.key]) case final d?) Deadline(n, f, d),
  ];
}

enum DueState { none, ok, soon, past }

DueState dueState(Deadline d, DateTime now) {
  final left = _day(d.day).difference(_day(now)).inDays;
  if (left < 0) return DueState.past;
  if (left <= d.field.remindDays) return DueState.soon;
  return DueState.ok;
}

// ----------------------------------------------------------------- times

/// "08:30" → minutes after midnight.
int? parseTime(String s) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(s.trim());
  if (m == null) return null;
  final h = int.parse(m[1]!);
  final min = int.parse(m[2]!);
  if (h > 23 || min > 59) return null;
  return h * 60 + min;
}

String formatTime(int minutes) =>
    '${_pad2(minutes ~/ 60)}:${_pad2(minutes % 60)}';

List<String> timesOf(Node n, String key) {
  final list = ((n.data[key] as List?) ?? []).whereType<String>().toList();
  list.sort((a, b) => (parseTime(a) ?? 0).compareTo(parseTime(b) ?? 0));
  return list;
}

/// When a medicine should be taken next, from [now] on (up to [limit]).
/// A course with an end date gets one-off times; without one, the caller
/// repeats each time daily.
({List<DateTime> once, List<DateTime> daily}) medSchedule(
  Node n,
  DateTime now, {
  int limit = 60,
}) {
  final times = timesOf(n, 'times').map(parseTime).whereType<int>().toList();
  if (times.isEmpty) return (once: const [], daily: const []);
  final start = parseDay(n.data['start']);
  final end = parseDay(n.data['end']);
  if (end != null && _day(end).isBefore(_day(now))) {
    return (once: const [], daily: const []);
  }
  var day = _day(now);
  if (start != null && start.isAfter(day)) day = start;
  if (end == null) {
    // First occurrence of each time, repeated daily.
    return (
      once: const [],
      daily: [
        for (final t in times)
          () {
            var at = day.add(Duration(minutes: t));
            if (!at.isAfter(now)) at = at.add(const Duration(days: 1));
            return at;
          }(),
      ],
    );
  }
  final out = <DateTime>[];
  while (!day.isAfter(end) && out.length < limit) {
    for (final t in times) {
      final at = day.add(Duration(minutes: t));
      if (at.isAfter(now) && out.length < limit) out.add(at);
    }
    day = DateTime(day.year, day.month, day.day + 1);
  }
  return (once: out, daily: const []);
}

// ------------------------------------------------------------- exercises

class Exercise {
  final String id;
  String name;
  int sets;
  int reps;

  /// kg; 0 = body weight / not set.
  double weight;
  bool done;
  Exercise({
    String? id,
    this.name = '',
    this.sets = 0,
    this.reps = 0,
    this.weight = 0,
    this.done = false,
  }) : id = id ?? newId();

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (sets > 0) 'sets': sets,
    if (reps > 0) 'reps': reps,
    if (weight > 0) 'weight': weight,
    'done': done,
  };

  factory Exercise.fromJson(Map<String, dynamic> j) => Exercise(
    id: j['id'] as String?,
    name: (j['name'] as String?) ?? '',
    sets: (j['sets'] as num?)?.toInt() ?? 0,
    reps: (j['reps'] as num?)?.toInt() ?? 0,
    weight: (j['weight'] as num?)?.toDouble() ?? 0,
    done: (j['done'] as bool?) ?? false,
  );

  /// "3 × 10 · 60 кг".
  String get summary {
    final parts = <String>[];
    if (sets > 0 || reps > 0) {
      parts.add([if (sets > 0) '$sets', if (reps > 0) '$reps'].join(' × '));
    }
    if (weight > 0) parts.add('${formatWeight(weight)} кг');
    return parts.join(' · ');
  }
}

String formatWeight(double w) => w == w.roundToDouble()
    ? w.round().toString()
    : w.toStringAsFixed(1).replaceAll('.', ',');

List<Exercise> exercisesOf(Node n, [String key = 'exercises']) =>
    ((n.data[key] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Exercise.fromJson(e.cast<String, dynamic>()))
        .toList();

String _norm(String s) =>
    s.toLowerCase().replaceAll('ё', 'е').replaceAll(RegExp(r'\s+'), ' ').trim();

/// The workout's day: its "date" field, or when it was created.
DateTime workoutDay(Node n) => parseDay(n.data['date']) ?? _day(n.createdAt);

/// Every time [name] was done, oldest first, from [workouts].
List<(Node, Exercise)> exerciseHistory(Iterable<Node> workouts, String name) {
  final key = _norm(name);
  if (key.isEmpty) return const [];
  final out = <(Node, Exercise)>[];
  for (final w in workouts) {
    for (final e in exercisesOf(w)) {
      if (_norm(e.name) == key) out.add((w, e));
    }
  }
  out.sort((a, b) => workoutDay(a.$1).compareTo(workoutDay(b.$1)));
  return out;
}

// ------------------------------------------------------------------- log

/// A record in a log: car service, repairs…
class LogEntry {
  final String id;
  String day;
  String text;
  int mileage;
  int cost;
  LogEntry({
    String? id,
    this.day = '',
    this.text = '',
    this.mileage = 0,
    this.cost = 0,
  }) : id = id ?? newId();

  Map<String, dynamic> toJson() => {
    'id': id,
    'day': day,
    'text': text,
    if (mileage > 0) 'mileage': mileage,
    if (cost > 0) 'cost': cost,
  };

  factory LogEntry.fromJson(Map<String, dynamic> j) => LogEntry(
    id: j['id'] as String?,
    day: (j['day'] as String?) ?? '',
    text: (j['text'] as String?) ?? '',
    mileage: (j['mileage'] as num?)?.toInt() ?? 0,
    cost: (j['cost'] as num?)?.toInt() ?? 0,
  );
}

/// Newest first.
List<LogEntry> logOf(Node n, String key) {
  final list = ((n.data[key] as List?) ?? [])
      .whereType<Map>()
      .map((e) => LogEntry.fromJson(e.cast<String, dynamic>()))
      .toList();
  list.sort((a, b) => b.day.compareTo(a.day));
  return list;
}

/// 125000 → "125 000".
String groupDigits(int v) {
  final s = v.abs().toString();
  final b = StringBuffer(v < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return b.toString();
}

/// km until the next oil change (null if not enough data).
int? oilLeft(Node car) {
  final now = int.tryParse(car.str('mileage').replaceAll(' ', ''));
  final at = int.tryParse(car.str('oilAt').replaceAll(' ', ''));
  final every = int.tryParse(car.str('oilEvery').replaceAll(' ', ''));
  if (now == null || at == null || every == null || every <= 0) return null;
  return at + every - now;
}

// ------------------------------------------------------------------ wifi

/// The text of a Wi-Fi QR code that phones understand.
String wifiQr({
  required String ssid,
  required String password,
  required String security,
  bool hidden = false,
}) {
  String esc(String s) =>
      s.replaceAllMapped(RegExp(r'([\\;,:"])'), (m) => '\\${m[1]}');
  final type = switch (security) {
    'Открытая' => 'nopass',
    'WEP' => 'WEP',
    _ => 'WPA',
  };
  final b = StringBuffer('WIFI:T:$type;S:${esc(ssid)};');
  if (type != 'nopass') b.write('P:${esc(password)};');
  if (hidden) b.write('H:true;');
  b.write(';');
  return b.toString();
}
