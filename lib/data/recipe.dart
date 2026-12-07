import 'models.dart';

/// Units offered for ingredients. "по вкусу" has no amount and never scales.
const ingredientUnits = [
  'г',
  'кг',
  'мл',
  'л',
  'шт',
  'ст. л.',
  'ч. л.',
  'стакан',
  'щепотка',
  'зубчик',
  'пучок',
  'по вкусу',
];

/// How a step is cooked.
const cookModes = [
  'Духовка: верх-низ',
  'Духовка: конвекция',
  'Духовка: гриль',
  'Сковорода: слабый огонь',
  'Сковорода: средний огонь',
  'Сковорода: сильный огонь',
  'Кастрюля: кипение',
  'Кастрюля: слабый огонь',
  'Мультиварка',
  'Аэрогриль',
  'Микроволновка',
  'На пару',
  'Холодильник',
  'Морозилка',
];

class Ingredient {
  final String id;
  String name;
  double? amount;
  String unit;

  /// "мелко нарезать", "комнатной температуры"…
  String note;
  bool done;
  Ingredient({
    String? id,
    this.name = '',
    this.amount,
    this.unit = '',
    this.note = '',
    this.done = false,
  }) : id = id ?? newId();

  Map<String, dynamic> toJson() => {
    'id': id,
    'text': name,
    if (amount != null) 'amount': amount,
    if (unit.isNotEmpty) 'unit': unit,
    if (note.isNotEmpty) 'note': note,
    'done': done,
  };

  /// Also reads plain checklist items of older versions ("Рис — 1 кг").
  factory Ingredient.fromJson(Map<String, dynamic> j) {
    final text = (j['text'] as String?) ?? '';
    final i = Ingredient(
      id: j['id'] as String?,
      name: text,
      amount: (j['amount'] as num?)?.toDouble(),
      unit: (j['unit'] as String?) ?? '',
      note: (j['note'] as String?) ?? '',
      done: (j['done'] as bool?) ?? false,
    );
    if (!j.containsKey('amount') && !j.containsKey('unit')) {
      final m = _legacy.firstMatch(text);
      if (m != null) {
        final a = parseAmount(m[2]!);
        if (a != null) {
          i.name = m[1]!.trim();
          i.amount = a;
          i.unit = m[3]!.trim();
        }
      }
    }
    return i;
  }

  /// "Рис — 500 г" with the amount multiplied by [factor].
  String describe([double factor = 1]) {
    final q = quantity(factor);
    final b = StringBuffer(name.trim());
    if (q.isNotEmpty) b.write(' — $q');
    if (note.trim().isNotEmpty) b.write(' (${note.trim()})');
    return b.toString();
  }

  /// "500 г", "по вкусу", "" when nothing is set.
  String quantity([double factor = 1]) {
    if (unit == 'по вкусу') return unit;
    final a = amount;
    if (a == null) return unit;
    return [
      formatAmount(a * factor),
      unit,
    ].where((s) => s.isNotEmpty).join(' ');
  }
}

final _legacy = RegExp(r'^(.*?)\s*[—–-]\s*([\d.,/½¼¾⅓⅔]+)\s*(.*)$');

/// "1,5", "1.5", "1/2", "1 1/2", "½" → number; null when not a number.
double? parseAmount(String raw) {
  var s = raw.trim().replaceAll(',', '.');
  if (s.isEmpty) return null;
  const fractions = {'½': .5, '¼': .25, '¾': .75, '⅓': 1 / 3, '⅔': 2 / 3};
  var extra = 0.0;
  for (final e in fractions.entries) {
    if (s.endsWith(e.key)) {
      extra = e.value;
      s = s.substring(0, s.length - 1).trim();
      if (s.isEmpty) return extra;
    }
  }
  final parts = s.split(RegExp(r'\s+'));
  var total = 0.0;
  for (final p in parts) {
    if (p.contains('/')) {
      final ab = p.split('/');
      final a = double.tryParse(ab.first);
      final b = ab.length == 2 ? double.tryParse(ab.last) : null;
      if (a == null || b == null || b == 0) return null;
      total += a / b;
    } else {
      final v = double.tryParse(p);
      if (v == null) return null;
      total += v;
    }
  }
  return total + extra;
}

/// 0.5 → "½", 1.5 → "1½", 250.0 → "250", 0.333 → "⅓", 2.25 → "2¼", 1.7 → "1,7".
String formatAmount(double v) {
  if (v <= 0) return '0';
  if (v >= 20) return v.round().toString();
  final whole = v.floor();
  final frac = v - whole;
  const marks = [(.25, '¼'), (1 / 3, '⅓'), (.5, '½'), (2 / 3, '⅔'), (.75, '¾')];
  for (final (f, s) in marks) {
    if ((frac - f).abs() < .02) return whole == 0 ? s : '$whole$s';
  }
  if (frac < .02) return '$whole';
  if (frac > .98) return '${whole + 1}';
  final r = (v * 10).round() / 10;
  return r == r.roundToDouble()
      ? r.round().toString()
      : r.toString().replaceAll('.', ',');
}

class CookStep {
  String text;
  int minutes;

  /// °C, 0 = not set.
  int temp;
  String mode;
  CookStep({this.text = '', this.minutes = 0, this.temp = 0, this.mode = ''});

  /// Steps were plain strings in older versions.
  factory CookStep.fromJson(Object? j) {
    if (j is String) return CookStep(text: j);
    if (j is Map) {
      return CookStep(
        text: (j['text'] as String?) ?? '',
        minutes: (j['minutes'] as num?)?.toInt() ?? 0,
        temp: (j['temp'] as num?)?.toInt() ?? 0,
        mode: (j['mode'] as String?) ?? '',
      );
    }
    return CookStep();
  }

  /// Plain string when there is nothing but text (keeps old data small).
  Object toJson() => minutes == 0 && temp == 0 && mode.isEmpty
      ? text
      : {
          'text': text,
          if (minutes > 0) 'minutes': minutes,
          if (temp > 0) 'temp': temp,
          if (mode.isNotEmpty) 'mode': mode,
        };

  bool get hasParams => minutes > 0 || temp > 0 || mode.isNotEmpty;

  /// "20 мин · 180 °C · Духовка: конвекция".
  String get params => [
    if (minutes > 0) formatMinutes(minutes),
    if (temp > 0) '$temp °C',
    if (mode.isNotEmpty) mode,
  ].join(' · ');
}

String formatMinutes(int m) {
  if (m < 60) return '$m мин';
  final h = m ~/ 60;
  final r = m % 60;
  return r == 0 ? '$h ч' : '$h ч $r мин';
}

List<Ingredient> ingredientsOf(Node n) =>
    ((n.data['ingredients'] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Ingredient.fromJson(e.cast<String, dynamic>()))
        .toList();

List<CookStep> stepsOf(Node n, [String key = 'steps']) =>
    ((n.data[key] as List?) ?? []).map(CookStep.fromJson).toList();

/// Total minutes: "time" if set, otherwise the sum of the steps, plus the
/// preparation time.
int totalMinutes(Node n) {
  final prep = int.tryParse(n.str('prep')) ?? 0;
  final cook =
      int.tryParse(n.str('time')) ??
      stepsOf(n).fold<int>(0, (a, s) => a + s.minutes);
  return prep + cook;
}
