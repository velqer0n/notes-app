import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/anilist.dart';
import 'package:notty/data/char_facts.dart';
import 'package:notty/data/character.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/profile.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/shikimori_import.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  test('facts written in a description', () {
    final f = factsFromText(
      'Тика Фудзивара — секретарь студсовета. Ей 16 лет.\n'
      'День рождения: 3 марта\nРост: 159 см\nГруппа крови: A\n'
      'Она весёлая и всегда приходила на помощь, родилась в богатой семье.',
    );
    expect(f.age, '16');
    expect(f.birthday, '3 марта');
    expect(f.height, '159 см');
    expect(f.blood, 'A');
    expect(f.gender, 'Женский');

    final m = factsFromText(
      'Самурай, родился в Сацуме. Он был простым воином и стал легендой. '
      '17-летний юноша.',
    );
    expect(m.gender, 'Мужской');
    expect(m.age, '17');
    // «500 лет назад» is no age; mixed text gives no gender.
    final none = factsFromText('Это случилось 500 лет назад. Он и она.');
    expect(none.age, '');
    expect(none.gender, '');
  });

  test('a description cut by its own headings', () {
    final ch = Node(id: 'c', type: NodeType.note)
      ..text =
          'Вице-президент.\n\nХарактер\nСпокойный и умный.\n\n'
          'Внешность: высокий, светлые волосы.\nПрошлое\nРос в Токио.';
    expect(splitIntoSections(ch), 3);
    expect(ch.text, 'Вице-президент.');
    expect(
      {for (final s in ch.sections) s.title: s.text},
      {
        'Характер': 'Спокойный и умный.',
        'Внешность': 'высокий, светлые волосы.',
        'История': 'Рос в Токио.',
      },
    );
    // Again: nothing more to cut.
    expect(splitIntoSections(ch), 0);
  });

  test('AniList: fields, «__Height:__», names in any order', () {
    final page = parseAnilistCharacters({
      'data': {
        'Media': {
          'characters': {
            'pageInfo': {'hasNextPage': false},
            'nodes': [
              {
                'id': 1,
                'name': {
                  'full': 'Toyohisa Shimazu',
                  'native': '島津豊久',
                  'alternative': <String>[],
                },
                'gender': 'Male',
                'age': '30',
                'bloodType': null,
                'dateOfBirth': {'month': 6, 'day': 1},
                'description':
                    '__Height:__ 175 cm\n__Hair:__ Black\nA samurai.',
              },
              {
                'id': 2,
                'name': {'full': 'Olminu', 'native': null},
                'gender': 'Female',
                'age': 'Teen',
              },
            ],
          },
        },
      },
    });
    expect(page.more, isFalse);
    final t = matchAniChar(page.chars, ['Shimazu, Toyohisa'])!;
    final f = t.facts;
    expect(f.gender, 'Мужской');
    expect(f.age, '30');
    expect(f.birthday, '1 июня');
    expect(f.height, '175 см');
    expect(f.hair, 'чёрные');
    expect(matchAniChar(page.chars, ['Олмину'])?.id, isNull);
    expect(page.chars[1].facts.age, ''); // «Teen» says nothing
  });

  test(
    'cast enriched: AniList, text, appearances; nothing overwritten',
    () async {
      final (_, v) = await newVault();
      final services = FakeServices(await tempDir());
      services.graphql = (body) {
        final q = '${(body as Map)['query']}';
        if (!q.contains('Media(idMal')) return null;
        return {
          'data': {
            'Media': {
              'characters': {
                'nodes': [
                  {
                    'id': 7,
                    'name': {'full': 'Toyohisa Shimazu'},
                    'gender': 'Male',
                    'age': '30',
                    'dateOfBirth': {'month': 6, 'day': 1},
                  },
                ],
              },
            },
          },
        };
      };
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Скитальцы',
        template: 'title',
      );
      final s1 = TitlePart(count: 12, src: 'a31339');
      final ova = TitlePart(kind: 'OVA / спешл', count: 1, src: 'a99');
      t.titleParts = [s1, ova];
      final ch = await v.createNode(
        NodeType.note,
        null,
        title: 'Тоёхиса Симадзу',
        template: 'character',
      );
      ch.text = 'Рост: 180 см. Он был самураем.';
      ch.profile = [ProfileItem('Возраст', '19')];
      const c = ShikiCharacter(id: 5, name: 'Toyohisa Shimazu', russian: '');
      final count = await enrichCast(
        v,
        services,
        t,
        [(ch, c)],
        roles: {
          31339: [c],
          99: const [],
        },
        animeIds: [31339],
      );
      expect(ch.str('gender'), 'Мужской');
      expect(ch.profileValue('Возраст'), '19'); // written by hand: stays
      expect(ch.profileValue(birthdayKey), '1 июня');
      expect(ch.profileValue('Рост'), '180 см'); // from the text
      expect(ch.appears, {'${t.id}:${s1.id}'});
      expect(count.bits, ['пол — 1', 'ДР — 1', 'рост — 1', 'появлений — 1']);
    },
  );
}
