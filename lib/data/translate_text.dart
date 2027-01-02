/// Between which languages the app translates, and how a text is handed to
/// a translator.
library;

const translateLangs = <String, String>{
  'ru': 'Русский',
  'en': 'Английский',
  'ja': 'Японский',
  'zh': 'Китайский',
};

/// The language [text] is written in, by its letters; null: none of ours.
String? guessLang(String text) {
  var ru = 0, en = 0, kana = 0, han = 0;
  for (final c in text.runes) {
    if (c >= 0x400 && c <= 0x4ff) {
      ru++;
    } else if ((c | 0x20) >= 0x61 && (c | 0x20) <= 0x7a) {
      en++;
    } else if (c >= 0x3040 && c <= 0x30ff || c >= 0xff66 && c <= 0xff9d) {
      kana++;
    } else if (c >= 0x3400 && c <= 0x9fff) {
      han++;
    }
  }
  // Two signs of kana or Han say as much as a word of letters.
  final east = (kana + han) * 3;
  if (ru + en + east == 0) return null;
  if (east >= ru && east >= en) {
    // Japanese is never long without kana, Chinese has none.
    return kana * 12 >= han ? (kana == 0 ? 'zh' : 'ja') : 'zh';
  }
  return ru >= en ? 'ru' : 'en';
}

/// A pair of languages for [text]: what it is written in, whatever was
/// chosen. When that is the one it goes into, they change places.
/// [had]: the guess for the text before; what was chosen by hand after it
/// stays until the writing is another.
({String? from, String to}) langsFor(
  String text,
  String? from,
  String to, {
  String? had,
}) {
  final g = guessLang(text);
  if (g == null || g == had && from != null) return (from: from, to: to);
  // Without kana Japanese looks like Chinese.
  if (g == 'zh' && from == 'ja' && to != 'ja') return (from: from, to: to);
  if (g != to) return (from: from == null ? null : g, to: to);
  final other = from != null && from != g
      ? from
      : g == 'ru'
      ? 'en'
      : 'ru';
  return (from: from == null ? null : g, to: other);
}

/// Translates [text] line by line, empty lines stay in their places.
/// Lines all in capitals (comics are written so) are given as a sentence:
/// networks take a shout for names.
Future<String> translateText(
  String text,
  Future<List<String>> Function(List<String> lines) by,
) async {
  final lines = text.replaceAll('\r\n', '\n').split('\n');
  final at = [
    for (final (i, l) in lines.indexed)
      if (l.trim().isNotEmpty) i,
  ];
  if (at.isEmpty) return '';
  final done = await by([for (final i in at) calmCapitals(lines[i].trim())]);
  for (final (k, i) in at.indexed) {
    final own = _dash.hasMatch(lines[i].trimLeft());
    final r = done[k].trim();
    lines[i] = own ? r : r.replaceFirst(_dash, '');
  }
  return lines.join('\n').trim();
}

final _dash = RegExp(r'^[-–—]\s+');

/// «NOW THAT'S IT. OK?» → «Now that's it. Ok?»; anything else as it is.
String calmCapitals(String s) {
  final letters = RegExp(r'\p{L}', unicode: true).allMatches(s).length;
  if (letters < 6 || s != s.toUpperCase() || s == s.toLowerCase()) return s;
  final low = s.toLowerCase().replaceAllMapped(
    RegExp(r'(^|[.!?…]\s+)(\p{L})', unicode: true),
    (m) => '${m[1]}${m[2]!.toUpperCase()}',
  );
  return low.replaceAll(RegExp(r"\bi(?=\b|')"), 'I');
}

/// One line of the history.
class Translated {
  final String from, to, text, result;
  final int at;
  const Translated(this.from, this.to, this.text, this.result, this.at);

  Map<String, dynamic> toJson() => {
    'f': from,
    't': to,
    's': text,
    'r': result,
    'a': at,
  };
  static Translated? fromJson(Object? j) => switch (j) {
    {
      'f': final String f,
      't': final String t,
      's': final String s,
      'r': final String r,
      'a': final int a,
    } =>
      Translated(f, t, s, r, a),
    _ => null,
  };
}

/// How many translations are kept.
const translatedKept = 100;

/// [l] with [x] first; the same text into the same language is not twice.
List<Translated> withTranslated(List<Translated> l, Translated x) => [
  x,
  for (final o in l)
    if (o.text != x.text || o.to != x.to) o,
].take(translatedKept).toList();

// ----------------------------------------------------------- the smart one

const _english = {
  'ru': 'Russian',
  'en': 'English',
  'ja': 'Japanese',
  'zh': 'Simplified Chinese',
};

