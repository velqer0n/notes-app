import 'models.dart';
import 'profile.dart';
import 'sections_text.dart';

/// What can be said about a character in a few words: from the text of its
/// description, or from AniList's fields. Empty = not known.
class CharFacts {
  String gender = ''; // Мужской / Женский
  String age = '';
  String birthday = ''; // «1 января»
  String height = ''; // «170 см»
  String weight = '';
  String blood = '';
  String hair = '';
  String eyes = '';

  bool get isEmpty => [
    gender,
    age,
    birthday,
    height,
    weight,
    blood,
    hair,
    eyes,
  ].every((x) => x.isEmpty);

  /// [other]'s values where this one has none.
  void addFrom(CharFacts other) {
    if (gender.isEmpty) gender = other.gender;
    if (age.isEmpty) age = other.age;
    if (birthday.isEmpty) birthday = other.birthday;
    if (height.isEmpty) height = other.height;
    if (weight.isEmpty) weight = other.weight;
    if (blood.isEmpty) blood = other.blood;
    if (hair.isEmpty) hair = other.hair;
    if (eyes.isEmpty) eyes = other.eyes;
  }
}

/// What was filled in, for the report: «возраст — 12, ДР — 8…».
class FactsCount {
  int gender = 0;
  int age = 0;
  int birthday = 0;
  int height = 0;
  int other = 0;
  int sections = 0;
  int appears = 0;

  void add(FactsCount o) {
    gender += o.gender;
    age += o.age;
    birthday += o.birthday;
    height += o.height;
    other += o.other;
    sections += o.sections;
    appears += o.appears;
  }

  List<String> get bits => [
    if (gender > 0) 'пол — $gender',
    if (age > 0) 'возраст — $age',
    if (birthday > 0) 'ДР — $birthday',
    if (height > 0) 'рост — $height',
    if (other > 0) 'другое в анкете — $other',
    if (sections > 0) 'разделов — $sections',
    if (appears > 0) 'появлений — $appears',
  ];
}

const monthsGenitive = [
  'января',
  'февраля',
  'марта',
  'апреля',
  'мая',
  'июня',
  'июля',
  'августа',
  'сентября',
  'октября',
  'ноября',
  'декабря',
];

String dayMonth(int month, int day) => '$day ${monthsGenitive[month - 1]}';

final _sep = r'\s*[:：—–-]?\s*';

