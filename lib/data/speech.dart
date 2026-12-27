/// Who says what in a story, to read it aloud by roles.
///
/// People write as they like: «— Стой, — сказала Аки», «-стой, говорит
/// маша», «Аки (зло): Стой», «Стой» in quotes, a run of lines with no
/// names at all. Three looks at the text: who there is ([findPeople]),
/// what of each line is speech and what the author's ([cutLine]), and who
/// speaks where nobody says so (the turns of a dialogue, [_solve]).
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'models.dart';
import 'story.dart';

// ---------------------------------------------------------------- moods

/// How it is said: from «(зло)», «крикнула», «прошептал»…
enum Mood {
  plain(''),
  loud('громко'),
  angry('зло'),
  whisper('шёпотом'),
  sad('грустно'),
  laugh('со смехом'),
  smile('с улыбкой'),
  tired('устало'),
  scared('испуганно'),
  tender('нежно'),
  thought('мысли'),
  // Only by the score («Разметка»).
  order('приказ'),
  threat('угроза'),
  mock('насмешка'),
  praise('похвала'),
  plead('мольба'),
  ask('просьба'),
  shame('стыд'),
  obey('послушание'),
  shiver('дрожь');

  final String label;
  const Mood(this.label);
}

/// «манера=…» of a score: by the beginning of the word.
Mood? mannerOf(String word) {
  final w = word.trim().toLowerCase().replaceAll('ё', 'е');
  for (final (start, m) in const [
    ('обычн', Mood.plain),
    ('громк', Mood.loud),
    ('крик', Mood.loud),
    ('зло', Mood.angry),
    ('зла', Mood.angry),
    ('шепот', Mood.whisper),
    ('груст', Mood.sad),
    ('плач', Mood.sad),
    ('смех', Mood.laugh),
    ('со смех', Mood.laugh),
    ('улыб', Mood.smile),
    ('с улыб', Mood.smile),
    ('устал', Mood.tired),
    ('испуг', Mood.scared),
    ('страх', Mood.scared),
    ('нежн', Mood.tender),
    ('мысл', Mood.thought),
    ('приказ', Mood.order),
    ('властн', Mood.order),
    ('угроз', Mood.threat),
    ('насмеш', Mood.mock),
    ('похвал', Mood.praise),
    ('мольб', Mood.plead),
    ('умоля', Mood.plead),
    ('просьб', Mood.ask),
    ('прос', Mood.ask),
    ('стыд', Mood.shame),
    ('послуш', Mood.obey),
    ('покорн', Mood.obey),
    ('дрож', Mood.shiver),
  ]) {
    if (w.startsWith(start)) return m;
  }
  return null;
}

final _moods = <(Mood, RegExp)>[
  for (final (m, r) in const [
    (Mood.whisper, r'ш[её]пот|шепн|шепч|шепта|вполголоса|еле слышно'),
    (Mood.laugh, r'сме[ёе]тся|смея|смех|хихик|хохо|рассмеш'),
    (Mood.sad, r'груст|печал|плач|плак|всхлип|рыда|сквозь сл[её]з|тоск|горьк'),
    (
      Mood.angry,
      r'\bзл|\bзло|серд|гнев|ярост|рыч|рявк|шип[ие]|огрыз|раздраж|бешен|ругн',
    ),
    (Mood.loud, r'крич|крик|заора|\bор[её]т|\bорал|вопи|громк|воскл|взвизг'),
    (Mood.scared, r'испуг|страх|дрож|паник|ужас|нервн|заика'),
    (Mood.tired, r'устал|вздох|вздых|сонн|зева|вяло|измучен|выдохн'),
    (Mood.tender, r'нежн|ласков|мягк|тепло|успока'),
    (Mood.smile, r'улыб|весел|радост|усмех|ухмыл|игрив|хитр|шут|дразн'),
  ])
    (m, RegExp(r.replaceAll(r'\b', r'(?<!\p{L})'), unicode: true)),
];

Mood moodOf(String words) {
  final w = words.toLowerCase();
  return _moods.where((m) => m.$2.hasMatch(w)).firstOrNull?.$1 ?? Mood.plain;
}

// ---------------------------------------------------------------- people

/// Someone who speaks in the story. Kept in the story itself.
class Person {
  String id;
  String name;

  /// Other names for the same one: «Маша», «Мария», «сестра».
  List<String> also;

  /// A woman's voice; null = not known.
  bool? her;

  /// '' = the voice of the others.
  VoiceRole role;

  /// How many lines, when last looked.
  int lines;

  /// Added by hand: stays though the text has no such name.
  bool own;
  Person({
    required this.id,
    required this.name,
    List<String>? also,
    this.her,
    VoiceRole? role,
    this.lines = 0,
    this.own = false,
  }) : also = also ?? [],
       role = role ?? VoiceRole();

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (also.isNotEmpty) 'also': also,
    if (her != null) 'her': her,
    if (lines > 0) 'n': lines,
    if (own) 'own': true,
    ...role.toJson(),
  };

  static Person? fromJson(Object? j) => j is Map && j['name'] is String
      ? Person(
          id: j['id'] as String? ?? '${j['name']}',
          name: j['name'] as String,
          also: [...?(j['also'] as List?)?.whereType<String>()],
          her: j['her'] as bool?,
          role: VoiceRole.fromJson(j),
          lines: (j['n'] as num?)?.toInt() ?? 0,
          own: j['own'] == true,
        )
      : null;
}

/// A voice and how it is turned: ten voices are few for a big story.
class VoiceRole {
  String voice;
  double speed;
  double pitch;
  VoiceRole([this.voice = '', this.speed = 1, this.pitch = 1]);

  Map<String, dynamic> toJson() => {
    if (voice.isNotEmpty) 'v': voice,
    if (speed != 1) 's': speed,
    if (pitch != 1) 'p': pitch,
  };
  factory VoiceRole.fromJson(Object? j) => j is Map
      ? VoiceRole(
          j['v'] as String? ?? '',
          (j['s'] as num?)?.toDouble() ?? 1,
          (j['p'] as num?)?.toDouble() ?? 1,
        )
      : VoiceRole();
}

/// Marks of who speaks that are not a person's id.
const byAuthor = '*author', byOthers = '*others';

/// «*Не надо*»: what is thought, in a voice of its own.
const byThoughts = '*thoughts';

/// The voices of all those without their own.
const byWomen = '*women';
const byMen = '*men';

/// The voices of a story and what the user put right in it.
class Cast {
  VoiceRole author;

  /// Of the thoughts; without a voice — the author's, only quieter.
  VoiceRole thoughts = VoiceRole();

  /// Everyone without a voice of their own: women (and those of whom it is
  /// not clear) and men.
  VoiceRole women, men;
  List<Person> people;

  /// «Это говорит…»: [lineKey] → a person's id, [byAuthor] or [byOthers].
  Map<String, String> fixes;

  /// «Это не персонаж»: found, but not one.
  Set<String> not;

  /// Where the voices are kept: the story itself, or its folder when they
  /// are common for all its stories (castHome).
  Node? home;

  /// How much each says in this very story.
  Map<String, int> here = const {};

  /// Other voices in some places of this story: place → who → voice. A
  /// place is a part's id, '>id' (from that part on) or '*' (all of it).
  Map<String, Map<String, VoiceRole>> places = {};

  /// Ids of the story's parts, in order.
  List<String> parts = const [];
  Cast({
    VoiceRole? author,
    VoiceRole? women,
    VoiceRole? men,
    List<Person>? people,
    Map<String, String>? fixes,
    Set<String>? not,
  }) : author = author ?? VoiceRole(),
       women = women ?? VoiceRole(),
       men = men ?? VoiceRole(),
       people = people ?? [],
       fixes = fixes ?? {},
       not = not ?? {};

  /// The voices of [n], taken from [home]; what was put right in the lines
  /// and the voices of separate parts are always the story's own.
  factory Cast.of(Node n, [Node? home]) {
    final fixes = {
      for (final MapEntry(:key, :value)
          in ((n.data['castFixes'] as Map?) ?? const {}).entries)
        '$key': '$value',
    };
    return Cast._read((home ?? n).data['cast'], fixes)
      ..home = home
      ..parts = n.isFolder ? const [] : [for (final s in storyParts(n)) s.id]
      ..places = {
        for (final MapEntry(:key, :value)
            in ((n.data['castPlaces'] as Map?) ?? const {}).entries)
          if (value is Map)
            '$key': {
              for (final e in value.entries)
                '${e.key}': VoiceRole.fromJson(e.value),
            },
      };
  }

  factory Cast._read(Object? j, Map<String, String> fixes) {
    if (j is! Map) return Cast(fixes: fixes);
    return Cast(
      author: VoiceRole.fromJson(j['author']),
      women: VoiceRole.fromJson(j['women']),
      men: VoiceRole.fromJson(j['men']),
      people: [
        for (final p in (j['people'] as List?) ?? const []) ?Person.fromJson(p),
      ],
      fixes: fixes,
      not: {...?(j['not'] as List?)?.whereType<String>()},
    )..thoughts = VoiceRole.fromJson(j['thoughts']);
  }

