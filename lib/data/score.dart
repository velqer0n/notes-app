/// «Разметка»: a text beside a story that says how it is to be read — who,
/// in what manner, with what pause, what sounds where. Written by hand or by
/// another program; a line is tied to the first words of a phrase, so that
/// correcting the story elsewhere does not break it.
///
///     #разметка 1
///     @Гульнур: голос=Марта, высота=ниже, темп=медленно
///     #часть: День первый
///     «На колени» | кто=Гульнур | манера=приказ | пауза=1.5
///     «Замычал» | состояние=кляп начать
library;

/// How one takes part in the whole story.
class ScoreRole {
  /// Its number in the text, from 1.
  final int at;
  final String name;
  final String? voice;
  final double? pitch, speed;
  const ScoreRole(this.name, {this.at = 0, this.voice, this.pitch, this.speed});
}

/// Something that lasts from one phrase to another, or sounds once.
class ScoreCue {
  /// «фон», «состояние», «звук».
  final String kind;
  final String name;

  /// 1–3.
  final int level;

  /// True — begins, false — ends, null — once.
  final bool? on;

  /// Once: before the phrase, not after it.
  final bool before;

  /// Whose state it is: «кляп Жасуля начать»; '' — of who speaks there.
  final String whose;
  const ScoreCue(
    this.kind,
    this.name, {
    this.level = 2,
    this.on,
    this.before = false,
    this.whose = '',
  });
}

/// Phrases said earlier, heard again (a recording played in a car).
class ScoreRepeat {
  /// '' — the same part.
  final String part;
  final List<String> quotes;
  final String through;
  final bool before;
  const ScoreRepeat(
    this.part,
    this.quotes, {
    this.through = '',
    this.before = false,
  });
}

class ScoreLine {
  /// Its number in the text, from 1.
  final int at;
  final String part;
  final String quote;
  final String? who, manner, voice, place;

  /// Silence after the phrase, seconds.
  final double? pause;
  final List<ScoreCue> cues;
  final ScoreRepeat? repeat;
  const ScoreLine({
    required this.at,
    required this.part,
    required this.quote,
    this.who,
    this.manner,
    this.voice,
    this.place,
    this.pause,
    this.cues = const [],
    this.repeat,
  });
}

/// What is wrong in it: (the line's number, in words).
typedef ScoreTrouble = (int, String);

class Score {
  final List<ScoreRole> roles;
  final List<ScoreLine> lines;
  final List<ScoreTrouble> troubles;
  const Score(this.roles, this.lines, this.troubles);
}

const scoreStates = ['кляп', 'повязка'];

final _quote = RegExp('[«"“„]([^»"”“]+)[»"”“]');

double? _number(String s) =>
    double.tryParse(s.replaceAll(',', '.').replaceAll(RegExp('[сc]\$'), ''));

double? _turn(String s, Map<String, double> words) {
  final w = words[s.toLowerCase().replaceAll('ё', 'е')];
  if (w != null) return w;
  final n = _number(s);
  return n?.clamp(0.5, 2);
}

const _pitch = {
  'намного ниже': 0.84,
  'ниже': 0.92,
  'обычно': 1.0,
  'выше': 1.08,
  'намного выше': 1.16,
};
const _speed = {
  'очень медленно': 0.8,
  'медленно': 0.9,
  'обычно': 1.0,
  'быстро': 1.12,
  'очень быстро': 1.25,
};