/// Facts written in a Russian (or English) description: «Возраст: 17»,
/// «ему 17 лет», «родилась 1 января», «Рост: 160 см», «Группа крови: A».
/// The gender is guessed from how the first sentences speak of it
/// («родилась», «она была» → Женский).
CharFacts factsFromText(String text) {
  final f = CharFacts();
  final t = text.replaceAll('ё', 'е');
  String? first(List<RegExp> res, [int group = 1]) {
    for (final re in res) {
      final m = re.firstMatch(t);
      if (m != null) return m.group(group);
    }
    return null;
  }

  final age = first([
    RegExp(
      '(?:Возраст|Age)$_sep(\\d{1,4}(?:\\s*[-–]\\s*\\d{1,4})?)',
      caseSensitive: false,
    ),
    RegExp(
      r'(?:^|[\s,(])(?:ему|ей)\s+(\d{1,3})\s+(?:год|года|лет)(?![0-9A-Za-zА-Яа-яЁё])',
      caseSensitive: false,
    ),
    RegExp(
      r'(?<![0-9A-Za-zА-Яа-яЁё])(\d{1,3})-летн(?:ий|яя|его|ей|юю|им)(?![0-9A-Za-zА-Яа-яЁё])',
      caseSensitive: false,
    ),
    RegExp(
      r'(?<![0-9A-Za-zА-Яа-яЁё])(\d{1,3})\s*(?:лет|года|год)\s+от\s+роду',
      caseSensitive: false,
    ),
  ]);
  if (age != null) f.age = age.replaceAll(RegExp(r'\s+'), '');

  final bd = first([
    RegExp(
      '(?:День рождения|Дата рождения|Birthday)$_sep(\\d{1,2}\\s+[а-я]+|\\d{1,2}[./]\\d{1,2})',
      caseSensitive: false,
    ),
    RegExp(r'родил(?:ся|ась)\s+(\d{1,2}\s+[а-я]+)', caseSensitive: false),
    RegExp(
      r'(?:Birthday)\s*[:：]?\s*([A-Za-z]+\s+\d{1,2})',
      caseSensitive: false,
    ),
  ]);
  if (bd != null) {
    final dm = parseDayMonth(bd) ?? _englishDate(bd);
    if (dm != null) f.birthday = dayMonth(dm.$1, dm.$2);
  }

  final h = first([
    RegExp(
      '(?:Рост|Height)$_sep(\\d{2,3}(?:[.,]\\d)?)\\s*(?:см|cm)',
      caseSensitive: false,
    ),
    RegExp(r'рост(?:ом)?\s+(?:в\s+)?(\d{2,3})\s*см', caseSensitive: false),
  ]);
  if (h != null) f.height = '$h см';
  final w = first([
    RegExp(
      '(?:Вес|Weight)$_sep(\\d{2,3}(?:[.,]\\d)?)\\s*(?:кг|kg)',
      caseSensitive: false,
    ),
    RegExp(r'(?:весом|весит)\s+(\d{2,3})\s*кг', caseSensitive: false),
  ]);
  if (w != null) f.weight = '$w кг';
  final b = first([
    RegExp(
      '(?:Группа крови|Blood type)$_sep(AB|АВ|A|А|B|В|O|О|0)(?![A-Za-zА-Яа-я])',
      caseSensitive: false,
    ),
  ]);
  if (b != null) f.blood = normBlood(b);
  final hair = first([
    RegExp(
      '(?:Цвет волос|Hair(?: color)?)$_sep([^\\n.;]{2,30})',
      caseSensitive: false,
    ),
  ]);
  if (hair != null) f.hair = colorRu(hair);
  final eyes = first([
    RegExp(
      '(?:Цвет глаз|Eyes?(?: color)?)$_sep([^\\n.;]{2,30})',
      caseSensitive: false,
    ),
  ]);
  if (eyes != null) f.eyes = colorRu(eyes);

  f.gender = guessGender(t);
  return f;
}

String normBlood(String b) => switch (b.toUpperCase()) {
  'АВ' || 'AB' => 'AB',
  'А' || 'A' => 'A',
  'В' || 'B' => 'B',
  _ => 'O',
};

const _enMonths = [
  'jan',
  'feb',
  'mar',
  'apr',
  'may',
  'jun',
  'jul',
  'aug',
  'sep',
  'oct',
  'nov',
  'dec',
];

(int, int)? _englishDate(String s) {
  final m = RegExp(r'([A-Za-z]+)\s+(\d{1,2})').firstMatch(s);
  if (m == null) return null;
  final i = _enMonths.indexWhere(
    (x) => m.group(1)!.toLowerCase().startsWith(x),
  );
  final d = int.parse(m.group(2)!);
  return i < 0 || d < 1 || d > 31 ? null : (i + 1, d);
}

const _colors = {
  'black': 'чёрные',
  'white': 'белые',
  'silver': 'серебристые',
  'gray': 'серые',
  'grey': 'серые',
  'blonde': 'светлые',
  'blond': 'светлые',
  'yellow': 'жёлтые',
  'gold': 'золотые',
  'brown': 'каштановые',
  'red': 'красные',
  'orange': 'рыжие',
  'pink': 'розовые',
  'purple': 'фиолетовые',
  'violet': 'фиолетовые',
  'blue': 'синие',
  'green': 'зелёные',
  'teal': 'бирюзовые',
  'amber': 'янтарные',
  'hazel': 'карие',
};

/// «Black» → «чёрные»; Russian stays as written; other English stays out.
String colorRu(String s) {
  final v = s.trim();
  if (RegExp('[а-яА-ЯёЁ]').hasMatch(v)) return v.toLowerCase();
  final words = [
    for (final w in v.toLowerCase().split(RegExp(r'[\s/,&-]+'))) ?_colors[w],
  ];
  return words.toSet().join(', ');
}

