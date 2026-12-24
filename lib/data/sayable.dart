/// Text as it is said: numbers and shortenings in words, marks the voice
/// does not know taken out.
library;

const _ones = [
  'ноль', 'один', 'два', 'три', 'четыре', 'пять', 'шесть', 'семь', 'восемь', //
  'девять', 'десять', 'одиннадцать', 'двенадцать', 'тринадцать',
  'четырнадцать', 'пятнадцать', 'шестнадцать', 'семнадцать', 'восемнадцать',
  'девятнадцать',
];
const _tens = [
  '', '', 'двадцать', 'тридцать', 'сорок', 'пятьдесят', 'шестьдесят', //
  'семьдесят', 'восемьдесят', 'девяносто',
];
const _hundreds = [
  '', 'сто', 'двести', 'триста', 'четыреста', 'пятьсот', 'шестьсот', //
  'семьсот', 'восемьсот', 'девятьсот',
];

/// one, few, many: 1 год, 2 года, 5 лет.
int _form(int n) => n % 100 ~/ 10 == 1
    ? 2
    : switch (n % 10) {
        1 => 0,
        2 || 3 || 4 => 1,
        _ => 2,
      };

String numberWords(int n, {bool her = false}) {
  if (n < 0) return 'минус ${numberWords(-n, her: her)}';
  if (n == 0) return _ones[0];
  final out = <String>[];
  void small(int x, bool her) {
    if (x >= 100) out.add(_hundreds[x ~/ 100]);
    x %= 100;
    if (x >= 20) {
      out.add(_tens[x ~/ 10]);
      x %= 10;
    }
    if (x > 0) {
      out.add(
        her && x == 1
            ? 'одна'
            : her && x == 2
            ? 'две'
            : _ones[x],
      );
    }
  }

  for (final (size, words) in const [
    (1000000000, ['миллиард', 'миллиарда', 'миллиардов']),
    (1000000, ['миллион', 'миллиона', 'миллионов']),
    (1000, ['тысяча', 'тысячи', 'тысяч']),
  ]) {
    final x = n ~/ size;
    if (x == 0) continue;
    if (x > 1 || size != 1000) small(x, size == 1000);
    out.add(words[_form(x)]);
    n %= size;
  }
  if (n > 0) small(n, her);
  return out.join(' ');
}

const _order = {
  'ноль': 'нулев', 'один': 'перв', 'два': 'втор', 'три': 'трет', //
  'четыре': 'четверт', 'пять': 'пят', 'шесть': 'шест', 'семь': 'седьм',
  'восемь': 'восьм', 'девять': 'девят', 'сорок': 'сороков',
  'девяносто': 'девяност', 'сто': 'сот', 'двести': 'двухсот',
  'триста': 'трехсот', 'четыреста': 'четырехсот', 'тысяча': 'тысячн',
  'пятьдесят': 'пятидесят', 'шестьдесят': 'шестидесят',
  'семьдесят': 'семидесят', 'восемьдесят': 'восьмидесят',
};

/// «тысяча девятьсот девяносто пятом»; [end] is that of «пятый».
String _ordinal(int n, String end) {
  final w = numberWords(n).split(' ');
  final last = w.removeLast();
  final String stem;
  if (_order[last] case final s?) {
    stem = s;
  } else if (last.startsWith('тысяч')) {
    // 2000: «двухтысячн».
    final k = switch (w.join(' ')) {
      'две' => 'двух',
      'три' => 'трех',
      _ => '',
    };
    if (k.isNotEmpty) w.clear();
    stem = '$kтысячн';
  } else if (last.endsWith('сот')) {
    stem = last.replaceFirst('ьсот', 'исот');
  } else {
    stem = last.replaceFirst(RegExp(r'ь$'), '');
  }
  final soft = stem == 'трет';
  final e = soft
      ? const {
          'ый': 'ий',
          'ого': 'ьего',
          'ому': 'ьему',
          'ом': 'ьем',
          'ым': 'ьим',
          'ая': 'ья',
          'ой': 'ьей',
          'ую': 'ью',
          'ое': 'ье',
        }[end]!
      : end == 'ый' &&
            const {'втор', 'шест', 'седьм', 'восьм', 'сороков'}.contains(stem)
      ? 'ой'
      : end;
  return [...w, '$stem$e'].join(' ');
}

/// Women's words after a number: «две минуты».
final _herWord = RegExp(
  r'^(?:минут|секунд|недел|штук|девуш|девоч|женщин|книг|ног|рук|стран|'
  r'тысяч|копе|улиц|комнат|част|глав|сери|ноч|чашк|бутыл|сестр|подруг|'
  r'пар|кошк|собак|маш|ступен|попыт|кварти|тарел|буты|роз|свеч|слез)',
);