/// Reads the text; what is not understood is told, the rest works.
Score readScore(String text) {
  final roles = <ScoreRole>[];
  final lines = <ScoreLine>[];
  final bad = <ScoreTrouble>[];
  var part = '';
  final all = text.replaceAll('\r', '').split('\n');
  for (var i = 0; i < all.length; i++) {
    final at = i + 1;
    final l = all[i].trim();
    if (l.isEmpty || l.startsWith('//') || l.startsWith('```')) continue;
    if (l.startsWith('#')) {
      final m = RegExp(
        r'^#+\s*часть\s*:?\s*(.*)$',
        caseSensitive: false,
      ).firstMatch(l);
      if (m != null) part = m[1]!.trim();
      continue;
    }
    if (l.startsWith('@')) {
      final colon = l.indexOf(':');
      final name = (colon < 0 ? l.substring(1) : l.substring(1, colon)).trim();
      if (name.isEmpty) {
        bad.add((at, 'После @ нет имени'));
        continue;
      }
      String? voice;
      double? pitch, speed;
      for (final f in (colon < 0 ? '' : l.substring(colon + 1)).split(
        // Not the comma of «0,9».
        RegExp(r',(?!\d)'),
      )) {
        if (f.trim().isEmpty) continue;
        final (k, v) = _pair(f);
        switch (k) {
          case 'голос':
            voice = v;
          case 'высота':
            pitch = _turn(v, _pitch);
            if (pitch == null) bad.add((at, 'Не понял высоту «$v»'));
          case 'темп' || 'скорость':
            speed = _turn(v, _speed);
            if (speed == null) bad.add((at, 'Не понял темп «$v»'));
          default:
            bad.add((at, 'Не знаю «${f.trim()}»'));
        }
      }
      roles.add(
        ScoreRole(name, at: at, voice: voice, pitch: pitch, speed: speed),
      );
      continue;
    }
    final fields = l.split('|');
    final quote = _quote.firstMatch(fields.first)?[1] ?? fields.first.trim();
    if (_words(quote).isEmpty || fields.length < 2) {
      bad.add((at, 'Строка без слов фразы или без указаний'));
      continue;
    }
    String? who, manner, voice, place;
    double? pause;
    final cues = <ScoreCue>[];
    ScoreRepeat? repeat;
    for (final f in fields.skip(1)) {
      if (f.trim().isEmpty) continue;
      final (k, v) = _pair(f);
      switch (k) {
        case 'кто':
          who = v;
        case 'манера':
          manner = v.toLowerCase();
        case 'голос':
          voice = v;
        case 'место':
          place = v.toLowerCase();
        case 'пауза':
          pause = _number(v)?.clamp(0, 10).toDouble();
          if (pause == null) bad.add((at, 'Не понял паузу «$v»'));
        case 'фон' || 'состояние':
          final w = v.split(RegExp(r'\s+'));
          final on = switch (w.last.toLowerCase()) {
            'начать' || 'старт' => true,
            'стоп' || 'конец' => false,
            _ => null,
          };
          final rest = [...on == null ? w : w.sublist(0, w.length - 1)];
          var whose = '';
          if (k == 'состояние' && rest.length > 1) {
            final i = rest.indexWhere(
              (x) => scoreStates.contains(x.toLowerCase()),
            );
            if (i >= 0) {
              final state = rest.removeAt(i);
              whose = rest.join(' ');
              rest
                ..clear()
                ..add(state);
            }
          }
          final (name, level) = _level(rest.join(' ').toLowerCase());
          if (on == null || name.isEmpty) {
            bad.add((at, 'У «$k» нужно «начать» или «стоп»'));
          } else if (k == 'состояние' && !scoreStates.contains(name)) {
            bad.add((at, 'Не знаю состояние «$name»'));
          } else {
            cues.add(ScoreCue(k, name, level: level, on: on, whose: whose));
          }
        case 'звук':
          final (rest, before) = _side(v.toLowerCase());
          final (name, level) = _level(rest);
          cues.add(ScoreCue(k, name, level: level, before: before));
        case 'повтор':
          final (rest, before) = _side(v);
          final through = RegExp(r'через\s*=\s*([^\s|]+)').firstMatch(rest);
          final head = rest.substring(0, rest.indexOf(RegExp('[«"“„]|\$')));
          final quotes = [for (final m in _quote.allMatches(rest)) m[1]!];
          if (quotes.isEmpty) {
            bad.add((at, 'В повторе нет слов в кавычках'));
          } else {
            repeat = ScoreRepeat(
              head.replaceAll(':', '').trim(),
              quotes,
              through: through?[1] ?? '',
              before: before,
            );
          }
        default:
          bad.add((at, 'Не знаю «${f.trim()}»'));
      }
    }
    lines.add(
      ScoreLine(
        at: at,
        part: part,
        quote: quote,
        who: who,
        manner: manner,
        voice: voice,
        place: place,
        pause: pause,
        cues: cues,
        repeat: repeat,
      ),
    );
  }
  return Score(roles, lines, bad);
}

(String, String) _pair(String f) {
  final eq = f.indexOf('=');
  return eq < 0
      ? (f.trim().toLowerCase(), '')
      : (f.substring(0, eq).trim().toLowerCase(), f.substring(eq + 1).trim());
}

/// «гудение:3» → the name and how strong.
(String, int) _level(String s) {
  final m = RegExp(r'^(.*?)\s*:\s*(\d+)$').firstMatch(s.trim());
  return m == null ? (s.trim(), 2) : (m[1]!, int.parse(m[2]!).clamp(1, 3));
}