final _fem = RegExp(
  r'(?<![0-9A-Za-zА-Яа-яЁё])(она|ее|её|ей|родилась|была|стала|являлась|является девушкой|девушка|девочка|женщина|дочь|сестра|мать|жена|принцесса|королева|героиня|студентка|ученица|школьница|сама)(?![0-9A-Za-zА-Яа-яЁё])',
  caseSensitive: false,
);
final _masc = RegExp(
  r'(?<![0-9A-Za-zА-Яа-яЁё])(он|его|ему|родился|был|стал|являлся|парень|мальчик|мужчина|юноша|сын|брат|отец|муж|принц|король|герой|студент|ученик|школьник|сам)(?![0-9A-Za-zА-Яа-яЁё])',
  caseSensitive: false,
);
final _femVerb = RegExp(
  r'(?<![0-9A-Za-zА-Яа-яЁё])[а-я]{3,}(?:ла|лась)(?![0-9A-Za-zА-Яа-яЁё])',
  caseSensitive: false,
);
final _mascVerb = RegExp(
  r'(?<![0-9A-Za-zА-Яа-яЁё])[а-я]{3,}(?:ал|ил|ел|ял|ался|ился)(?![0-9A-Za-zА-Яа-яЁё])',
);

/// «Мужской» / «Женский» from the first sentences of a description, or ''
/// when it is not clear (others are spoken of too).
String guessGender(String text) {
  final head = text.split(RegExp(r'(?<=[.!?])\s+')).take(4).join(' ');
  if (head.isEmpty) return '';
  final fem =
      _fem.allMatches(head).length * 2 + _femVerb.allMatches(head).length;
  final masc =
      _masc.allMatches(head).length * 2 + _mascVerb.allMatches(head).length;
  if (fem >= 3 && fem >= masc * 2) return 'Женский';
  if (masc >= 3 && masc >= fem * 2) return 'Мужской';
  return '';
}

/// Puts [f] into [ch]: what is already there stays. Counts what it set.
FactsCount putCharFacts(Node ch, CharFacts f) {
  final c = FactsCount();
  if (f.gender.isNotEmpty && ch.str('gender').isEmpty) {
    ch.data['gender'] = f.gender;
    c.gender++;
  }
  final profile = ch.profile;
  bool put(String key, String value) {
    if (value.trim().isEmpty) return false;
    if (profile.any((p) => p.key == key && p.value.trim().isNotEmpty)) {
      return false;
    }
    profile.removeWhere((p) => p.key == key);
    profile.add(ProfileItem(key, value.trim()));
    return true;
  }

  if (put('Возраст', f.age)) c.age++;
  if (put(birthdayKey, f.birthday)) c.birthday++;
  if (put('Рост', f.height)) c.height++;
  for (final (k, v) in [
    ('Вес', f.weight),
    ('Группа крови', f.blood),
    ('Цвет волос', f.hair),
    ('Цвет глаз', f.eyes),
  ]) {
    if (put(k, v)) c.other++;
  }
  ch.profile = profile;
  return c;
}

/// The description split by its own headings («Характер», «Внешность»…):
/// those parts become sections when the note has none of that name; the
/// rest stays the text. Returns how many sections were added.
int splitIntoSections(Node ch) {
  final split = splitByHeadings(ch.text);
  if (split.parts.isEmpty) return 0;
  final sections = ch.sections;
  var added = 0;
  final rest = <String>[split.intro];
  for (final (title, body) in split.parts) {
    final have = sections.indexWhere(
      (s) => s.title.toLowerCase() == title.toLowerCase(),
    );
    if (have >= 0 &&
        (sections[have].text.trim().isNotEmpty ||
            sections[have].images.isNotEmpty)) {
      rest.add('$title\n$body');
      continue;
    }
    if (have >= 0) sections.removeAt(have);
    sections.add(Section(title: title, text: body));
    added++;
  }
  ch.text = rest.where((x) => x.trim().isNotEmpty).join('\n\n');
  ch.sections = sections;
  return added;
}