/// What the smart translator is asked: numbered lines in, the same numbers
/// out, so that none is lost or moved.
String smartPrompt(
  List<String> lines,
  String from,
  String to, {
  bool comic = false,
  List<(String, String)> names = const [],
}) =>
    'Translate ${comic ? 'the speech bubbles of one comic page' : 'the text'} '
    'from ${_english[from] ?? from} into ${_english[to] ?? to}, in order. '
    '${comic ? 'Natural spoken dialogue, keep' : 'Keep'} the exact meaning '
    'and who does what'
    '${comic && to == 'ru' ? '; friends say "ты" in Russian' : ''}. '
    'Keep the numbers, one line each, output only the translation.\n'
    '${_namesIn(lines, names)}\n'
    '${[for (final (i, l) in lines.indexed) '${i + 1}. $l'].join('\n')}';

/// Those of [names] that stand in [lines], for the prompt.
String _namesIn(List<String> lines, List<(String, String)> names) {
  final all = lines.join('\n').toLowerCase();
  final l = [
    for (final (a, b) in names)
      if (a.trim().isNotEmpty && all.contains(a.trim().toLowerCase()))
        '${a.trim()} = $b',
  ];
  return l.isEmpty ? '' : 'Say names so: ${l.take(30).join('; ')}.\n';
}

/// The lines of its answer by their numbers; null for one that is not there.
List<String?> smartAnswer(String said, int count) {
  final got = <int, String>{};
  for (final m in RegExp(
    r'^[ \t*]*(\d+)[.)][ \t*]*(.+?)[ \t\r]*$',
    multiLine: true,
  ).allMatches(said)) {
    got.putIfAbsent(int.tryParse(m[1]!) ?? 0, () => m[2]!);
  }
  // One line alone may come without its number.
  if (count == 1 && got.isEmpty) {
    final s = said.trim();
    return [s.isEmpty || s.contains('\n') ? null : s];
  }
  return [for (var i = 1; i <= count; i++) got[i]];
}

/// What the one taught on subtitles is told beforehand, in the words it was
/// taught with.
String talkSystem(
  List<String> lines,
  String from,
  String to, {
  bool comic = false,
  List<(String, String)> names = const [],
}) {
  final n = _namesIn(lines, names).trim();
  return 'TASK: Translate ${_english[from] ?? from} '
      '${comic ? 'subtitles ' : ''}into ${_english[to] ?? to}.\n'
      '${n.isEmpty ? '' : 'RULES: $n\n'}'
      'STYLE: ${comic ? 'friendly' : 'neutral'}.\n'
      'Translate only CURRENT_SOURCE. PREVIOUS_SOURCE and '
      'PREVIOUS_TRANSLATION are context only. Preserve meaning, tone, slang, '
      'profanity, uncertainty, repetitions and incomplete speech. Return only '
      'the final translation without labels or commentary.';
}

/// What the one of Yandex was taught to go on from.
String yandexPrompt(List<String> lines) =>
    'Переведи с английского на русский:\n${lines.join('\n')}\n';

/// Line [at] of [lines], after up to three before it that were said already
/// ([done]).
String talkPrompt(List<String> lines, List<String?> done, int at) {
  final from = at < 3 ? 0 : at - 3;
  final before = [
    for (var i = from; i < at; i++)
      if (done[i] != null && lines[i].length <= 300) i,
  ];
  return '${before.isEmpty ? '' : '[PREVIOUS_SOURCE]\n'
                '${[for (final i in before) lines[i]].join('\n')}\n\n'
                '[PREVIOUS_TRANSLATION]\n'
                '${[for (final i in before) done[i]].join('\n')}\n\n'}'
      '[CURRENT_SOURCE]\n${lines[at]}';
}

/// Its answer on one line; null where there is none.
String? talkAnswer(String said) {
  final s = said
      .replaceAll(RegExp(r'^\s*\[[A-Z_]{6,}\]\s*', multiLine: true), '')
      .replaceAll(RegExp(r'\s*\n\s*'), ' ')
      .trim();
  return s.isEmpty ? null : s;
}

/// [lines] by as many as the model keeps in mind at once.
List<List<String>> smartPieces(List<String> lines, {int most = 1200}) {
  final out = <List<String>>[];
  var size = 0;
  for (final l in lines) {
    // A sign of Chinese or Japanese weighs as three letters.
    final w = l.runes.fold(0, (a, c) => a + (c >= 0x3040 ? 3 : 1));
    if (out.isEmpty || size + w > most || out.last.length >= 25) {
      out.add([]);
      size = 0;
    }
    out.last.add(l);
    size += w;
  }
  return out;
}

/// A long paragraph by its sentences, for the same reason.
List<String> sentencesOf(String s, {int most = 600}) {
  if (s.length <= most) return [s];
  final out = <String>[];
  for (final m in RegExp(
    r'.+?(?:[.!?…]+["»)]*\s+|[。！？]+[」』]*|$)',
  ).allMatches(s)) {
    final x = m[0]!;
    if (out.isNotEmpty && out.last.length + x.length <= most) {
      out.last += x;
    } else {
      out.add(x);
    }
  }
  return [for (final x in out) x.trim()];
}