  Map<String, dynamic> toJson() => {
    'author': author.toJson(),
    if (thoughts.voice.isNotEmpty) 'thoughts': thoughts.toJson(),
    'women': women.toJson(),
    'men': men.toJson(),
    'people': [for (final p in people) p.toJson()],
    if (not.isNotEmpty) 'not': [...not],
  };

  void keep(Node n) {
    (home ?? n).data['cast'] = toJson();
    void own(String key, Map<String, dynamic> m) =>
        m.isEmpty ? n.data.remove(key) : n.data[key] = m;
    own('castFixes', {...fixes});
    own('castPlaces', {
      for (final MapEntry(:key, :value) in places.entries)
        if (value.isNotEmpty)
          key: {for (final e in value.entries) e.key: e.value.toJson()},
    });
  }

  /// The place that gives [who] another voice in [part], the nearest one:
  /// the part itself, then «from … on», then the whole story.
  String? placeFor(String who, String part) {
    bool has(String k) => places[k]?.containsKey(who) ?? false;
    if (has(part)) return part;
    for (var i = parts.indexOf(part); i >= 0; i--) {
      if (has('>${parts[i]}')) return '>${parts[i]}';
    }
    return has('*') ? '*' : null;
  }

  /// Gives [who] a voice in [place] ('' = everywhere).
  void give(String who, VoiceRole r, [String place = '']) {
    final c = VoiceRole(r.voice, r.speed, r.pitch);
    if (place.isNotEmpty) {
      (places[place] ??= {})[who] = c;
      return;
    }
    switch (who) {
      case byAuthor:
        author = c;
      case byThoughts:
        thoughts = c;
      case byWomen:
        women = c;
      case byMen:
        men = c;
      default:
        byId(who)?.role = c;
    }
  }

  Person? byId(String? id) => people.where((p) => p.id == id).firstOrNull;

  /// What [who] sounds like; [her] tells of one without a name.
  VoiceRole roleOf(String who, {bool? her, String part = ''}) {
    VoiceRole? at(String who) => places[placeFor(who, part)]?[who];
    if (who == byThoughts) {
      final r = at(who) ?? thoughts;
      if (r.voice.isNotEmpty) return r;
      who = byAuthor;
    }
    if (who == byAuthor) return at(who) ?? author;
    final p = byId(who);
    final own = at(who) ?? p?.role;
    if (own != null && own.voice.isNotEmpty) return own;
    if (who == byMen || (p?.her ?? her) == false) return at(byMen) ?? men;
    return at(byWomen) ?? women;
  }

  /// Takes in those found in the text: what the user chose stays, those
  /// gone from it stay only if something was chosen for them. The ones who
  /// speak most get voices of their own.
  void meet(
    List<Person> found, {
    required List<String> hers,
    List<String>? his,
    bool some = false,
  }) {
    final mine = {for (final p in people) p.id: p};
    final out = <Person>[];
    for (final f in found) {
      final p = mine.remove(f.id);
      if (p == null) {
        out.add(f);
      } else {
        out.add(
          p
            ..lines = some ? math.max(p.lines, f.lines) : f.lines
            ..her ??= f.her,
        );
      }
    }
    out.addAll(
      mine.values
          .where(
            (p) =>
                some || p.own || p.role.voice.isNotEmpty || p.also.isNotEmpty,
          )
          .map((p) => some ? p : (p..lines = 0)),
    );
    if (author.voice.isEmpty) author.voice = hers.firstOrNull ?? '';
    his ??= const [];
    final free = [
      for (final v in hers)
        if (v != author.voice) v,
    ];
    if (women.voice.isEmpty) women.voice = free.lastOrNull ?? author.voice;
    if (men.voice.isEmpty) {
      men.voice = his.isEmpty ? women.voice : his.last;
    }
    final used = {for (final p in out) p.role.voice};
    for (final p in out) {
      if (mine.containsKey(p.id) || people.any((x) => x.id == p.id)) continue;
      if (p.lines < 3) continue;
      final from = p.her == false ? his : free;
      final own = p.her == false ? men.voice : women.voice;
      final v = from.where((v) => !used.contains(v) && v != own).firstOrNull;
      if (v == null) continue;
      used.add(v);
      p.role.voice = v;
    }
    people = out;
  }

  /// [ids] are one and the same: the first keeps its name and voice.
  void join(List<String> ids) {
    final all = [for (final id in ids) ?byId(id)];
    if (all.length < 2) return;
    final p = all.first;
    for (final x in all.skip(1)) {
      p.also = {...p.also, x.name, ...x.also}.toList()..remove(p.name);
      p.lines += x.lines;
      p.her ??= x.her;
      people.remove(x);
      fixes.updateAll((_, v) => v == x.id ? p.id : v);
    }
  }
}

/// A line is found again by its part and its first words.
String lineKey(String part, String text) =>
    '$part|${text.length <= 60 ? text : text.substring(0, 60)}';

// ----------------------------------------------------------------- words

String _low(String s) => s.toLowerCase().replaceAll('ё', 'е');
const _end = r'(?![\p{L}\p{N}])', _beg = r'(?<![\p{L}\p{N}-])';

/// Verbs that come with speech, by their beginnings.
const _verbs =
    'сказ|скаж|говор|проговор|заговор|спро|спраш|переспр|ответ|отвеч|'
    'крик|крич|закрич|вскрик|вскрич|прокрич|воскл|шеп|прошеп|зашеп|'
    'бормот|пробормот|бурк|пробурч|проворч|ворч|протян|произн|добав|'
    'продолж|замет|хмык|фырк|усмех|ухмыл|улыб|смея|засмея|рассмея|'
    'хихик|захихик|вздох|вздых|стон|простон|застон|всхлип|плак|заплак|'
    'рявк|рыч|прорыч|зарыч|шип|прошип|зашип|огрыз|возра|соглас|кив|прос|'
    'попрос|предл|прика|вел|объясн|уточн|переб|позв|подум|поясн|удив|'
    'повтор|выдох|выпал|отрез|съязв|проп|оклик|ахн|охн|взмол|взвизг|'
    'завоп|вопи|ора|заора|ор[её]т|ляпн|отозв|отзыв|парир|призн|сообщ|'
    'напомн|подтвер|отказ|обрат|поинтерес|интерес|нач|законч|брос|писк|'
    'пропищ|прохрип|хрип|процед|затаратор|тараторы|мурлы|промурл|поправ|'
    'обеща|пообещ|предупред|спох|возмут|кинул|пожал|нахмур|поддраз|дразн|'
    'пролепет|лепет|промямл|взрев|рев|прогреме|отмахн|пискн|рассказ|зов|'
    'молв|промолв|отруб|хохот|захохот|смутил|покачал';
final _verbRe = RegExp(
  '^(?:$_verbs)\\p{L}*?'
  r'(?:(?<her>ла|лась|сла|слась)|(?<him>л|лся|ес|ёс|есся)|ло|ли|лись|'
  r'ит|ет|ёт|ится|ется|ят|ют|ут|ат|ю|у|юсь|усь)$',
  unicode: true,
);

/// (is a verb of speech, a woman's?)
(bool, bool?) _verb(String w) {
  final m = _verbRe.firstMatch(_low(w));
  if (m == null) return (false, null);
  return (
    true,
    m.namedGroup('her') != null
        ? true
        : m.namedGroup('him') != null
        ? false
        : null,
  );
}

/// People without a name: «сказал парень».
const _roles = <String, bool?>{
  'мама': true, 'мать': true, 'папа': false, 'отец': false, 'сестра': true, //
  'брат': false, 'бабушка': true, 'дедушка': false, 'дед': false,
  'тетя': true, 'дядя': false, 'сын': false, 'дочь': true, 'дочка': true,
  'жена': true, 'муж': false, 'девушка': true, 'девочка': true,
  'женщина': true, 'старуха': true, 'старушка': true, 'подруга': true,
  'парень': false, 'мальчик': false, 'мужчина': false, 'старик': false,
  'мужик': false, 'друг': false, 'незнакомец': false, 'незнакомка': true,
  'учитель': false, 'учительница': true, 'врач': null, 'доктор': null,
  'медсестра': true, 'продавец': false, 'продавщица': true,
  'официант': false, 'официантка': true, 'водитель': false,
  'охранник': false, 'солдат': false, 'капитан': null, 'король': false,
  'королева': true, 'принц': false, 'принцесса': true, 'ведьма': true,
  'маг': false, 'демон': false, 'рыцарь': false, 'монстр': false,
  'хозяин': false, 'хозяйка': true, 'директор': null, 'тренер': null,
  'госпожа': true, 'господин': false, 'рабыня': true, 'раб': false,
  'блондинка': true, 'брюнетка': true, 'брюнет': false,
  'блондин': false, 'стражник': false, 'генерал': false, 'командир': false,
  'служанка': true, 'горничная': true, 'дворецкий': false, 'кот': false,
  'кошка': true, 'ребенок': null, 'малыш': false, 'малышка': true,
};

