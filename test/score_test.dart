import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/score.dart';

const _text = '''
#разметка 1
@Гульнур: голос=Марта, высота=ниже, темп=0,9
@Жасуля мысли: голос=Роман

#часть: Попутчица
«Пожалуйста» | кто=Жасуля | манера=Мольба | пауза=1,5
«Пожалуйста» | кто=Мадина
«— Замычал» | состояние=кляп начать | звук=замок:3 до
«Ленту она сматывала» | состояние=кляп стоп
«Она нажала» | фон=гудение:3 начать
#часть: 2
«Подругу зовут Аня» | повтор=Попутчица:«Аня»+«Со школы» через=динамик до
''';

const _phrases = [
  (0, 'Пожалуйста, не надо.'),
  (0, 'Она молчала.'),
  (0, '— Пожалуйста, — сказала она.'),
  (0, 'Замычал он глухо.'),
  (0, 'Мотор гудел.'),
  (0, 'Лёнту она сматывала медленно.'),
  (0, 'Она нажала кнопку.'),
  (1, 'Подругу зовут'),
  (1, 'Аня.'),
];

void main() {
  test('a score is read', () {
    final s = readScore(_text);
    expect(s.troubles, isEmpty);
    expect(
      (s.roles[0].voice, s.roles[0].pitch, s.roles[0].speed),
      ('Марта', 0.92, 0.9),
    );
    expect(s.roles[1].name, 'Жасуля мысли');
    final l = s.lines;
    expect((l[0].who, l[0].manner, l[0].pause), ('Жасуля', 'мольба', 1.5));
    expect((l[2].cues[0].name, l[2].cues[0].on), ('кляп', true));
    expect(
      (l[2].cues[1].name, l[2].cues[1].level, l[2].cues[1].before),
      ('замок', 3, true),
    );
    expect((l[4].cues[0].name, l[4].cues[0].level), ('гудение', 3));
    final r = l[5].repeat!;
    expect(
      (r.part, r.quotes.join('/'), r.through, r.before),
      ('Попутчица', 'Аня/Со школы', 'динамик', true),
    );
  });

  test('lines find their phrases in order, states last till the stop', () {
    final (at, bad) = placeScore(readScore(_text), _phrases, [
      'Попутчица',
      'Разбор',
    ]);
    expect(bad, isEmpty);
    // The same word twice: the second line is of the second one.
    expect(at[0]!.single.who, 'Жасуля');
    expect(at[2]!.single.who, 'Мадина');
    // Words that run over the end of a piece.
    expect(at[7]!.single.repeat, isNotNull);
    expect(
      [for (final s in statesOf(at, _phrases)) s.contains('кляп')],
      [false, false, false, true, true, false, false, false, false],
    );
  });

  test('a state does not outlive its part', () {
    final s = readScore('#часть: 1\n«Она нажала» | состояние=повязка начать');
    final (at, _) = placeScore(s, _phrases, ['Попутчица', 'Разбор']);
    expect(statesOf(at, _phrases)[6], {'повязка'});
    expect(statesOf(at, _phrases)[7], isEmpty);
  });

  test('what is wrong is told by lines, the rest works', () {
    final (at, bad) = placeScore(
      readScore(
        '«Мотор гудел» | пауза=много\n'
        '«Она молчала» | пауза=1\n'
        '«Нет такого» | пауза=1\n'
        '«Она нажала» | фон=гудение | цвет=синий\n'
        '«Замычал»\n'
        '#часть: Третья\n«Аня» | пауза=1\n«Аня» | пауза=2',
      ),
      _phrases,
      ['Попутчица', 'Разбор'],
    );
    expect([for (final (n, _) in bad) n], [1, 2, 3, 4, 4, 5, 7]);
    expect(bad[1].$2, contains('не по порядку'));
    expect(at.keys, [4, 6]);
  });
}