const _short = {
  r'т\.\s?д\.': 'так далее', r'т\.\s?п\.': 'тому подобное', //
  r'т\.\s?е\.': 'то есть', r'т\.\s?к\.': 'так как', r'др\.': 'другие',
  r'ул\.': 'улица', r'стр\.': 'страница', r'руб\.': 'рублей',
  r'мин\.': 'минут', r'сек\.': 'секунд', r'км': 'километров',
  r'тыс\.': 'тысяч', r'млн\.?': 'миллионов', r'млрд\.?': 'миллиардов',
  r'проф\.': 'профессор', r'им\.': 'имени', r'т\.\s?н\.': 'так называемый',
  r'кг': 'килограммов', r'см': 'сантиметров', r'напр\.': 'например',
};
final _shorts = [
  for (final MapEntry(:key, :value) in _short.entries)
    (
      RegExp(
        key.endsWith('.') ? '(?<![\\p{L}])$key' : '(?<=\\d\\s?)$key(?!\\p{L})',
        unicode: true,
      ),
      value,
    ),
];

/// Short words shouted in capitals, and shortenings said as words.
const _loud = {
  'да', 'нет', 'не', 'ну', 'что', 'как', 'где', 'кто', 'вот', 'там', 'тут', //
  'ты', 'вы', 'мы', 'он', 'она', 'оно', 'они', 'мой', 'моя', 'мне', 'все',
  'всё', 'это', 'эй', 'ой', 'ах', 'эх', 'ух', 'ага', 'но', 'на', 'за', 'из',
  'под', 'или', 'для', 'вас', 'нас', 'тебя', 'его', 'раз', 'так',
  'вуз', 'егэ', 'огэ', 'no', 'yes', 'бей', 'иди', 'сам', 'сама',
};

/// Latin shortenings the voice stumbles at, games' ones too.
const _latin = {
  'vip': 'вип', 'ok': 'окей', 'hp': 'эйч пи', 'mp': 'эм пи', //
  'lvl': 'левел', 'xp': 'икс пи', 'exp': 'экспа', 'qr': 'кью ар',
  'npc': 'эн пи си', 'sss': 'эс эс эс', 'ss': 'эс эс',
};
final _latinRe = RegExp(
  '(?<![\\p{L}])(?:${_latin.keys.join('|')})(?![\\p{L}])',
  unicode: true,
  caseSensitive: false,
);

const _titled = {
  'г-н': 'господин', 'г-на': 'господина', 'г-ну': 'господину', //
  'г-жа': 'госпожа', 'г-жи': 'госпожи', 'г-же': 'госпоже',
  'д-р': 'доктор', 'д-ра': 'доктора', 'б-р': 'бульвар', 'р-н': 'район',
};
final _titledRe = RegExp(
  '(?<![\\p{L}-])(?:${_titled.keys.join('|')})(?![\\p{L}-])',
  unicode: true,
  caseSensitive: false,
);

/// Emoji, hearts, notes, arrows: not said.
final _marks = RegExp(
  r'[\u{1F000}-\u{1FAFF}\u{2190}-\u{21FF}\u{2300}-\u{27BF}\u{2B00}-\u{2BFF}'
  r'\u{FE00}-\u{FE0F}\u{200B}-\u{200F}\u{2060}\u{FEFF}~^_*#=|\\/<>{}©®™`]+',
  unicode: true,
);