/// Names met most: they are names in small letters too, and tell a woman
/// from a man.
final _names = <String, bool>{
  for (final n
      in 'анна аня анечка алина алиса алена аленка алла анастасия '
              'настя ангелина анжела антонина арина ася валентина валерия '
              'варвара варя василиса вера вероника вика виктория галина '
              'галя дарья даша диана дина ева евгения екатерина катя катюша'
              ' елена лена леночка елизавета лиза жанна зина зинаида злата '
              'зоя инна ира ирина карина кира кристина ксения ксюша лара '
              'лариса лада лера лида лидия лиля лилия люба любовь люда '
              'людмила люся майя маргарита рита марина мария маша машка '
              'машенька мила милана мирослава надежда надя наташа наталья '
              'нина нонна оксана оля ольга олеся полина поля раиса регина '
              'роза снежана соня софия софья света светлана стася таня '
              'татьяна тамара тая таисия ульяна уля фаина эвелина элина эля'
              ' эмма юля юлия яна айгуль айгерим алия динара жанар мадина '
              'сауле аки акико юи сакура хината аска рей мисато мику рин '
              'асуна юки'
          .split(' '))
    n: true,
  for (final n
      in 'александр алексей леша анатолий толя андрей андрюша антон '
              'аркадий арсений артем артур богдан борис боря вадим валерий '
              'валера василий вася виктор витя виталий виталик влад '
              'владимир вова володя владислав вячеслав слава геннадий гена '
              'георгий гоша герман глеб григорий гриша данил данила даниил '
              'даня денис дима дмитрий евгений егор захар иван ваня игнат '
              'игорь илья кирилл константин костя лев лева леонид леня '
              'макар максим макс марк матвей михаил миша мишка назар никита'
              ' николай коля олег павел паша петр петя платон роман рома '
              'ростислав руслан савелий семен сема сергей сережа станислав '
              'стас степан степа тарас тимофей тима тимур федор федя филипп'
              ' эдуард эдик эрик юра юрий ярослав яков яша ян арман асхат '
              'данияр ерлан нурлан рен наруто саске ичиго кадзуо хиро'
          .split(' '))
    n: false,
};

/// Never a name after «сказал».
const _not = {
  'он', 'она', 'они', 'оно', 'мы', 'вы', 'ты', 'это', 'что', 'как', 'так', //
  'и', 'а', 'но', 'да', 'нет', 'в', 'во', 'на', 'с', 'со', 'к', 'ко', 'у',
  'о', 'об', 'из', 'за', 'по', 'до', 'от', 'под', 'над', 'при', 'про', 'для',
  'же', 'ли', 'бы', 'не', 'ни', 'ему', 'ей', 'им', 'мне', 'тебе', 'нам',
  'вам', 'себе', 'его', 'ее', 'их', 'меня', 'тебя', 'себя', 'нас', 'вас',
  'тот', 'та', 'те', 'этот', 'эта', 'эти', 'все', 'всё', 'кто', 'кто-то',
  'когда', 'если', 'чтобы', 'потом', 'затем', 'вдруг', 'снова', 'опять',
  'сквозь', 'сразу', 'сам', 'сама', 'один', 'одна', 'вслед', 'вслух',
  'наконец', 'еще', 'ещё', 'уже', 'лишь', 'только', 'через', 'без', 'перед',
  'второй', 'первый', 'другой', 'другая', 'который', 'которая', 'ничего',
  'голосом', 'прямо', 'назад', 'вперед', 'ответ', 'вопрос', 'тут', 'там',
  'здесь', 'сейчас', 'теперь', 'правда', 'правду', 'господи', 'боже', 'бог',
};

/// Ordinary words (assets/say/words.txt.gz unpacked: sorted, a line each,
/// '!' after those that are no thing at all, then which vowel is stressed):
/// «Сначала» with a capital is no
/// name. Looked through in place, a set of so many would be slow to make.
class Ordinary {
  final Uint8List _all;
  const Ordinary(this._all);

  /// null = not one of them; false = a verb, an adverb: nobody's nickname.
  bool? thing(String word) {
    final at = _find(word);
    return at == null ? null : at >= _all.length || _all[at] != 33;
  }

  /// Which of its vowels is stressed, from 0; null = not known, or it may be
  /// two: «замок».
  int? stress(String word) {
    var at = _find(word);
    if (at == null) return null;
    if (at < _all.length && _all[at] == 33) at++;
    return at < _all.length && _all[at] != 10 ? _all[at] - 48 : null;
  }

  /// Where the marks after [word] are.
  int? _find(String word) {
    final w = utf8.encode(word);
    var a = 0, b = _all.length;
    while (a < b) {
      var from = (a + b) >> 1;
      while (from > a && _all[from - 1] != 10) {
        from--;
      }
      // A mark or the end of the line is less than any letter.
      int at(int i) {
        final c = from + i < _all.length ? _all[from + i] : 10;
        return c < 45 || c > 47 && c < 58 ? 0 : c;
      }

      var i = 0;
      while (i < w.length && at(i) == w[i]) {
        i++;
      }
      if (i == w.length && at(i) == 0) return from + i;
      if (i < w.length && at(i) < w[i]) {
        while (from < b && _all[from] != 10) {
          from++;
        }
        a = from + 1;
      } else {
        b = from;
      }
    }
    return null;
  }
}

/// Set by whoever reads a story, in the isolate it is read in.
Ordinary? ordinary;

final _acting = RegExp(r'.{2}(?:ться|тся|лась|лось|лись|лся|вшись|вши)$');

/// Is [l] an ordinary word and not a name? [caps] are those met with a
/// capital where only a name has it: «Лиса» may be somebody's nickname.
bool _plain(String l, Set<String> caps) {
  if (_names.containsKey(l) || _roles.containsKey(l) || l == 'я') return false;
  final t = _acting.hasMatch(l) ? false : ordinary?.thing(l);
  return t == false || t != null && !caps.contains(l);
}

final _wordRe = RegExp(
  r"\p{L}[\p{L}\p{N}]*(?:[-'’]\p{L}[\p{L}\p{N}]*)*",
  unicode: true,
);
List<Match> _words(String s) => _wordRe.allMatches(s).toList();
bool _capital(String w) => w[0] != w[0].toLowerCase();

// ---------------------------------------------------------- who there is

class _Heard {
  String name;
  int n = 0, her = 0, him = 0;
  String? family;
  _Heard(this.name);
}

/// The one who speaks by [w], a word next to a verb of speech: '' = not
/// one. [caps] are the words met with a capital inside sentences.
String _asPerson(String w, bool? her, Set<String> caps, bool last) {
  final l = _low(w);
  if (l == 'я') return 'я';
  if (_not.contains(l) || l.length < 2 || _verb(w).$1) return '';
  if (_roles.containsKey(l)) return l;
  if (_plain(l, caps)) return '';
  if (_capital(w) || caps.contains(l) || _names.containsKey(l)) {
    // «сказал Рену»: Рен is the one spoken to.
    if (RegExp(r'[уюе]$|[оеё]м$|ой$').hasMatch(l) && !_names.containsKey(l)) {
      final stem = l.replaceFirst(RegExp(r'(?:[уюе]|[оеё]м|ой)$'), '');
      if (stem.length > 1 &&
          [
            stem,
            '$stemа',
            '$stemя',
            '$stemй',
            '$stemь',
          ].any((x) => caps.contains(x) || _names.containsKey(x))) {
        return '';
      }
    }
    return l;
  }
  // «говорит маша»: a small letter, nothing after it that it could rule.
  if (!last ||
      l.length < 3 ||
      !RegExp(r'[аяйьбвгджзклмнпрстфхцчшщ]$').hasMatch(l)) {
    return '';
  }
  if (her == true && !RegExp(r'[аяь]$').hasMatch(l)) return '';
  if (RegExp(r'(?:ая|яя|ый|ий|вшись|сь|ась|в)$').hasMatch(l)) return '';
  return l;
}

/// The name whose case [l] may be: «Димы», «Свет!», «Рену».
String? _baseOf(String l, bool Function(String) has) {
  final stem = l.replaceFirst(RegExp(r'(?:[оеё]м|[оеё]й|[аяуюеыиь])$'), '');
  for (final x in [
    '$lа', '$lя', //
    if (stem.length > 1) ...[
      '$stemа', '$stemя', stem, '$stemй', '$stemь', '$stemия', //
    ],
  ]) {
    if (x != l && has(x)) return x;
  }
  return null;
}

