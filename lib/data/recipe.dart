import 'models.dart';

/// Units offered for ingredients, in groups; a unit of one's own may be
/// written too. "по вкусу" has no amount and never scales.
const ingredientUnitGroups = {
  'Ложки': ['ложка', 'ст. л.', 'ч. л.', 'дес. л.'],
  'Вес и объём': ['г', 'кг', 'мл', 'л', 'стакан'],
  'Штуки': [
    'шт',
    'зубчик',
    'головка',
    'пучок',
    'веточка',
    'лист',
    'кусок',
    'ломтик',
    'банка',
    'упаковка',
  ],
  'На глаз': ['щепотка', 'горсть', 'по вкусу'],
};

/// What a short unit is in full.
const unitNames = {
  'ст. л.': 'столовая ложка',
  'ч. л.': 'чайная ложка',
  'дес. л.': 'десертная ложка',
  'г': 'граммы',
  'кг': 'килограммы',
  'мл': 'миллилитры',
  'л': 'литры',
  'шт': 'штуки',
};

/// Of these an amount is always needed: "соль, г" says nothing.
const _measures = {'г', 'кг', 'мл', 'л', 'шт'};

/// 2–4 and fractions, then 5 and more.
const _unitForms = {
  'ложка': ('ложки', 'ложек'),
  'стакан': ('стакана', 'стаканов'),
  'зубчик': ('зубчика', 'зубчиков'),
  'головка': ('головки', 'головок'),
  'пучок': ('пучка', 'пучков'),
  'веточка': ('веточки', 'веточек'),
  'лист': ('листа', 'листов'),
  'кусок': ('куска', 'кусков'),
  'ломтик': ('ломтика', 'ломтиков'),
  'банка': ('банки', 'банок'),
  'упаковка': ('упаковки', 'упаковок'),
  'щепотка': ('щепотки', 'щепоток'),
  'горсть': ('горсти', 'горстей'),
};

/// "ложка" for [amount]: 1 ложка, ½ ложки, 2 ложки, 5 ложек.
String unitWord(String unit, double? amount) {
  final f = _unitForms[unit];
  if (f == null || amount == null) return unit;
  // As it is printed: from 20 on without fractions.
  final a = amount >= 20 ? amount.roundToDouble() : amount;
  if ((a - a.round()).abs() >= .02) return f.$1;
  final n = a.round();
  final m10 = n % 10, m100 = n % 100;
  if (m10 == 1 && m100 != 11) return unit;
  return m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14) ? f.$1 : f.$2;
}

/// How units are written in recipes, longest first.
final _unitWords = [
  for (final (p, u) in const [
    (r'столов[а-яё]*\s+лож[а-яё]*|ст\.?\s*л(?:ож[а-яё]*)?\.?', 'ст. л.'),
    (r'чайн[а-яё]*\s+лож[а-яё]*|ч\.?\s*л(?:ож[а-яё]*)?\.?', 'ч. л.'),
    (r'десертн[а-яё]*\s+лож[а-яё]*|дес\.?\s*л(?:ож[а-яё]*)?\.?', 'дес. л.'),
    (r'лож(?:ка|ки|ек|ку)', 'ложка'),
    (r'килограмм[а-яё]*|кг\.?', 'кг'),
    (r'миллилитр[а-яё]*|мл\.?', 'мл'),
    (r'грамм[а-яё]*|гр?\.?', 'г'),
    (r'литр[а-яё]*|л\.?', 'л'),
    (r'штук[а-яё]*|шт\.?', 'шт'),
    (r'стакан[а-яё]*|ст\.', 'стакан'),
    (r'зубчик[а-яё]*|зуб(?:ок|ка|ков)', 'зубчик'),
    (r'голов(?:ка|ки|ок|ку)', 'головка'),
    (r'пуч(?:ок|ка|ков)', 'пучок'),
    (r'веточ(?:ка|ки|ек|ку)', 'веточка'),
    (r'лист(?:а|ов|ик|ика|иков)?', 'лист'),
    (r'кус(?:ок|ка|ков|очек|очка|очков)', 'кусок'),
    (r'ломтик[а-яё]*', 'ломтик'),
    (r'бан(?:ка|ки|ок|ку)', 'банка'),
    (r'упаков(?:ка|ки|ок|ку)|уп\.', 'упаковка'),
    (r'щепот(?:ка|ки|ок|ку)', 'щепотка'),
    (r'горст[а-яё]*', 'горсть'),
  ])
    (RegExp('^(?:$p)(?=[\\s,.;)]|\$)', caseSensitive: false), u),
];

