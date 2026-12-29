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