/// Looks round the verbs of [words] (of one remark) for who speaks.
({String who, bool? her})? _speaker(
  String remark,
  Set<String> caps, {
  bool Function(String)? known,
}) {
  final ws = _words(remark);
  ({String who, bool? her})? vague;
  // «голос Димы дрожал»
  for (var i = 0; i + 1 < ws.length && i < 6; i++) {
    if (_low(ws[i][0]!) != 'голос') continue;
    final of = _low(ws[i + 1][0]!);
    final who = _baseOf(
      of,
      (x) => (known?.call(x) ?? false) || _names.containsKey(x),
    );
    if (who != null) return (who: who, her: _names[who]);
  }
  for (var i = 0; i < ws.length && i < 14; i++) {
    final (verb, her) = _verb(ws[i][0]!);
    if (!verb) continue;
    // After it: «сказала тихо старая Аки».
    for (var k = i + 1; k < ws.length && k <= i + 4; k++) {
      if (RegExp(r'[.!?…:;—–]')
          .hasMatch(remark.substring(ws[k - 1].end, ws[k].start))) {
        break;
      }
      final w = ws[k][0]!;
      final l = _low(w);
      if (const {'она', 'он', 'та', 'тот'}.contains(l)) {
        return (who: '', her: l == 'она' || l == 'та');
      }
      final rest = remark.substring(ws[k].end).trimLeft();
      final last =
          k == i + 1 &&
          (rest.isEmpty ||
              RegExp(r'^[,.!?…;:—–-]|^(?:и|а|в|на|с|к|у|из|за)\s')
                  .hasMatch(rest));
      final p = _asPerson(w, her, caps, last);
      if (p.isNotEmpty) return (who: p, her: her ?? _roles[p]);
      if (known?.call(l) ?? false) return (who: l, her: her);
      if (const {'и', 'а', 'но', 'что'}.contains(l)) break;
    }
    // Before it: «Аки тихо сказала».
    for (var k = i - 1; k >= 0 && k >= i - 4; k--) {
      if (RegExp(r'[.!?…:;—–]')
          .hasMatch(remark.substring(ws[k].end, ws[k + 1].start))) {
        break;
      }
      final w = ws[k][0]!;
      final l = _low(w);
      if (l == 'она' || l == 'он') return (who: '', her: l == 'она');
      if (l == 'я') return (who: 'я', her: her);
      if (_roles.containsKey(l) ||
          (known?.call(l) ?? false) ||
          _names.containsKey(l) ||
          (_capital(w) &&
              !_not.contains(l) &&
              !_plain(l, caps) &&
              // «Аки кивнула» at the start of a sentence: a thing that
              // nods is a person.
              (caps.contains(l) || k == i - 1 && her != null))) {
        return (who: l, her: her);
      }
    }
    vague ??= her == null ? null : (who: '', her: her);
  }
  return vague;
}

/// Words with a capital that does not begin a sentence; '=' before one
/// that is never met without its last letter (so it is not a case of
/// another name).
Set<String> _capitals(List<String> lines) {
  final out = <String, int>{}, small = <String, int>{};
  for (final l in lines) {
    for (final m in _words(l)) {
      final w = m[0]!;
      final k = _low(w);
      if (!_capital(w)) {
        small[k] = (small[k] ?? 0) + 1;
        continue;
      }
      if (w.length < 2) continue;
      final before = l.substring(0, m.start).trimRight();
      if (before.isEmpty || RegExp(r'[.!?…:«"“(—–*_-]$').hasMatch(before)) {
        continue;
      }
      out[k] = (out[k] ?? 0) + 1;
      // «ЗАД» is said loudly, it is not a name.
      if (w == w.toUpperCase()) small[k] = (small[k] ?? 0) + 1;
    }
  }
  // An ordinary word has to be written so more than once, and more often
  // than without a capital.
  out.removeWhere(
    (k, n) =>
        ordinary?.thing(k) != null &&
        !_names.containsKey(k) &&
        (n < 2 || n <= (small[k] ?? 0)),
  );
  return out.keys.toSet();
}

final _script = RegExp(
  r'^(?<who>\p{L}[\p{L}\p{N} .\x27’-]{0,30}?)\s*'
  r'(?:[(\[](?<how>[^)\]]{1,60})[)\]])?\s*:\s*(?<what>\S.*)$',
  unicode: true,
);
final _scriptHow = RegExp(
  r'^(?<who>\p{L}[\p{L}\p{N} .\x27’-]{0,30}?)\s*'
  r'[(\[](?<how>[^)\]]{1,60})[)\]]\s*[—–-]?\s*(?<what>\S.*)$',
  unicode: true,
);
final _dash = RegExp(r'^[-—–−•]\s*(?=\S)');

/// «Аки (шёпотом) — Стой»: only when the note says how it is said.
RegExpMatch? _noted(String l) {
  final m = _scriptHow.firstMatch(l);
  return m == null || moodOf(m.namedGroup('how')!) == Mood.plain ? null : m;
}

/// Those who speak in [lines] of the story, most often first.
List<Person> findPeople(List<String> lines) {
  final caps = _capitals(lines);
  final all = <String, _Heard>{};
  void heard(String who, bool? her, [String? family]) {
    if (who.isEmpty) return;
    final h = all[who] ??= _Heard(
      who == 'я' ? 'Я' : who[0].toUpperCase() + who.substring(1),
    );
    h.n++;
    if (her == true) h.her++;
    if (her == false) h.him++;
    h.family ??= family;
  }

  // «Аки: …» is a role when there are at least two such lines of hers, or
  // it says how: «Аки (зло): …».
  final roles = <String, (int, bool)>{};
  for (final l in lines) {
    final m = _script.firstMatch(l) ?? _noted(l);
    if (m == null) continue;
    final who = _low(m.namedGroup('who')!.trim());
    if (who.split(' ').length > 3) continue;
    final (n, how) = roles[who] ?? (0, false);
    roles[who] = (n + 1, how || m.namedGroup('how') != null);
  }
  for (final MapEntry(:key, value: (n, how)) in roles.entries) {
    if (n < 2 && !how || _not.contains(key)) continue;
    // «Сначала: …», «Итог: …».
    if (_plain(key, caps) && (ordinary?.thing(key) != true || n < 3 && !how)) {
      continue;
    }
    heard(key, _roles[key]);
    all[key]!.n += n;
    caps.add(key);
  }
  // «Аки — …» in place of the colon: only where the whole story is so.
  for (final line in lines) {
    for (final r in _remarks(line)) {
      final s = _speaker(r, caps);
      if (s == null || s.who.isEmpty) continue;
      String? family;
      // «сказал Рен Сато»: both are his.
      final ws = _words(r);
      for (var i = 0; i + 1 < ws.length; i++) {
        if (_low(ws[i][0]!) == s.who &&
            _capital(ws[i][0]!) &&
            _capital(ws[i + 1][0]!) &&
            r.substring(ws[i].end, ws[i + 1].start) == ' ') {
          family = ws[i + 1][0];
        }
      }
      heard(s.who, s.her, family);
    }
  }
  if (all.containsKey('я') && !_toldByMe(lines)) all.remove('я');
  // Those who are only called or only do things: two signs of a name.
  final small = <String>{};
  final signs = <String, Set<int>>{};
  for (final l in lines) {
    final talk = _dash.hasMatch(l);
    final ws = _words(l);
    for (final (i, m) in ws.indexed) {
      final w = m[0]!;
      final k = _low(w);
      if (!_capital(w)) {
        small.add(k);
        continue;
      }
      if (k.length < 2 || _not.contains(k) || _roles.containsKey(k)) continue;
      if (_plain(k, caps)) continue;
      final s = signs[k] ??= {if (caps.contains(k)) 0};
      if (_names.containsKey(k)) s.addAll(const {0, 1});
      final before = l.substring(0, m.start).trimRight();
      final after = l.substring(m.end).trimLeft();
      if (talk &&
          (before.isEmpty || RegExp(r'[,.!?…—–-]$').hasMatch(before)) &&
          RegExp(r'^[,!?]').hasMatch(after)) {
        s.add(2);
      }
      if (i + 1 < ws.length &&
          l.substring(m.end, ws[i + 1].start) == ' ' &&
          RegExp(r'.(?:л|ла|лся|лась)$').hasMatch(_low(ws[i + 1][0]!))) {
        s.add(3);
      }
    }
  }
  for (final MapEntry(:key, :value) in signs.entries) {
    if (all.containsKey(key) || small.contains(key)) continue;
    if (!_names.containsKey(key) &&
        _baseOf(key, (x) => all.containsKey(x) || _names.containsKey(x)) !=
            null) {
      continue;
    }
    if (value.length < 2 || value.every((v) => v < 2)) continue;
    all[key] = _Heard(key[0].toUpperCase() + key.substring(1));
  }
  // As it is written in the text: «Аки-тян», «ЛЕНА».
  final looks = <String, String>{};
  for (final l in lines) {
    for (final m in _words(l)) {
      if (_capital(m[0]!)) looks.putIfAbsent(_low(m[0]!), () => m[0]!);
    }
  }
  final out = <Person>[
    for (final MapEntry(:key, value: h) in all.entries)
      Person(
        id: key,
        name: key == 'я' ? 'Я (рассказчик)' : (looks[key] ?? h.name),
        also: [?h.family],
        her:
            _roles[key] ??
            _names[key] ??
            (h.her == h.him ? null : h.her > h.him),
        lines: h.n,
      ),
  ];
  // «Я» whom the others call Рудеус: only spoken to, nothing is told of him.
  final me = out.where((p) => p.id == 'я').firstOrNull;
  if (me != null) {
    final calls = <String, int>{}, acts = <String>{};
    final names = {for (final p in out) p.id: p.id};
    for (final l in lines) {
      final cut = cutLine(l, caps, names.containsKey);
      final said = [
        for (final b in cut.bits)
          if (b.speech) b.text,
      ].join(' ');
      if (_called(said, names) case final id?) {
        calls[id] = (calls[id] ?? 0) + 1;
      }
      for (final b in cut.bits) {
        if (b.speech) continue;
        for (final w in _words(b.text)) {
          if (names[_low(w[0]!)] case final id?) acts.add(id);
        }
      }
    }
    final mine = [
      for (final p in out)
        if (p != me && (calls[p.id] ?? 0) > 2 && !acts.contains(p.id)) p,
    ];
    if (mine.length == 1) {
      me.also.add(mine.single.name);
      me.her ??= mine.single.her;
      out.remove(mine.single);
    }
  }
  // A hero with no name: «сказал он», and no other man speaks.
  for (final (id, name, her) in const [
    ('он', 'Он', false),
    ('она', 'Она', true),
  ]) {
    if (out.any((p) => p.her == her && p.lines > 2)) continue;
    var n = 0;
    for (final l in lines) {
      for (final r in _remarks(l)) {
        final s = _speaker(r, caps);
        if (s != null && s.who.isEmpty && s.her == her) n++;
      }
    }
    if (n > 2) out.add(Person(id: id, name: name, her: her, lines: n));
  }
  // A family name met alone is the same one.
  out.removeWhere(
    (p) => out.any((x) => x != p && x.also.any((a) => _low(a) == p.id)),
  );
  return out..sort((a, b) => b.lines.compareTo(a.lines));
}

