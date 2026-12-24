import '../data/models.dart';
import '../data/score.dart';
import '../data/speech.dart';
import 'read_aloud.dart';
import 'voice_store.dart';

/// The phrases of a story after its «Разметка» was laid over them.
class Directed {
  final List<Phrase> phrases;
  final List<ScoreTrouble> troubles;

  /// Lines that found their words.
  final int found;

  /// Orders understood that cannot be heard yet: sounds, background, places,
  /// repeats.
  final int silent;
  const Directed(this.phrases, this.troubles, this.found, this.silent);
}

String scoreOf(Node n) => n.data['score'] as String? ?? '';

String _low(String s) =>
    s.trim().toLowerCase().replaceAll('ё', 'е').replaceAll(RegExp(r'\s+'), ' ');

/// «Жасуля» → her id; the author and the thoughts have names too.
String? whoOf(String name, Cast cast) {
  final low = _low(name);
  if (const {'автор', 'рассказчик', 'рассказчица'}.contains(low)) {
    return byAuthor;
  }
  if (low == 'мысли' || low.endsWith(' мысли') || low.startsWith('мысли ')) {
    return byThoughts;
  }
  for (final p in cast.people) {
    if ([p.name, ...p.also].any((n) => _low(n) == low)) return p.id;
  }
  return null;
}

/// A voice by its name («Марта»), by whose it is («Жасуля»), or simply
/// «мужской» / «женский».
VoiceRole? voiceBy(String name, Cast cast) {
  final low = _low(name);
  for (final v in VoiceStore.voices) {
    if (_low(v.name) == low) return VoiceRole(v.id);
  }
  final her = low.startsWith('женск')
      ? true
      : low.startsWith('мужск')
      ? false
      : null;
  if (her != null) {
    final all = her ? cast.women : cast.men;
    if (all.voice.isNotEmpty) return all;
    final id =
        VoiceStore.instance.of(her: her).firstOrNull ??
        VoiceStore.voices.firstWhere((v) => v.her == her).id;
    return VoiceRole(id);
  }
  final who = whoOf(name, cast);
  if (who == null) return null;
  final r = cast.roleOf(who, her: cast.byId(who)?.her);
  return r.voice.isEmpty ? null : r;
}

/// Lays the score over the phrases. A line speaks of the whole reply (or
/// thought, or stretch of the author's words) from the words it names on, up
/// to the next line; the pause comes after it.
Directed direct(
  List<Phrase> phrases,
  String text,
  List<String> partNames,
  Cast cast,
) {
  final score = readScore(text);
  final plain = [for (final p in phrases) (p.part, p.item < 0 ? '' : p.raw)];
  final (placed, bad) = placeScore(score, plain, partNames);
  final troubles = [...bad];
  final out = [...phrases];
  var found = 0, silent = 0;
  bool same(Phrase a, Phrase b) =>
      a.part == b.part && a.item == b.item && a.bit == b.bit;

  for (final MapEntry(key: i, value: lines) in placed.entries) {
    var end = i + 1;
    while (end < phrases.length &&
        same(phrases[i], phrases[end]) &&
        !placed.containsKey(end)) {
      end++;
    }
    for (final l in lines) {
      found++;
      void trouble(String s) => troubles.add((l.at, s));
      String? who;
      VoiceRole? role;
      Mood? mood;
      if (l.who case final w?) {
        who = whoOf(w, cast);
        if (who == null) trouble('Нет персонажа «$w»');
      }
      if (l.voice case final v?) {
        role = voiceBy(v, cast);
        if (role == null) trouble('Нет голоса «$v»');
      }
      if (l.manner case final m?) {
        mood = mannerOf(m);
        if (mood == null) trouble('Не знаю манеру «$m»');
      }
      if (who != null && mood == null) {
        if (who == byThoughts) {
          mood = Mood.thought;
        } else if (phrases[i].mood == Mood.thought) {
          mood = Mood.plain;
        }
      }
      silent += [
        if (l.place != null) 1,
        if (l.repeat != null) 1,
        for (final c in l.cues)
          if (c.kind != 'состояние') 1,
      ].length;
      for (var k = i; k < end; k++) {
        out[k] = out[k].but(
          who: who,
          role: role,
          mood: mood,
          gap: k == end - 1 ? l.pause : null,
        );
      }
    }
  }

  // The states: whose they are is said, or it is the one who speaks there.
  final gagged = <String>{};
  for (var i = 0; i < out.length; i++) {
    if (i > 0 && out[i].part != out[i - 1].part) gagged.clear();
    for (final l in placed[i] ?? const <ScoreLine>[]) {
      for (final c in l.cues) {
        if (c.kind != 'состояние' || c.name != 'кляп') continue;
        final w = out[i].who;
        final whose = c.whose.isEmpty
            ? (w == byAuthor || w == byThoughts ? null : w)
            : whoOf(c.whose, cast);
        if (c.on!) {
          if (whose == null) {
            troubles.add((
              l.at,
              c.whose.isEmpty
                  ? 'Чей кляп? Напишите «кляп Имя начать»'
                  : 'Нет персонажа «${c.whose}»',
            ));
          } else {
            gagged.add(whose);
          }
        } else if (whose == null) {
          gagged.clear();
        } else {
          gagged.remove(whose);
        }
      }
    }
    if (gagged.contains(out[i].who)) out[i] = out[i].but(gag: true);
  }
  troubles.sort((a, b) => a.$1.compareTo(b.$1));
  return Directed(out, troubles, found, silent);
}