/// [words] is what the user put right: how it is written → how to say it.
String sayable(String text, [Map<String, String> words = const {}]) {
  var t = text;
  for (final MapEntry(:key, :value) in words.entries) {
    if (key.isEmpty) continue;
    t = t.replaceAllMapped(
      RegExp(
        // «айзен*»: with any ending, which stays.
        key.endsWith('*')
            ? '(?<![\\p{L}\\p{N}])'
                  '${RegExp.escape(key.substring(0, key.length - 1))}'
                  '(\\p{L}{0,4})(?![\\p{L}\\p{N}])'
            : '(?<![\\p{L}\\p{N}])${RegExp.escape(key)}()(?![\\p{L}\\p{N}])',
        unicode: true,
        caseSensitive: false,
      ),
      (m) => '$value${m[1]}',
    );
  }
  // «М-м-м», «а-ах» are said as one sound, not by letters.
  t = t.replaceAllMapped(
    RegExp(
      r'(?<![\p{L}-])(\p{L})(?:-\1)+(?=\p{L}{0,2}(?![\p{L}-]))',
      unicode: true,
      caseSensitive: false,
    ),
    (m) => m[0]!.replaceAll('-', ''),
  );
  t = t.replaceAllMapped(_latinRe, (m) => _latin[m[0]!.toLowerCase()]!);
  t = t.replaceAllMapped(_titledRe, (m) => _titled[m[0]!.toLowerCase()]!);
  for (final (re, w) in _shorts) {
    t = t.replaceAllMapped(re, (m) {
      // The full stop of the sentence was that of the shortening.
      final end = m.end == t.length && m[0]!.endsWith('.');
      return end ? '$w.' : w;
    });
  }
  t = t
      .replaceAll('№', ' номер ')
      .replaceAll('&', ' и ')
      .replaceAllMapped(RegExp(r'(\d)\s?%'), (m) => '${m[1]} процентов')
      // 12 000 and 12.000 are one number.
      .replaceAllMapped(
        RegExp(r'(?<!\d)(\d{1,3})((?:[ \u00A0]\d{3})+)(?!\d)'),
        (m) => '${m[1]}${m[2]!.replaceAll(RegExp(r'\D'), '')}',
      )
      .replaceAllMapped(RegExp(r'(?<!\d)([01]?\d|2[0-3]):([0-5]\d)(?!\d)'), (
        m,
      ) {
        final min = int.parse(m[2]!);
        return '${numberWords(int.parse(m[1]!))} '
            '${min == 0
                ? 'ровно'
                : min < 10
                ? 'ноль ${numberWords(min)}'
                : numberWords(min)}';
      })
      .replaceAllMapped(
        RegExp(
          r'(\d{1,9})-?(ый|ий|ой|го|му|ом|ая|ую|ое|я|й|м|е)(?!\p{L})',
          unicode: true,
        ),
        (m) => _ordinal(int.parse(m[1]!), switch (m[2]!) {
          'го' => 'ого',
          'му' => 'ому',
          'ом' || 'м' => 'ом',
          'ая' || 'я' => 'ая',
          'ую' => 'ую',
          'ое' || 'е' => 'ое',
          _ => 'ый',
        }),
      )
      .replaceAllMapped(
        RegExp(
          r'(?<!\d)([12]\d{3})\s?(году|года|годом|год|г\.)(?!\p{L})',
          unicode: true,
        ),
        (m) {
          final (end, w) = switch (m[2]!) {
            'году' => ('ом', 'году'),
            'года' => ('ого', 'года'),
            'годом' => ('ым', 'годом'),
            _ => ('ый', 'год'),
          };
          return '${_ordinal(int.parse(m[1]!), end)} $w';
        },
      )
      .replaceAllMapped(
        RegExp(r'(\d+)[.,](\d{1,3})(?!\d)'),
        (m) => '${m[1]} и ${m[2]}',
      )
      .replaceAllMapped(RegExp(r'\d+'), (m) {
        final d = m[0]!;
        // A long number (a phone) or one with a zero first: by digits.
        if (d.length > 9 || d.length > 1 && d.startsWith('0')) {
          return d.split('').map((x) => _ones[int.parse(x)]).join(' ');
        }
        final after = m.input.substring(m.end).trimLeft().toLowerCase();
        return numberWords(int.parse(d), her: _herWord.hasMatch(after));
      })
      .replaceAll(_marks, ' ')
      .replaceAll(RegExp(r'[\[\]«»“”„"]'), '')
      .replaceAll('…', '...')
      .replaceAll(RegExp(r'\s*[—–−]\s*|\s+-\s+'), ' - ')
      // «Стооой!!!!» — a letter or a mark many times over.
      .replaceAllMapped(
        RegExp(r'(\p{L})\1{3,}', unicode: true),
        (m) => m[1]! * 3,
      )
      .replaceAllMapped(RegExp(r'([!?])[!?]{2,}'), (m) => m[1]!)
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAllMapped(RegExp(r'\s+([,.!?;:])'), (m) => m[1]!)
      .trim();
  // «СТОЙ» is said as a word, not by letters.
  t = t.replaceAllMapped(
    RegExp(r'(?<!\p{L})\p{Lu}{2,}(?!\p{L})', unicode: true),
    (m) {
      final w = m[0]!, l = w.toLowerCase();
      // Letters with no vowel among them (ФБР) the voice spells itself.
      final word =
          _loud.contains(l) ||
          w.length > 3 && RegExp('[аеёиоуыэюяaeiouy]').hasMatch(l);
      return word ? w[0] + l.substring(1) : w;
    },
  );
  return RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(t) ? t : '';
}

/// Cuts [text] into pieces to be said one after another: whole sentences,
/// a very long one at its commas. (from, to) in [text].
List<(int, int)> sayPieces(String text, {int max = 180}) {
  final out = <(int, int)>[];
  void add(int a, int b) {
    while (a < b && text[a].trim().isEmpty) {
      a++;
    }
    while (b > a && text[b - 1].trim().isEmpty) {
      b--;
    }
    if (a < b) out.add((a, b));
  }

  void long(int a, int b) {
    while (b - a > max) {
      final s = text.substring(a, a + max);
      var cut = s.lastIndexOf(RegExp(r'[,;:—]\s'));
      if (cut < max ~/ 4) cut = s.lastIndexOf(' ') - 1;
      if (cut < 1) cut = max - 1;
      add(a, a + cut + 1);
      a += cut + 1;
    }
    add(a, b);
  }

  var from = 0, at = 0;
  for (final m in RegExp(
    r'(?<!(?<!\p{L})\p{L})[.!?…]+["»”)]*\s+(?=[^\p{Ll}])',
    unicode: true,
  ).allMatches(text)) {
    // Short sentences go together: said alone they sound cut off.
    if (m.end - from > max && at > from) {
      long(from, at);
      from = at;
    }
    if (m.end - from >= 40) {
      long(from, m.end);
      from = m.end;
    }
    at = m.end;
  }
  long(from, text.length);
  return out;
}