/// Is the story told by one of those in it: «я вошёл» outside of talk?
bool _toldByMe(List<String> lines) {
  var me = 0, all = 0;
  for (final l in lines) {
    if (_dash.hasMatch(l) || _script.hasMatch(l)) continue;
    final t = l.replaceAll(_quotes, ' ').replaceAll(RegExp(r'\*[^*]+\*'), ' ');
    all++;
    if (_words(t)
        .any((w) => const {'я', 'мне', 'меня', 'мной'}.contains(_low(w[0]!)))) {
      me++;
    }
  }
  return all < 5 || me * 12 > all;
}

/// Ids of [people] taken for someone by mistake: ordinary words by which
/// the story calls nobody. What the user added or joined is not touched.
Set<String> strayPeople(List<String> lines, List<Person> people) {
  bool may(Person p) =>
      !p.own && p.also.isEmpty && p.role.speed == 1 && p.role.pitch == 1;
  final me = !_toldByMe(lines);
  if (!people.any((p) => may(p) && (_plain(p.id, const {}) || p.id == 'я'))) {
    return const {};
  }
  final caps = _capitals(lines);
  final found = {for (final p in findPeople(lines)) p.id};
  return {
    for (final p in people)
      if (may(p) &&
          (p.id == 'я' ? me : _plain(p.id, caps) && !found.contains(p.id)))
        p.id,
  };
}

/// What may be the author's words of a line: for the first look.
List<String> _remarks(String line) {
  if (_dash.hasMatch(line)) {
    final t = line.replaceFirst(_dash, '');
    return [
      for (final (i, s) in t.split(_split).indexed)
        if (i > 0) s,
      ?_bare(t, const {}, null)?.$2,
    ];
  }
  final q = _quotes.allMatches(line).toList();
  if (q.isEmpty) {
    final m = _inline.firstMatch(line);
    return [if (m != null) line.substring(0, m.start + 1)];
  }
  return [
    line.substring(0, q.first.start),
    for (final (i, m) in q.indexed)
      line.substring(m.end, i + 1 < q.length ? q[i + 1].start : line.length),
  ];
}

// ------------------------------------------------- speech and the author

/// A piece of a line: someone's words, or the author's.
class Bit {
  final String text;
  final bool speech;
  final Mood mood;
  const Bit(this.text, {this.speech = false, this.mood = Mood.plain});
  bool get thought => mood == Mood.thought;
  @override
  String toString() =>
      '${speech ? 'S' : 'A'}${mood == Mood.plain ? '' : '(${mood.name})'}:$text';
}

/// « — » after a mark: where words and remarks change places.
final _split = RegExp(
  r'(?<=[,.!?…:;»"”)])\s*[—–−]\s*|(?<=[,.!?…:;»"”)])\s+-\s*|(?<=[,.!?…:;»"”)])\s*-\s+',
);
final _quotes = RegExp(r'«([^»]+)»|“([^”]+)”|„([^“]+)“|"([^"]+)"');

/// «Лена вздохнула. — Ладно»: words that begin after the author's.
final _inline = RegExp(r'[.!?…:]\s*[—–-]\s*(?=\S)');

/// «-стой, говорит маша»: a remark with no dash before it. (the words, the
/// remark, what is after it.)
(String, String, String)? _bare(
  String t,
  Set<String> caps,
  bool Function(String)? known,
) {
  for (final m in RegExp(
    r'(?<=[\p{L}\p{N}][,.!?…]{1,3})\s*(?=\p{L})',
    unicode: true,
  ).allMatches(t)) {
    final rest = t.substring(m.end);
    final ws = _words(rest.length > 160 ? rest.substring(0, 160) : rest);
    if (ws.isEmpty) continue;
    final first = ws.first[0]!;
    var ok = false;
    if (_verb(first).$1 && !_capital(first)) {
      final next = ws.length > 1 ? ws[1][0]! : '';
      final l = _low(next);
      final gap = ws.length > 1 ? rest.substring(ws[0].end, ws[1].start) : '';
      ok =
          next.isEmpty ||
          gap.trim().isNotEmpty ||
          const {'он', 'она', 'я', 'и'}.contains(l) ||
          (_speaker(rest, caps, known: known)?.who.isNotEmpty ?? false);
      // «…, сказал что придёт»: someone's words told again.
      if (const {'что', 'чтобы', 'как', 'мне', 'тебе'}.contains(l)) ok = false;
      if (gap.contains(',') && ws.length > 1 && l == 'что') ok = false;
    } else if (ws.length > 1 && _verb(ws[1][0]!).$1) {
      // «…, Лена сказала»
      final l = _low(first);
      final after = ws.length > 2 ? _low(ws[2][0]!) : '';
      ok =
          (known?.call(l) ?? _capital(first)) &&
          !_not.contains(l) &&
          !const {'что', 'чтобы', 'мне', 'тебе', 'нам', 'вам'}.contains(after);
    }
    if (!ok) continue;
    // It goes on to the end of its sentence.
    final e = RegExp(
      r'[.!?…]+(?=\s|$)|\s*[—–-]\s+(?=\p{L})',
      unicode: true,
    ).firstMatch(rest);
    final cut = e == null ? rest.length : e.end;
    return (
      t.substring(0, m.start),
      rest.substring(0, cut).replaceFirst(RegExp(r'\s*[—–-]\s*$'), ''),
      rest.substring(cut).trim(),
    );
  }
  // «ты где был спросила маша»: no marks at all.
  final ws = _words(t);
  for (var i = 1; i + 1 < ws.length; i++) {
    final w = ws[i][0]!, l = _low(ws[i + 1][0]!);
    if (_capital(w) || _verb(w).$2 == null) continue;
    if (t.substring(ws[i - 1].end, ws[i + 1].start) != ' $w ') continue;
    if (const {
      'что',
      'как',
      'это',
      'так',
      'когда',
      'и',
      'а',
      'не',
      'мне',
    }.contains(_low(ws[i - 1][0]!))) {
      continue;
    }
    if (l == 'он' || l == 'она' || (known?.call(l) ?? _names.containsKey(l))) {
      return (t.substring(0, ws[i - 1].end), t.substring(ws[i].start), '');
    }
  }
  return null;
}

final _toSomeone = RegExp(
  '[?!]|$_beg(?:я|ты|вы|мы|мне|тебе|меня|тебя|нас|вас|нам|вам|мой|моя|твой|'
  'твоя|ваш|наш|давай|пойдем|иди|ладно|хорошо|прости|нет|да)$_end',
  unicode: true,
  caseSensitive: false,
);

/// A remark begins with one acting: «Лена встала», «Она отвернулась».
bool _acts(String s, bool Function(String) known) {
  final ws = _words(s);
  if (ws.isEmpty) return false;
  final l = _low(ws[0][0]!);
  if (!known(l) && l != 'он' && l != 'она' && l != 'они') return false;
  return ws.length > 1 &&
      !RegExp(r'^\s*[,!?]').hasMatch(s.substring(ws[0].end)) &&
      ws
          .skip(1)
          .take(4)
          .any(
            (w) =>
                RegExp(r'(?:л|ла|ли|лся|лась|лись|ет|ит)$')
                    .hasMatch(_low(w[0]!)),
          );
}

/// What one line is made of, and who the line itself says it is.
class Cut {
  final List<Bit> bits;

  /// The speaker by the line's own words: a name, '' = «она», «сказал»
  /// with nobody named; null = not a word of it.
  final String? who;
  final bool? her;
  const Cut(this.bits, {this.who, this.her});
  bool get talks => bits.any((b) => b.speech);

  /// Without the stars left around leaned words.
  Cut get bare => Cut(
    [
      for (final b in bits)
        Bit(b.text.replaceAll('*', ''), speech: b.speech, mood: b.mood),
    ],
    who: who,
    her: her,
  );
}

