import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/speech.dart';
import 'package:notty/data/story.dart';
import 'package:notty/services/read_aloud.dart';

/// «кто: слова / автор: слова» of every line.
List<String> read(
  String text, {
  List<Person> people = const [],
  Map<String, String> fixes = const {},
}) {
  final r = readStory(
    [
      for (final (i, l) in text.trim().split('\n').indexed)
        (part: 0, item: i + 1, id: 'p', text: l, marked: l, scene: l == '***'),
    ],
    people: people,
    fixes: fixes,
  );
  final by = {for (final p in r.people) p.id: p.name};
  return [
    for (final s in r.lines)
      if (!s.scene)
        [
          for (final b in s.bits)
            '${b.speech ? by[s.who] ?? '?' : '_'}'
                '${b.mood == Mood.plain ? '' : '(${b.mood.name})'}: ${b.text}',
        ].join(' / '),
  ];
}

void main() {
  void check(String name, String text, List<String> want) =>
      test(name, () => expect(read(text), want));

  setUpAll(() => openPlain(File('assets/say/words.txt.gz').readAsBytesSync()));

  List<String> people(String text) {
    final l = text.trim().split('\n');
    return [for (final p in findPeople(l)) p.name];
  }

  test('ordinary words are nobody, however they are written', () {
    expect(
      people('''
*Сначала дышать.* Он сел. *Остановиться* было нельзя.
— Тише, — сказала Мадина.
Стучала дверь. *Зад* болел.
Сначала крикнула Мадина, потом все.
Стучала, стучала, крикнула. Голос к ней вернулся прежний.
— ЗАД! — крикнула Мадина. — Убери ЗАД!
'''),
      ['Мадина'],
    );
    // A nickname is written with a capital where others are not.
    expect(
      people('''
— Да, — сказала вдруг Лиса.
— Нет, — ответил ей Рен и увидел, что Лиса ушла.
'''),
      ['Лиса', 'Рен'],
    );
  });

  test('those found before by mistake go, what the user made stays', () {
    final all = [
      Person(id: 'стучала', name: 'Стучала'),
      Person(id: 'зад', name: 'Зад', role: VoiceRole('M1')),
      Person(id: 'голос', name: 'Голос', own: true),
      Person(id: 'я', name: 'Я (рассказчик)'),
      Person(id: 'гульнур', name: 'Гульнур'),
    ];
    final told = [
      for (var i = 0; i < 8; i++) 'Он вошёл. Стучала дверь.',
      '— Иди, — сказала Гульнур.',
    ];
    expect(strayPeople(told, all), {'стучала', 'зад', 'я'});
  });

  check(
    'a hero with no name is somebody too',
    '''
Мадина открыла дверь.
— Заходи, — сказала она.
— Спасибо, — сказал он.
— Ключи.
— Зачем? — спросил он.
— Чтобы не утонули.
— Ладно, — вздохнул он.
Он долго смотрел в ковёр.
— Я не знаю.
— Знаешь. «Мне было мало».
— Мне... мало.
— Не хитри.
''',
    [
      '_: Мадина открыла дверь.',
      'Мадина: Заходи, / _: сказала она.',
      'Он: Спасибо, / _: сказал он.',
      'Мадина: Ключи.',
      'Он: Зачем? / _: спросил он.',
      'Мадина: Чтобы не утонули.',
      'Он(tired): Ладно, / _: вздохнул он.',
      '_: Он долго смотрел в ковёр.',
      'Он: Я не знаю.',
      'Мадина: Знаешь. «Мне было мало».',
      'Он: Мне... мало.',
      'Мадина: Не хитри.',
    ],
  );

  check(
    'in stars: thoughts, a word leaned on, an act',
    '''
— М-м-м, — сказал Рен. *Не надо. Оставь.*
Ты замёрз. *Ничего, пойду быстрее*
*Ты этого хочешь.*
— Я *очень* рад, — сказал Рен.
— Стой! *Не плачь — нельзя.* — сказал Рен.
Он *сам* пришёл.
— Ну *тихо смеётся* ладно, — сказал Рен.
Это **важно, очень важно.**''',
    [
      'Рен: М-м-м, / _: сказал Рен. / _(thought): Не надо. Оставь.',
      '_: Ты замёрз. / _(thought): Ничего, пойду быстрее',
      '_(thought): Ты этого хочешь.',
      'Рен: Я *очень* рад, / _: сказал Рен.',
      'Рен: Стой! / _(thought): Не плачь — нельзя. / _: сказал Рен.',
      '_: Он *сам* пришёл.',
      'Рен: Ну / Рен(laugh): ладно, / _: сказал Рен.',
      '_: Это **важно, очень важно.**',
    ],
  );

  check(
    'dashes without rules, names once',
    '''
-я не хочу этого, сказала Лена и пошла дальше
- стой, говорит маша
- не хочу
- да постой же''',
    [
      'Лена: я не хочу этого, / _: сказала Лена и пошла дальше',
      'Маша: стой, / _: говорит маша',
      'Лена: не хочу',
      'Маша: да постой же',
    ],
  );

  check(
    'by the rules of print',
    '''
— Привет, — сказала Аки. — Ты давно здесь?
— Нет, — ответил Рен, — только пришёл.
— Врёшь! — крикнула она.
— Немного.
Аки отвернулась к окну.
— Мог бы и позвонить.''',
    [
      'Аки: Привет, / _: сказала Аки. / Аки: Ты давно здесь?',
      'Рен: Нет, / _: ответил Рен, / Рен: только пришёл.',
      'Аки(loud): Врёшь! / _: крикнула она.',
      'Рен: Немного.',
      '_: Аки отвернулась к окну.',
      'Аки: Мог бы и позвонить.',
    ],
  );

  check(
    'roles with notes in brackets',
    '''
Аки (зло): Ты обещал!
Рен: Прости.
Рен (улыбается): Я больше не буду. (вздыхает) Честно.
Юи [шёпотом] — Тише вы.''',
    [
      'Аки(angry): Ты обещал!',
      'Рен: Прости.',
      'Рен(smile): Я больше не буду. / Рен(tired): Честно.',
      'Юи(whisper): Тише вы.',
    ],
  );

  check(
    'a colon in the telling is no role',
    '''
Она знала одно: пора идти.
Важно: дождь не кончался.''',
    ['_: Она знала одно: пора идти.', '_: Важно: дождь не кончался.'],
  );

  check(
    'called by name: another one answers',
    '''
Лена и Маша шли домой.
— Маша, стой! — сказала Лена.
— Чего тебе?
— Маша, ну подожди.
— Лена, отстань.''',
    [
      '_: Лена и Маша шли домой.',
      'Лена: Маша, стой! / _: сказала Лена.',
      'Маша: Чего тебе?',
      'Лена: Маша, ну подожди.',
      'Маша: Лена, отстань.',
    ],
  );

  check(
    'named only in the third line',
    '''
— Кто там?
— Это я.
— Заходи, — сказала Лена.
— Спасибо, — ответил Олег.''',
    [
      'Лена: Кто там?',
      'Олег: Это я.',
      'Лена: Заходи, / _: сказала Лена.',
      'Олег: Спасибо, / _: ответил Олег.',
    ],
  );

  check(
    'words after the telling, in one line',
    '''
Лена вздохнула. — Ладно, пойдём.
Рен кивнул: — Пойдём.
Маша крикнула: «Подождите меня!»
«Не ждём», — сказал Рен.
Она читала «Войну и мир» весь вечер.''',
    [
      '_: Лена вздохнула. / Лена(tired): Ладно, пойдём.',
      '_: Рен кивнул: / Рен: Пойдём.',
      '_: Маша крикнула: / Маша(loud): Подождите меня!',
      'Рен: Не ждём / _: сказал Рен.',
      '_: Она читала «Войну и мир» весь вечер.',
    ],
  );

  check(
    'people without names, and «я»',
    '''
— Документы, — сказал охранник.
— Вот, — ответила я.
— Проходите.
— Спасибо, я сама найду.''',
    [
      'Охранник: Документы, / _: сказал охранник.',
      'Я (рассказчик): Вот, / _: ответила я.',
      'Охранник: Проходите.',
      'Я (рассказчик): Спасибо, я сама найду.',
    ],
  );

  check(
    'the one told to is not the one who says',
    '''
— Держи, — сказал Рен Маше.
— Спасибо, — сказала Рену Маша.
— Не за что, — тихо сказал ему Рен.''',
    [
      'Рен: Держи, / _: сказал Рен Маше.',
      'Маша: Спасибо, / _: сказала Рену Маша.',
      'Рен: Не за что, / _: тихо сказал ему Рен.',
    ],
  );

  check(
    'a dash inside words is not the author',
    '''
— Нет, — я устал, — сказал Рен.
— Лена — моя сестра.
— Он сказал, что придёт.
— Я спросил, а она молчит.''',
    [
      'Рен: Нет, / Рен: я устал, / _: сказал Рен.',
      '?: Лена — моя сестра.',
      'Рен: Он сказал, что придёт.',
      '?: Я спросил, а она молчит.',
    ],
  );

  check(
    'the deed instead of the verb',
    '''
— Отстань! — Лена хлопнула дверью. — Надоел!
— Лена! — Рен бросился за ней.''',
    [
      'Лена: Отстань! / _: Лена хлопнула дверью. / Лена: Надоел!',
      'Рен: Лена! / _: Рен бросился за ней.',
    ],
  );

  check(
    'a new scene begins its own talk',
    '''
— Пока, — сказала Лена.
— Пока, — сказал Рен.
***
— Есть кто? — спросил Олег.
— Нет никого, — ответила Маша.
— Жаль.''',
    [
      'Лена: Пока, / _: сказала Лена.',
      'Рен: Пока, / _: сказал Рен.',
      'Олег: Есть кто? / _: спросил Олег.',
      'Маша: Нет никого, / _: ответила Маша.',
      'Олег: Жаль.',
    ],
  );

  test('one put right puts right those after it', () {
    const t = '''
— Привет, — сказала Лена.
— Привет, — сказал Рен.
— Ну что?
— Ничего.
— Ладно.''';
    expect(read(t)[2], 'Лена: Ну что?');
    final fixed = read(t, fixes: {lineKey('p', '— Ну что?'): 'рен'});
    expect(fixed.sublist(2), ['Рен: Ну что?', 'Лена: Ничего.', 'Рен: Ладно.']);
    expect(
      read(t, fixes: {lineKey('p', '— Ладно.'): byAuthor}).last,
      '_: — Ладно.',
    );
  });

  test('other names are one and the same', () {
    final r = readStory(
      [
        for (final (i, l) in const [
          '— Да, — сказала Маша.',
          '— Нет, — сказал Рен.',
          '— Да, — сказала Мария.',
        ].indexed)
          (part: 0, item: i + 1, id: 'p', text: l, marked: l, scene: false),
      ],
      people: [
        Person(id: 'маша', name: 'Маша', also: ['Мария']),
      ],
    );
    expect([for (final l in r.lines) l.who], ['маша', 'рен', 'маша']);
    expect({for (final p in r.people) p.id: p.lines}, {'маша': 2, 'рен': 1});
  });

  check(
    'a run of quotes and a talk of three',
    '''
Вошли Лена, Рен и Олег.
«Кто первый?» — спросил Олег.
«Я», — ответила Лена.
«Нет, я!» — перебил её Рен.
Все засмеялись.
— Тогда бросим монетку, — предложил Олег, доставая рубль. — Орёл или решка?
— Орёл!
— Решка, — вздохнул Рен.''',
    [
      '_: Вошли Лена, Рен и Олег.',
      'Олег: Кто первый? / _: спросил Олег.',
      'Лена: Я / _: ответила Лена.',
      'Рен: Нет, я! / _: перебил её Рен.',
      '_: Все засмеялись.',
      'Олег: Тогда бросим монетку, / _: предложил Олег, доставая рубль. / Олег: Орёл или решка?',
      'Лена: Орёл!',
      'Рен(tired): Решка, / _: вздохнул Рен.',
    ],
  );

  check(
    'small letters and no marks at all',
    '''
привет сказала маша
-привет сказал он
-ты где был спросила маша
-дома''',
    [
      '_: привет сказала маша',
      '?: привет / _: сказал он',
      'Маша: ты где был / _: спросила маша',
      '?: дома',
    ],
  );

  test('women and men are told apart', () {
    final p = findPeople(const [
      '— Да, — сказала Лена.',
      '— Нет, — сказал Рен.',
      '— Да, — сказала Лена.',
      '— Хм, — протянул старик.',
    ]);
    expect(
      {for (final x in p) x.name: x.her},
      {'Лена': true, 'Рен': false, 'Старик': false},
    );
  });

  test('thoughts are read by their own voice, without the stars', () {
    // From a story as it is kept: there the stars are already leaned words.
    final story = Node(id: 's', type: NodeType.note, title: 'т')
      ..sections = [
        Section()..write([
          Block(
            text:
                '— М-м-м, — сказал Рен. *Не надо. Оставь.*\n'
                '*Сам делал.*\n'
                '— Это *очень* плохо, — сказал Рен.\n'
                '*— Привет, — сказал Рен.*\n'
                '— Нет. *тихо смеётся* Не дам.',
          ),
        ], DateTime(2026)),
      ];
    final lines = storyLines(story);
    expect(lines.first.text, isNot(contains('*')));
    final p = phrasesOf(lines, [(lines.first.id, '')]);
    expect(
      [for (final x in p) (x.who, x.raw)],
      [
        ('рен', 'М-м-м,'),
        (byAuthor, 'сказал Рен.'),
        (byThoughts, 'Не надо. Оставь.'),
        (byThoughts, 'Сам делал.'),
        ('рен', 'Это очень плохо,'),
        (byAuthor, 'сказал Рен.'),
        ('рен', 'Привет,'),
        (byAuthor, 'сказал Рен.'),
        (byOthers, 'Нет.'),
        (byOthers, 'Не дам.'),
      ],
    );
    expect(p[2].mood, Mood.thought);
    expect(p.last.mood, Mood.laugh);
    // Where they stand is counted in the text one sees.
    expect(lines.first.text.substring(p[2].from, p[2].to), 'Не надо. Оставь.');

    final n = Node(id: 'n', type: NodeType.note, title: 'т');
    final c = Cast.of(n)
      ..author = VoiceRole('F1')
      ..parts = ['a', 'b'];
    expect(c.roleOf(byThoughts, part: 'a').voice, 'F1');
    c
      ..give(byThoughts, VoiceRole('M2'))
      ..give(byThoughts, VoiceRole('F4'), '>b')
      ..keep(n);
    final again = Cast.of(n)..parts = ['a', 'b'];
    expect(again.roleOf(byThoughts, part: 'a').voice, 'M2');
    expect(again.roleOf(byThoughts, part: 'b').voice, 'F4');
    expect(again.roleOf(byAuthor, part: 'b').voice, 'F1');
  });
}
