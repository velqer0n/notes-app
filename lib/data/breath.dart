/// How a phrase is given to the voice: cut where a reader takes a breath,
/// with the stress marked. The network runs over commas and loses words
/// after «...», and guesses the stress of rarer words.
library;

import 'speech.dart' show Ordinary;

/// Said in one go, then silence of [gap] seconds.
typedef Breath = ({String say, double gap});

/// After a comma these go on with no breath: «знать, какая ты».
const _goesOn = {
  'что', 'чтобы', 'чтоб', 'как', 'какой', 'какая', 'какое', 'какие', 'каких', //
  'какую', 'который', 'которая', 'которое', 'которые', 'которого', 'которой',
  'которую', 'которых', 'которым', 'котором', 'которому', 'которыми', 'где',
  'куда', 'откуда', 'чем', 'кто', 'кого', 'кому', 'зачем', 'почему',
  'сколько', 'ли', 'чей', 'чья', 'пожалуйста', 'будто', 'словно',
};

final _stop = RegExp(
  r'(?:\.{2,}|…)[!?]*[»")]*(?=\s|$)|[.!?]+[»")]*(?=\s)|[;:](?=\s)|'
  r'\s[—–-](?=\s)|,(?:\s[—–-])?(?=\s)',
);
final _letters = RegExp(r'[а-яёa-z]', caseSensitive: false);
final _word = RegExp(r'[а-яёА-ЯЁ]+');

int _size(String s) => _letters.allMatches(s).length;

List<Breath> breathsOf(String say) {
  final out = <Breath>[];
  var from = 0;
  void take(int to, double gap) {
    final s = say.substring(from, to).trim();
    from = to;
    if (_size(s) == 0) {
      if (out.isNotEmpty && gap > out.last.gap) {
        out.add((say: out.removeLast().say, gap: gap));
      }
      return;
    }
    out.add((say: _tidy(s), gap: gap));
  }

  for (final m in _stop.allMatches(say)) {
    final mark = m[0]!.trim();
    final rest = say.substring(m.end);
    if (_size(rest) == 0) continue;
    if (mark.startsWith(',')) {
      final next = _word.firstMatch(rest)?[0]?.toLowerCase();
      if (_goesOn.contains(next)) continue;
      final left = _size(say.substring(from, m.start));
      // «Да, да», «Ну, иди» are one breath; «Запомни, шваль, я-то» is not.
      if (left < 5 || _size(rest) < 5) continue;
    }
    take(m.end, switch (mark[0]) {
      ',' => mark.length > 1 ? 0.24 : 0.17,
      ';' || ':' => 0.3,
      '—' || '–' || '-' => 0.22,
      '…' => 0.45,
      '.' when mark.startsWith('..') => 0.45,
      _ => 0.35,
    });
  }
  take(say.length, 0);
  return out;
}

/// No «...» is left at the ends, a dash hanging there means nothing.
String _tidy(String s) => s
    .replaceAll(RegExp(r'^[\s—–-]+(?=\S)'), '')
    .replaceAll(RegExp(r'\s*[—–]\s*$|\s+-\s*$'), ',')
    .replaceAll(RegExp(r',,$'), ',')
    .replaceAll(RegExp(r'\.{2,}|…'), '.')
    .replaceAll(RegExp(r'^[.,]\s*|(?<=[!?])\.'), '')
    .trim();

const _vowels = 'аеёиоуыэюя';

/// «ве́жливая»: a mark over the vowel the dictionary gives. Words with «ё»,
/// of one vowel, already marked or written two ways stay as they are.
String stressed(String s, Ordinary? words) {
  if (words == null) return s;
  return s.replaceAllMapped(_word, (m) {
    final w = m[0]!;
    if (m.end < s.length && s[m.end] == '\u0301') return w;
    final low = w.toLowerCase();
    if (low.contains('ё')) return w;
    final n = words.stress(low);
    if (n == null) return w;
    var k = 0;
    for (var i = 0; i < low.length; i++) {
      if (!_vowels.contains(low[i])) continue;
      if (k++ == n) {
        return '${w.substring(0, i + 1)}\u0301${w.substring(i + 1)}';
      }
    }
    return w;
  });
}