/// «(смеётся)» inside the words: from there on they are said so.
List<Bit> _said(String text, Mood mood) {
  final out = <Bit>[];
  var at = 0;
  var how = mood;
  void add(int to) {
    final t = text.substring(at, to).trim();
    if (t.isNotEmpty) out.add(Bit(t, speech: true, mood: how));
  }

  for (final m in RegExp(
    r'[(\[]([^)\]]{1,60})[)\]]|(?<!\*)\*([^*]{1,60})\*(?!\*)',
  ).allMatches(text)) {
    final inside = m[1] ?? m[2]!;
    final next = moodOf(inside);
    // «Я *очень* рад»: the word is only leaned on.
    if (m[2] != null &&
        next == Mood.plain &&
        RegExp(r'[^.!?…]\s*$').hasMatch(text.substring(0, m.start)) &&
        text.substring(m.end).trim().isNotEmpty) {
      continue;
    }
    add(m.start);
    if (next == Mood.plain) {
      out.add(Bit(inside.trim()));
    } else {
      how = next;
    }
    at = m.end;
  }
  add(text.length);
  return out;
}

final _starred = RegExp(r'(?<!\*)\*([^\s*](?:[^*\n]*[^\s*])?)\*(?!\*)');

/// Is «*…*» a thought, not a word leaned on nor «*тихо смеётся*».
bool _isThought(String text, RegExpMatch m) {
  final s = m[1]!;
  if (!RegExp(r'\p{L}', unicode: true).hasMatch(s)) return false;
  if (_dash.hasMatch(s)) return false;
  // Alone in the line (its own marks beside it do not count).
  final alone = !RegExp(
    r'[\p{L}\p{N}]',
    unicode: true,
  ).hasMatch(text.replaceRange(m.start, m.end, ''));
  final ends = RegExp(r'[.!?…]["»”)]*$').hasMatch(s);
  if (alone || ends) return alone || moodOf(s) == Mood.plain || _capital(s);
  if (_words(s).length < 2) return false;
  // A sentence may end outside: «*Не надо*.»
  return _capital(s) ||
      RegExp(r'[.!?…]\s*$').hasMatch(text.substring(0, m.start)) &&
          moodOf(s) == Mood.plain;
}

/// A mark in place of a thought while the line around it is looked at; the
/// full stop keeps the sentences apart.
const _hole = '\uE000.';

Cut cutLine(
  String line,
  Set<String> caps,
  bool Function(String low) known, {
  Set<String> scripts = const {},
}) {
  final text = line.trim();
  final thoughts = [
    for (final m in _starred.allMatches(text))
      if (_isThought(text, m)) m,
  ];
  if (thoughts.isEmpty) return _cutLine(text, caps, known, scripts);
  final around = StringBuffer();
  var at = 0;
  for (final m in thoughts) {
    around
      ..write(text.substring(at, m.start))
      ..write(_hole);
    at = m.end;
  }
  around.write(text.substring(at));
  final c = _cutLine('$around', caps, known, scripts);
  final left = [for (final m in thoughts) m[1]!];
  final heard = RegExp(r'[\p{L}\p{N}]', unicode: true);
  return Cut(
    [
      for (final b in c.bits)
        for (final (i, s) in b.text.split(_hole).indexed) ...[
          if (i > 0) Bit(left.removeAt(0), mood: Mood.thought),
          if (heard.hasMatch(s)) Bit(s.trim(), speech: b.speech, mood: b.mood),
        ],
    ],
    who: c.who,
    her: c.her,
  );
}

Cut _cutLine(
  String text,
  Set<String> caps,
  bool Function(String low) known,
  Set<String> scripts,
) {
  for (final m in [_script.firstMatch(text), _noted(text)]) {
    if (m == null) continue;
    final who = _low(m.namedGroup('who')!.trim());
    final how = m.namedGroup('how');
    if (!scripts.contains(who) && !known(who)) {
      continue;
    }
    // «Маша крикнула: стой» is not of this kind: its who is one name.
    return Cut(
      _said(m.namedGroup('what')!.replaceFirst(_dash, ''), moodOf(how ?? '')),
      who: who,
    );
  }

  if (_dash.hasMatch(text)) {
    return _dashed(text.replaceFirst(_dash, ''), caps, known);
  }

  final quotes = _quotes.allMatches(text).toList();
  if (quotes.isNotEmpty) {
    final bits = <Bit>[];
    var at = 0;
    final around = StringBuffer();
    for (final m in quotes) {
      final inside = (m[1] ?? m[2] ?? m[3] ?? m[4])!.trim();
      final before = text.substring(at, m.start);
      final after = text.substring(m.end);
      final speech =
          RegExp(r'[.!?…,]$').hasMatch(inside) ||
          before.trimRight().endsWith(':') ||
          RegExp(
                r'^\s*[,.]?\s*[—–-]\s*\p{Ll}',
                unicode: true,
              ).hasMatch(after) &&
              _verb(_words(after).firstOrNull?[0] ?? '').$1;
      if (!speech) continue;
      if (before.trim().isNotEmpty) bits.add(Bit(before.trim()));
      around.write('$before ');
      bits.add(Bit(inside, speech: true));
      at = m.end;
    }
    if (bits.any((b) => b.speech)) {
      final tail = text
          .substring(at)
          .replaceFirst(RegExp(r'^\s*[,.]?\s*[—–-]?\s*'), '');
      if (tail.isNotEmpty) bits.add(Bit(tail));
      around.write(tail);
      return _mooded(
        bits,
        _speaker('$around', caps, known: known) ?? _subject('$around', known),
      );
    }
    return Cut([Bit(text)]);
  }

  // «Лена вздохнула. — Ладно, пойдём.»
  final m = _inline.firstMatch(text);
  if (m != null) {
    final before = text.substring(0, m.start + 1);
    final by = _speaker(before, caps, known: known) ?? _subject(before, known);
    if (text[m.start] == ':' || by != null) {
      final rest = _dashed(text.substring(m.end), caps, known);
      return _mooded([
        Bit(before),
        ...rest.bits,
      ], rest.who == null ? by : (who: rest.who!, her: rest.her));
    }
  }
  return Cut([Bit(text)]);
}

/// He only sees, feels or waits: the words are more likely another's.
final _still = RegExp(
  '$_beg(?:он|она)\\s+(?:\\p{L}+\\s+){0,2}?'
  '(?:увид|видел|смотрел|услыш|слыш|почувств|чувств|понял|поняла|замет|'
  'стоял|сидел|лежал|ждал|хотел|замер|думал|знал|помнил|боял|вздрогн)',
  unicode: true,
);

/// «Пройдитесь», «Теперь сесть», «Ступню сюда»: told to do something.
final _order = RegExp(
  '(?:йтесь|итесь|айте|ейте|уйте|ойте|дите|жите|ните|вите|рите|мите|тань|'
  'ерни(?:сь)?|авай|ядь|лчи|жись|нись)$_end|^(?:(?:теперь|а|и|ну)\\s+)?'
  '(?:\\p{L}+(?:сть|ть)|\\p{L}+ (?:сюда|вперед|вместе))[.!]',
  unicode: true,
);

/// Who acted last in the telling: «Гульнур обернулась. Посмотрела вниз.
/// Долго.» — Гульнур.
({String who, bool? her})? _about(
  List<Spoken> told,
  bool Function(String) known,
) {
  ({String who, bool? her})? seen;
  for (final (n, t) in told.reversed.indexed) {
    final all = t.text
        .split(RegExp(r'(?<=[.!?…])\s+'))
        .where((x) => _words(x).isNotEmpty)
        .toList();
    for (final (i, x) in all.reversed.indexed) {
      if (_subject(x, known) case final s?) {
        if (!_still.hasMatch(_low(x))) return s;
        seen ??= s;
        continue;
      }
      final w = _words(x);
      final l = _low(w[0][0]!);
      if (l.length > 4 && ordinary?.thing(l) != true) {
        if (RegExp(r'(?:ла|лась)$').hasMatch(l)) return (who: '', her: true);
        if (RegExp(r'[аеиоуыя](?:л|лся)$').hasMatch(l)) {
          return (who: '', her: false);
        }
      }
      if (n == 0 && i > 3) return seen;
    }
    if (n > 0) break;
  }
  return seen;
}

/// The one a narrating sentence is about: a name standing first.
({String who, bool? her})? _subject(String s, bool Function(String) known) {
  // The last sentence is the nearest to the words.
  final last = s
      .split(RegExp(r'(?<=[.!?…])\s+'))
      .where((x) => _words(x).isNotEmpty)
      .lastOrNull;
  if (last == null) return null;
  for (final (i, w) in _words(last).indexed) {
    final l = _low(w[0]!);
    if (i < 3) {
      if (l == 'он' || l == 'она') return (who: '', her: l == 'она');
      if (l == 'я') return (who: 'я', her: null);
    }
    if (known(l)) return (who: l, her: null);
  }
  return null;
}

Cut _mooded(List<Bit> bits, ({String who, bool? her})? by) {
  // How it is said is in the author's words beside it.
  final mood = moodOf(
    [
      for (final b in bits)
        if (!b.speech) b.text,
    ].join(' '),
  );
  return Cut(
    [
      for (final b in bits)
        b.speech && b.mood == Mood.plain && mood != Mood.plain
            ? Bit(b.text, speech: true, mood: mood)
            : b,
    ],
    who: by?.who,
    her: by?.her,
  );
}