/// «… до» — before the phrase, «… после» — after it.
(String, bool) _side(String s) {
  final m = RegExp(r'\s+(до|после)$').firstMatch(s);
  return m == null ? (s, false) : (s.substring(0, m.start), m[1] == 'до');
}

final _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);

String _plain(String s) => s.toLowerCase().replaceAll('ё', 'е');
List<String> _words(String s) => [
  for (final m in _word.allMatches(_plain(s))) m[0]!,
];

final _next = RegExp(r'[.!?…]["»”)]*\s+');

/// Short sentences are said in one breath; where a line of the score speaks
/// of one of them, it is said by itself. [quotes] — of the score's lines.
List<(int from, int to)> cutAtQuotes(
  String text,
  List<(int from, int to)> pieces,
  List<List<String>> quotes,
) {
  if (quotes.isEmpty) return pieces;
  final out = <(int, int)>[];
  for (final (from, to) in pieces) {
    var at = from;
    for (final m in _next.allMatches(text.substring(from, to))) {
      final start = from + m.end;
      if (start >= to) break;
      final w = _words(text.substring(start));
      if (quotes.any(
        (q) =>
            q.length <= w.length &&
            [for (var i = 0; i < q.length; i++) q[i] == w[i]].every((x) => x),
      )) {
        out.add((at, start));
        at = start;
      }
    }
    out.add((at, to));
  }
  return out;
}

/// The words of what the lines of [text] speak of.
List<List<String>> scoreQuotes(String text) => [
  for (final l in readScore(text).lines) _words(l.quote),
];

/// Where each line of the score falls: index of a phrase → its lines, in
/// order. [phrases] — (the part's number, the words of it as written).
///
/// Lines go in the order of the text, each looked for after the one found
/// before it: the same words may be said many times.
(Map<int, List<ScoreLine>>, List<ScoreTrouble>) placeScore(
  Score score,
  List<(int part, String text)> phrases,
  List<String> partNames,
) {
  final out = <int, List<ScoreLine>>{};
  final bad = [...score.troubles];
  // Every word of the story with the phrase it is in.
  final words = <String>[], owner = <int>[];
  final from = <int, int>{}, to = <int, int>{};
  for (var i = 0; i < phrases.length; i++) {
    final (part, text) = phrases[i];
    from.putIfAbsent(part, () => words.length);
    for (final w in _words(text)) {
      words.add(w);
      owner.add(i);
    }
    to[part] = words.length;
  }
  int find(List<String> what, int a, int b) {
    for (var i = a; i + what.length <= b; i++) {
      var k = 0;
      while (k < what.length && words[i + k] == what[k]) {
        k++;
      }
      if (k == what.length) return i;
    }
    return -1;
  }

  final names = [for (final n in partNames) _words(n).join(' ')];
  final cursor = <int, int>{};
  final lost = <String>{};
  for (final l in score.lines) {
    var part = 0;
    if (l.part.isNotEmpty) {
      final want = _words(l.part).join(' ');
      part = names.indexOf(want);
      if (part < 0) {
        final n = int.tryParse(want);
        if (n != null && n >= 1 && n <= names.length) part = n - 1;
      }
      if (part < 0) {
        if (lost.add(want)) bad.add((l.at, 'Нет части «${l.part}»'));
        continue;
      }
    }
    final a = from[part] ?? 0, b = to[part] ?? 0;
    final what = _words(l.quote);
    // The same phrase may be named by two lines running.
    final i = find(what, cursor[part] ?? a, b);
    if (i < 0) {
      bad.add((
        l.at,
        find(what, a, b) < 0
            ? 'Нет таких слов: «${l.quote}»'
            : 'Стоит не по порядку: «${l.quote}»',
      ));
      continue;
    }
    cursor[part] = i + 1;
    (out[owner[i]] ??= []).add(l);
  }
  bad.sort((a, b) => a.$1.compareTo(b.$1));
  return (out, bad);
}

/// Which states hold at each phrase; all end with the part.
List<Set<String>> statesOf(
  Map<int, List<ScoreLine>> placed,
  List<(int part, String text)> phrases,
) {
  final out = <Set<String>>[];
  final now = <String>{};
  for (var i = 0; i < phrases.length; i++) {
    if (i > 0 && phrases[i].$1 != phrases[i - 1].$1) now.clear();
    for (final l in placed[i] ?? const <ScoreLine>[]) {
      for (final c in l.cues) {
        if (c.kind != 'состояние') continue;
        c.on! ? now.add(c.name) : now.remove(c.name);
      }
    }
    out.add({...now});
  }
  return out;
}
