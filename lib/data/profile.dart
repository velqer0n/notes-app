import 'models.dart';

/// One line of a character's "Анкета": "Рост — 160 см".
class ProfileItem {
  String key;
  String value;
  ProfileItem(this.key, this.value);

  Map<String, dynamic> toJson() => {'k': key, 'v': value};
  factory ProfileItem.fromJson(Map j) =>
      ProfileItem('${j['k'] ?? ''}', '${j['v'] ?? ''}');
}

/// A ready-made line: what it is called, a hint, and quick values.
class ProfilePreset {
  final String key;
  final String hint;
  final List<String> options;

  /// Typed as a number with this unit added ("160" → "160 см").
  final String unit;
  const ProfilePreset(
    this.key,
    this.hint, {
    this.options = const [],
    this.unit = '',
  });
}

const birthdayKey = 'День рождения';

const profilePresets = [
  ProfilePreset('Возраст', '17'),
  ProfilePreset(birthdayKey, '1 января или 01.01'),
  ProfilePreset('Рост', '160', unit: 'см'),
  ProfilePreset('Вес', '50', unit: 'кг'),
  ProfilePreset('Параметры (B/W/H)', '84-58-86'),
  ProfilePreset(
    'Размер груди',
    '',
    options: ['AA', 'A', 'B', 'C', 'D', 'E', 'F', 'G+'],
  ),
  ProfilePreset(
    'Фигура',
    '',
    options: ['Миниатюрная', 'Стройная', 'Спортивная', 'Пышная', 'Высокая'],
  ),
  ProfilePreset('Группа крови', '', options: ['O', 'A', 'B', 'AB']),
  ProfilePreset('Цвет волос', 'чёрные, длинные'),
  ProfilePreset('Цвет глаз', 'красные'),
  ProfilePreset('Любит', 'сладкое, кошки'),
  ProfilePreset('Не любит', 'проигрывать'),
  ProfilePreset('Хобби', 'стрельба из лука'),
  ProfilePreset('Озвучка (сэйю)', 'Аой Кога'),
  ProfilePreset('Имя в оригинале', '四宮 かぐや'),
];

ProfilePreset? profilePreset(String key) {
  for (final p in profilePresets) {
    if (p.key == key) return p;
  }
  return null;
}

extension NodeProfile on Node {
  List<ProfileItem> get profile => [
    for (final e in (data['profile'] as List?) ?? const [])
      if (e is Map) ProfileItem.fromJson(e),
  ];
  set profile(List<ProfileItem> v) {
    final keep = v.where((e) => e.value.trim().isNotEmpty).toList();
    if (keep.isEmpty) {
      data.remove('profile');
    } else {
      data['profile'] = [for (final e in keep) e.toJson()];
    }
  }

  String profileValue(String key) {
    for (final e in profile) {
      if (e.key == key) return e.value;
    }
    return '';
  }
}

const _months = [
  'янв',
  'фев',
  'мар',
  'апр',
  'ма',
  'июн',
  'июл',
  'авг',
  'сен',
  'окт',
  'ноя',
  'дек',
];

/// "12 мая", "12.05", "12/05", "1 января 2001" → (month, day).
(int, int)? parseDayMonth(String s) {
  final t = s.trim().toLowerCase();
  final num = RegExp(r'^(\d{1,2})[./-](\d{1,2})').firstMatch(t);
  if (num != null) {
    final d = int.parse(num.group(1)!);
    final m = int.parse(num.group(2)!);
    return _valid(m, d);
  }
  final word = RegExp(r'^(\d{1,2})\s+([а-яё]+)').firstMatch(t);
  if (word != null) {
    final d = int.parse(word.group(1)!);
    final w = word.group(2)!;
    // "июн"/"июл" before "ма" would not matter, but "мар" must win over "ма".
    for (var i = 0; i < _months.length; i++) {
      if (_months[i] == 'ма') continue;
      if (w.startsWith(_months[i])) return _valid(i + 1, d);
    }
    if (w.startsWith('ма')) return _valid(5, d);
  }
  return null;
}

(int, int)? _valid(int m, int d) {
  if (m < 1 || m > 12 || d < 1) return null;
  const days = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  return d > days[m - 1] ? null : (m, d);
}

/// A character's birthday from its "Анкета".
(int, int)? characterBirthday(Node n) {
  if (n.data['template'] != 'character') return null;
  final v = n.profileValue(birthdayKey);
  return v.isEmpty ? null : parseDayMonth(v);
}

/// "160" with unit "см" → "160 см"; text stays as typed.
String withUnit(String value, String unit) {
  final v = value.trim();
  if (unit.isEmpty || v.isEmpty) return v;
  return RegExp(r'^\d+([.,]\d+)?$').hasMatch(v) ? '$v $unit' : v;
}