Cut _dashed(String t, Set<String> caps, bool Function(String) known) {
  final segs = <(String, bool)>[]; // (text, speech)
  var at = 0;
  var speech = true;
  void words(String s) {
    final b = _bare(s, caps, known);
    if (b == null) {
      segs.add((s, true));
      return;
    }
    segs
      ..add((b.$1, true))
      ..add((b.$2, false));
    if (b.$3.isNotEmpty) segs.add((b.$3, _toSomeone.hasMatch(b.$3)));
  }

  for (final m in [..._split.allMatches(t), null]) {
    final s = t.substring(at, m?.start ?? t.length).trim();
    if (s.isNotEmpty) {
      if (!speech) {
        segs.add((s, false));
      } else if (at == 0) {
        words(s);
      } else {
        segs.add((s, true));
      }
    }
    if (m == null) break;
    final next = t.substring(m.end);
    final w = _words(next).firstOrNull?[0];
    if (!speech) {
      speech = true;
    } else if (w != null) {
      final small = !_capital(w);
      final comma = m.start > 0 && t[m.start - 1] == ',';
      // «Нет, — я устал» is still speech; «, — сказал», «! — она» is not.
      final l = _low(w);
      final mine =
          comma &&
          const {'я', 'ты', 'мы', 'вы', 'это', 'не'}.contains(l) &&
          _speaker(
                next.substring(0, _split.firstMatch(next)?.start),
                caps,
                known: known,
              ) ==
              null;
      speech = !(small && !mine || _acts(next, known));
    }
    at = m.end;
  }
  // «— Да! — нет»: a last remark with nothing of a remark in it.
  final remarks = [
    for (final (s, sp) in segs)
      if (!sp) s,
  ];
  ({String who, bool? her})? by;
  // «— Ну что. — Гульнур заглянула в бумажку, и он…»: she who begins it.
  for (final r in remarks) {
    if (by != null) break;
    final w = _words(r);
    if (w.length < 2 || !_capital(w[0][0]!)) continue;
    final l = _low(w[0][0]!);
    if (known(l) && RegExp(r'.(?:л|ла|лся|лась)$').hasMatch(_low(w[1][0]!))) {
      by = (who: l, her: RegExp(r'ла(?:сь)?$').hasMatch(_low(w[1][0]!)));
    }
  }
  for (final r in remarks) {
    by ??= _speaker(r, caps, known: known);
  }
  for (final r in remarks) {
    by ??= _subject(r, known);
  }
  return _mooded([
    for (final (s, sp) in segs)
      if (sp) ..._said(s, Mood.plain) else Bit(s),
  ], by);
}

// ----------------------------------------------------------- whose words

/// One line of the story and who speaks in it.
class Spoken {
  final int part;

  /// The item's place in its part ([StoryItem.index]).
  final int item;
  final String key;
  final String text;
  final List<Bit> bits;
  final bool scene;

  /// A person's id, [byOthers]; null when only the author speaks.
  String? who;
  bool? her;

  /// Said by the text itself or by the user, not guessed.
  bool sure;
  String? _to;
  bool _hers = false;

  /// «донеслось ей вслед»: it is not she who speaks.
  bool? _not;

  /// Told just before it: those met there, the last one last, who the last
  /// sentence is about, and whether that one has answered without words.
  List<String> _met = const [];

  /// Those named in the author's words beside it: «подмигнул Свете».
  List<String> _aside = const [];
  ({String who, bool? her})? _of;
  bool _nod = false;

  /// How long that telling is.
  int _long = 0;
  Spoken(
    this.part,
    this.item,
    this.key,
    this.text,
    this.bits, {
    this.scene = false,
    this.who,
    this.her,
    this.sure = false,
  });
  bool get talks => bits.any((b) => b.speech);
  String get _said => [
    for (final b in bits)
      if (b.speech) b.text,
  ].join(' ');
}

/// What [readStory] works on; plain, to go to another isolate.
/// [marked] — the same words with the stars around what is leaned.
typedef StoryLine = ({
  int part,
  int item,
  String id,
  String text,
  String marked,
  bool scene,
});

String _marked(StoryItem i) {
  final b = StringBuffer();
  var on = false;
  for (final r in i.runs) {
    final lean = r.italic && !r.bold;
    if (lean != on) b.write('*');
    on = lean;
    b.write(r.text);
  }
  if (on) b.write('*');
  return '$b';
}

/// The lines of [n], or of its part [only].
List<StoryLine> storyLines(Node n, {String? only}) => [
  for (final (p, s) in storyParts(n).indexed)
    if (only == null || s.id == only)
      for (final i in storyItems(s, p))
        if (i.kind == ItemKind.text || i.kind == ItemKind.scene)
          (
            part: p,
            item: i.index,
            id: s.id,
            text: i.text,
            marked: i.kind == ItemKind.text ? _marked(i) : i.text,
            scene: i.kind == ItemKind.scene,
          ),
];

/// The whole story by lines: who speaks. [people] are those known of
/// before ([Cast.people]); those the text itself shows come with them.
({List<Spoken> lines, List<Person> people}) readStory(
  List<StoryLine> story, {
  List<Person> people = const [],
  Map<String, String> fixes = const {},
  Set<String> not = const {},
}) {
  final texts = [
    for (final l in story)
      if (!l.scene) l.text,
  ];
  final caps = _capitals(texts);
  final names = <String, String>{
    for (final p in people)
      for (final n in [p.id, p.name, ...p.also]) _low(n): p.id,
  };
  final all = [...people];
  for (final f in findPeople(texts)) {
    if (names.containsKey(f.id) || not.contains(f.id)) continue;
    all.add(f);
    for (final n in [f.id, ...f.also]) {
      names.putIfAbsent(_low(n), () => f.id);
    }
  }
  final hers = {for (final p in all) p.id: p.her};
  // «Он» is a word of every other line, not a name in it.
  final hero = <bool, String?>{
    false: names.remove('он'),
    true: names.remove('она'),
  };
  bool known(String w) => names.containsKey(w);
  // «Аки: …» of those met so.
  final scripts = <String>{
    for (final t in texts)
      if (_script.firstMatch(t)?.namedGroup('who') case final w?
          when known(_low(w.trim())))
        _low(w.trim()),
  };

  final out = <Spoken>[];
  for (final l in story) {
    if (l.scene) {
      out.add(Spoken(l.part, l.item, '', '', const [], scene: true));
      continue;
    }
    final key = lineKey(l.id, l.text);
    final fix = fixes[key];
    if (fix == byAuthor) {
      out.add(Spoken(l.part, l.item, key, l.text, [Bit(l.text)], sure: true));
      continue;
    }
    if (fix == byThoughts) {
      out.add(
        Spoken(l.part, l.item, key, l.text, [
          Bit(l.text, mood: Mood.thought),
        ], sure: true),
      );
      continue;
    }
    var c = cutLine(l.marked, caps, known, scripts: scripts);
    if (l.marked != l.text) {
      final plain = cutLine(l.text, caps, known, scripts: scripts);
      // «*— Привет*» leaned as a whole is still said aloud.
      final same = c.talks == plain.talks;
      c = same || c.bits.any((b) => b.thought) ? c.bare : plain;
    }
    // Called someone's words by the user: the whole of it is.
    if (fix != null && !c.talks) c = Cut([Bit(l.text, speech: true)]);
    final s = Spoken(l.part, l.item, key, l.text, c.bits);
    if (c.talks) {
      s.her = c.her;
      if (fix != null) {
        s
          ..who = fix
          ..sure = true;
      } else if (c.who case final w? when w.isNotEmpty) {
        s
          ..who = names[w]
          ..sure = names[w] != null;
      }
      final said = s._said;
      // «— Гульнур.»: she names herself, or he calls her: the turn tells.
      s._to = _words(said).length < 2 ? null : _called(said, names);
      s._aside = [
        for (final b in c.bits)
          if (!b.speech)
            for (final w in _words(b.text))
              if (_capital(w[0]!))
                ?(names[_low(w[0]!)] ??
                    names[_baseOf(_low(w[0]!), names.containsKey)]),
      ];
      if (s.who == null && s.her == null) {
        s.her = _ofMyself(said);
        s._hers = s.her != null;
        final told = [
          for (final b in c.bits)
            if (!b.speech) _low(b.text),
        ].join(' ');
        if (RegExp(
          '$_beg(?:ей|ее|нее|ней)$_end',
          unicode: true,
        ).hasMatch(told)) {
          s._not = true;
        } else if (RegExp(
          '$_beg(?:ему|него|нему)$_end',
          unicode: true,
        ).hasMatch(told)) {
          s._not = false;
        }
      }
    }
    out.add(s);
  }
  _solve(out, names, hers, hero);

  final count = <String, int>{};
  for (final s in out) {
    if (s.who case final w?) count[w] = (count[w] ?? 0) + 1;
  }
  return (
    lines: out,
    people: [for (final p in all) p..lines = count[p.id] ?? 0]
      ..sort((a, b) => b.lines.compareTo(a.lines)),
  );
}