const _num = r'(?:\d+\s+\d+/\d+|\d+/\d+|\d+(?:[.,]\d+)?\s*[½¼¾⅓⅔]?|[½¼¾⅓⅔])';
final _amountLast = RegExp('^(.*?[^\\d\\s])[\\s:—–-]+($_num)\\s*([^\\d]*)\$');
final _amountFirst = RegExp('^($_num)\\s*(.+)\$');
final _toTaste = RegExp(r'[\s,:—–-]*\(?по вкусу\)?\.?$', caseSensitive: false);

/// The unit [s] begins with and what comes after it.
(String, String)? _unitAt(String s) {
  for (final (re, u) in _unitWords) {
    final m = re.firstMatch(s);
    if (m != null) return (u, s.substring(m.end).trim());
  }
  return null;
}

/// A line of a list copied from a site: "Мука — 300 г", "2 ст. л. сахара",
/// "Соль по вкусу", "Лук 1 шт. (крупный)". What is not understood stays in
/// the name whole. Null for an empty line.
Ingredient? parseIngredient(String line) {
  var s = line
      .replaceAll('\u00a0', ' ')
      .replaceFirst(RegExp(r'^\s*[-–—•*·▪◦☐✓]\s*'), '')
      .replaceFirst(RegExp(r'[\s;,]+$'), '')
      .trim();
  if (s.isEmpty) return null;
  final whole = s;
  var note = '';
  final p = RegExp(r'\s*\(([^()]*)\)$').firstMatch(s);
  if (p != null && !p[1]!.toLowerCase().contains('по вкусу')) {
    note = p[1]!.trim();
    s = s.substring(0, p.start).trim();
  }
  final taste = _toTaste.firstMatch(s);
  if (taste != null && taste.start > 0) {
    return Ingredient(
      name: s.substring(0, taste.start).trim(),
      unit: 'по вкусу',
      note: note,
    );
  }
  final last = _amountLast.firstMatch(s);
  if (last != null) {
    final a = parseAmount(last[2]!);
    final rest = last[3]!.trim();
    final u = _unitAt(rest);
    if (a != null && (rest.isEmpty || u != null)) {
      return Ingredient(
        name: last[1]!.trim(),
        amount: a,
        unit: u?.$1 ?? '',
        note: [
          (u?.$2 ?? '').replaceFirst(RegExp(r'^[\s,.;]+'), ''),
          note,
        ].where((x) => x.isNotEmpty).join(', '),
      );
    }
  }
  final first = _amountFirst.firstMatch(s);
  if (first != null) {
    final a = parseAmount(first[1]!);
    final rest = first[2]!.trim();
    final u = _unitAt(rest);
    final name = (u?.$2 ?? rest).replaceFirst(RegExp(r'^[\s,.;]+'), '');
    if (a != null &&
        RegExp('^[a-zа-яё]', caseSensitive: false).hasMatch(name)) {
      return Ingredient(
        name: name[0].toUpperCase() + name.substring(1),
        amount: a,
        unit: u?.$1 ?? '',
        note: note,
      );
    }
  }
  return Ingredient(name: whole);
}

/// Steps in a text copied from a site: one a paragraph, without "1.",
/// "Шаг 2:".
List<String> parseSteps(String text) => [
  for (final l in text.split('\n'))
    if (l
            .replaceFirst(
              RegExp(
                r'^\s*(?:шаг\s*\d+\s*[.:)—–-]*|\d+\s*[.)]|[-–—•*·▪])\s*',
                caseSensitive: false,
              ),
              '',
            )
            .trim()
        case final s when s.isNotEmpty)
      s,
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
    if (a == null) return _measures.contains(unit) ? '' : unit;
    return [
      formatAmount(a * factor),
      unitWord(unit, a * factor),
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

/// There is something to cook by: such a recipe opens for reading.
bool recipeFilled(Node n) =>
    n.data['template'] == 'recipe' &&
    (ingredientsOf(n).any((i) => i.name.trim().isNotEmpty) ||
        stepsOf(n).any((s) => s.text.trim().isNotEmpty));

/// Total minutes: "time" if set, otherwise the sum of the steps, plus the
/// preparation time.
int totalMinutes(Node n) {
  final prep = int.tryParse(n.str('prep')) ?? 0;
  final cook =
      int.tryParse(n.str('time')) ??
      stepsOf(n).fold<int>(0, (a, s) => a + s.minutes);
  return prep + cook;
}