/// The «@Имя: голос=…» lines, put among the voices of the story, where they
/// can be changed by hand afterwards. Returns what did not work out.
List<ScoreTrouble> takeRoles(String text, Cast cast, {bool shared = false}) {
  final score = readScore(text);
  final bad = <ScoreTrouble>[];
  for (final r in score.roles) {
    final who = whoOf(r.name, cast);
    if (who == null) {
      bad.add((r.at, 'Нет персонажа «${r.name}»'));
      continue;
    }
    final v = r.voice == null ? null : voiceBy(r.voice!, cast);
    if (r.voice != null && v == null) {
      bad.add((r.at, 'Нет голоса «${r.voice}»'));
    }
    if (v == null && r.pitch == null && r.speed == null) continue;
    final was = cast.roleOf(who, her: cast.byId(who)?.her);
    cast.give(
      who,
      VoiceRole(
        v?.voice ?? was.voice,
        r.speed ?? (v ?? was).speed,
        r.pitch ?? (v ?? was).pitch,
      ),
      // Voices common for a folder are not touched by one of its stories.
      shared ? '*' : '',
    );
  }
  return bad;
}

/// What another program needs to write a score for this very story.
String scoreAsk(Node node, List<String> partNames, Cast cast) {
  final b = StringBuffer(scoreRules)
    ..writeln()
    ..writeln(
      'Голоса: ${[for (final v in VoiceStore.voices) '${v.name} (${v.about})'].join('; ')}.',
    )
    ..writeln(
      'Персонажи: ${cast.people.isEmpty ? 'не найдены' : [for (final p in cast.people) '${p.name}${p.her == null
                  ? ''
                  : p.her!
                  ? ' (жен.)'
                  : ' (муж.)'}'].join(', ')}.',
    )
    ..writeln()
    ..writeln('ТЕКСТ РАССКАЗА')
    ..writeln();
  var part = -1;
  for (final l in storyLines(node)) {
    if (l.part != part) {
      part = l.part;
      b
        ..writeln('#часть: ${partNames[part]}')
        ..writeln();
    }
    b
      ..writeln(l.scene ? '***' : l.marked)
      ..writeln();
  }
  return b.toString();
}

const scoreRules = '''
Сделай разметку для чтения рассказа вслух. Ответ — только разметка, обычным текстом, без пояснений. Текст рассказа не меняй и не повторяй.

ФОРМАТ
#разметка 1
@Имя: голос=Марта, высота=ниже, темп=медленно
@Мысли: голос=Роман
#часть: Название части
«Первые слова фразы» | кто=Имя | манера=приказ | пауза=1.5

ПРАВИЛА
1. Одна строка — одна реплика, мысль или кусок слов автора. В «ёлочках» — её первые слова, 2–5 слов точь-в-точь как в тексте, без тире и звёздочек. Действует до конца реплики или до следующей строки разметки.
2. Строки идут по порядку текста. Размечай только то, что должно звучать не как обычно: остальное прочтётся само.
3. @Имя действует на весь рассказ: голос, высота (намного ниже, ниже, обычно, выше, намного выше), темп (очень медленно, медленно, обычно, быстро, очень быстро). @Автор и @Мысли — тоже можно.
4. #часть — перед строками каждой части, название как в рассказе.
5. кто= — если реплику говорит не тот, на кого можно подумать.
6. голос= у отдельной строки меняет голос только этой фразы: имя голоса, имя персонажа, «мужской» или «женский».
7. манера= одно из: приказ, угроза, насмешка, похвала, мольба, просьба, стыд, послушание, дрожь, громко, зло, шёпот, грустно, смех, улыбка, устало, испуганно, нежно.
8. пауза= — тишина ПОСЛЕ фразы, в секундах, от 0 до 10.
9. состояние=кляп Имя начать — с этой фразы Имя говорит глухо; состояние=кляп Имя стоп — с этой фразы опять ясно. Само кончается с частью. Так же «повязка».
10. Можно сразу писать и то, что заработает позже: звук=замок до (или после), фон=гудение:2 начать / стоп (1–3 — громкость), место=машина, повтор=Часть:«слова» через=динамик после.
''';