/// «Маша, стой!»: the one spoken to; the last one of several.
String? _called(String said, Map<String, String> names) {
  String? out;
  for (final m in _words(said)) {
    if (!_capital(m[0]!)) continue;
    final l = _low(m[0]!);
    final id = names[l] ?? names[_baseOf(l, names.containsKey)];
    if (id == null || id == 'я') continue;
    final before = said.substring(0, m.start).trimRight();
    final after = said.substring(m.end).trimLeft();
    if (!(before.isEmpty || RegExp(r'[,.!?…]$').hasMatch(before))) continue;
    if (!(after.isEmpty || RegExp(r'^[,.!?…]').hasMatch(after))) continue;
    // «Кто? Дима?» asks of one who is not here.
    if (after.startsWith('?') && before.isNotEmpty && !before.endsWith(',')) {
      continue;
    }
    out = id;
  }
  return out;
}

/// «я пошла», «я сам»: a woman or a man says so.
bool? _ofMyself(String said) {
  final m = RegExp(
    '$_begя\\s+(?:(?:не|уже|бы|тоже|просто|так|всё|все|ведь|и|только|'
    'правда|тебя|тебе|вас|вам|его|её|ее|это|никогда|сразу)\\s+)*'
    r'(\p{L}+)',
    unicode: true,
    caseSensitive: false,
  ).firstMatch(said);
  if (m == null) return null;
  final w = _low(m[1]!);
  if (w == 'сама' ||
      RegExp(r'.(?:ла|лась|рада|должна|готова|шла)$').hasMatch(w)) {
    return true;
  }
  if (w == 'сам' ||
      RegExp(r'.(?:[аеиоуыя]л|лся|рад|должен|готов|шел)$').hasMatch(w)) {
    return false;
  }
  return null;
}

/// Words that point at a man or a woman.
const _pointer = {
  'он': false, 'его': false, 'ему': false, 'него': false, 'нему': false, //
  'она': true, 'ее': true, 'ей': true, 'нее': true, 'ней': true,
};

final _nods = RegExp(
  r'кивну|кивал|покачал|мотну|помота|молч|пожал|не ответил|ничего не|'
  r'развел',
);

/// Notes in every line of talk what is told just before it; gives back
/// those with something told.
List<Spoken> _toldBefore(
  List<Spoken> all,
  Map<String, String> names,
  Map<bool, String?> hero,
) {
  final out = <Spoken>[];
  var told = <Spoken>[];
  var part = -1;
  for (final s in all) {
    if (s.scene || s.part != part) told = [];
    part = s.part;
    if (s.scene) continue;
    if (!s.talks) {
      told.add(s);
      continue;
    }
    if (told.isNotEmpty) {
      s._met = [
        for (final t in told)
          for (final w in _words(t.text))
            ?names[_low(w[0]!)] ?? hero[_pointer[_low(w[0]!)]],
      ].where((id) => id != 'я').toList();
      s._of = _about(told, names.containsKey);
      // «Она кивнула, заперла дверь и протянула ладонь» is more than a nod.
      final close = _low(told.last.text.split(RegExp(r'(?<=[.!?…])\s+')).last);
      s._nod = close.length < 70 && _nods.hasMatch(close);
      s._long = told.fold(0, (a, t) => a + t.text.length);
      told = [];
      out.add(s);
    }
  }
  return out;
}

/// Names nobody named: a dialogue goes by turns.
void _solve(
  List<Spoken> all,
  Map<String, String> names,
  Map<String, bool?> hers,
  Map<bool, String?> hero,
) {
  // Those met lately, the last one first.
  final met = <String>[];
  // «Я хотела ещё, — сказал он»: such a hero may speak of himself so.
  final either = <String>{
    for (final s in all)
      if (s.talks && s.her != null && !s._hers)
        if (hero[s.her] case final h? when s.who == null || s.who == h)
          if (_ofMyself(s._said) case final said? when said != s.her) h,
  };
  final after = _toldBefore(all, names, hero);
  for (final h in [false, true]) {
    final id = hero[h];
    if (id == null) continue;
    var other = 0, own = 0;
    for (final s in after) {
      if (s._of?.who != '' || s._of?.her != h) continue;
      if (_ofMyself(s._said) case final said?) said == h ? own++ : other++;
    }
    if (other > 1 && other > own) either.add(id);
  }
  bool fits(String id, bool? her) =>
      her == null || hers[id] == null || hers[id] == her;
  String? last(List<String> of, bool? her, [String? not]) =>
      of.where((id) => id != not && hers[id] == her).firstOrNull ??
      hero[her] ??
      of.where((id) => id != not && fits(id, her)).firstOrNull;

  void block(List<Spoken> b, List<String> before) {
    final around = [...before];
    void meet(String id) => around
      ..remove(id)
      ..insert(0, id);

    /// Who else there is in this talk, the nearest first.
    List<String> others(int i) => [
      for (final near in [
        for (var d = 1; d < b.length; d++) ...[
          if (i - d >= 0) b[i - d].who,
          if (i + d < b.length) b[i + d].who,
        ],
        for (final s in b) s._to,
        ...before,
        for (final s in b) ...s._met.reversed,
        hero[false],
        hero[true],
      ])
        if (near != null && near != byOthers) near,
    ];
    String pick(int i, Iterable<String?> of, {String? not, String? rather}) {
      final s = b[i];
      final can = [
        for (final id in of)
          if (id != null &&
              id != not &&
              id != s._to &&
              (fits(id, s.her) || s._hers && either.contains(id)))
            id,
      ];
      bool likely(String id) =>
          id != rather && (s._not == null || hers[id] != s._not);
      return can.where(likely).firstOrNull ??
          can.firstOrNull ??
          // «Я хотела» may be said by him in such a story.
          (s._hers
              ? of
                    .where((id) => id != null && id != not && id != s._to)
                    .firstOrNull
              : null) ??
          byOthers;
    }

    // Before the first named one: back from it, by turns.
    final first = b.indexWhere(
      (s) => s.who != null || s.her != null && !s._hers,
    );
    if (first > 0 && b[first].who != null && b.first._of == null) {
      for (var i = first - 1; i >= 0; i--) {
        b[i].who = pick(i, [
          if (i + 2 < b.length) b[i + 2].who,
          b[i + 1]._to,
          ...others(i),
        ], not: b[i + 1].who);
      }
    }
    int told(int i) => b[i]._long;
    String? two;
    for (final (i, s) in b.indexed) {
      s._met.forEach(meet);
      // Who the telling before it is about.
      final of = switch (s._of) {
        null => null,
        final o when o.who.isEmpty => last(around, o.her),
        final o => names[o.who],
      };
      if (of != null) meet(of);
      final prev = i > 0 ? b[i - 1].who : null;
      final next = i + 1 < b.length ? b[i + 1].who : null;
      if (s.who == null && s.her != null && !s._hers) {
        // «сказала она»: the last one it can be.
        s.who = last(around, s.her, of == null ? prev : null) ?? byOthers;
      } else if (s.who != null) {
        // Named.
      } else if (i == 0) {
        // A lone cry with nobody near is anybody's.
        s.who = pick(i, [
          if (!s._nod) of,
          if (of != null || b.length > 1) ...before.take(3),
        ]);
      } else if (s._hers &&
          prev != null &&
          prev != of &&
          of != null &&
          hero.containsValue(of) &&
          b[i - 1]._said.endsWith('?')) {
        // Asked, he answers of himself as of a woman.
        s.who = of;
      } else if (of != null &&
          s._nod &&
          b[i - 1]._said.endsWith('?') &&
          !s._said.contains('?') &&
          s._said.length < 40 &&
          prev != of) {
        // «— Боишься? Он пожал плечами. — Немного.»
        s.who = pick(i, [of], not: prev);
      } else if (of != null &&
          prev != null &&
          prev != of &&
          told(i) < 90 &&
          !b[i - 1]._said.endsWith('?') &&
          _order.hasMatch(_low(b[i - 1]._said))) {
        // «— Пройдитесь. Он прошёлся. — Ещё раз.»
        s.who = pick(i, [prev], not: of);
      } else if (of != null) {
        // «Света кивнула» was her answer; else it is she who goes on.
        s.who = s._nod && prev != of
            ? pick(i, [prev, ...others(i)], not: of)
            : pick(i, [of, b[i - 1]._to, ...others(i)]);
      } else {
        // The one named in the next line would hardly speak twice.
        s.who = pick(
          i,
          [b[i - 1]._to, two, ...others(i)],
          not: prev,
          rather: next,
        );
      }
      if (prev != null && prev != s.who) two = prev;
      for (final id in [?s._to, ...s._aside, ?s.who]) {
        if (id != byOthers) meet(id);
      }
    }
    met
      ..clear()
      ..addAll(around);
  }

  var run = <Spoken>[];
  var told = <Spoken>[];
  void close() {
    if (run.isNotEmpty) block(run, [...met]);
    run = [];
  }

  var part = -1;
  for (final s in all) {
    if (s.scene || s.part != part) {
      close();
      told = [];
      if (s.part != part) met.clear();
      part = s.part;
      if (s.scene) continue;
    }
    if (!s.talks) {
      told.add(s);
      // A long telling between: another talk.
      if (told.length > 2) close();
      continue;
    }
    told = [];
    run.add(s);
  }
  close();
}
