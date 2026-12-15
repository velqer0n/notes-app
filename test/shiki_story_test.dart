import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/data/title_parts.dart';

// Live franchise answers of Shikimori (saved in test/fixtures).
(Set<int>, Map<int, String>) _story(int id) {
  final json = jsonDecode(
    File('test/fixtures/shiki_franchise_$id.json').readAsStringSync(),
  );
  final names = {
    for (final n in (json as Map)['nodes'] as List)
      (n as Map)['id'] as int: n['name'] as String,
  };
  return (shikiStoryIds(json, id)!, names);
}

List<String> _names((Set<int>, Map<int, String>) s) =>
    [for (final id in s.$1) s.$2[id]!]..sort();

void main() {
  test('Avatar of the King: its ONA seasons and film are the story', () {
    expect(_names(_story(33926)), [
      'Аватар короля',
      'Аватар короля 2',
      'Аватар короля 3',
      'Аватар короля 4',
      'Аватар короля: Вершина Славы',
    ]);
  });

  test('Overlord: seasons and the side-story film; no chibi, no recaps', () {
    expect(_names(_story(29803)), [
      'Повелитель',
      'Повелитель 2',
      'Повелитель 3',
      'Повелитель 4',
      'Повелитель: Святое королевство',
    ]);
  });

  test('Kaguya and Your Name keep their story', () {
    expect(_names(_story(32281)), contains('Твоё имя'));
  });

  test('part descriptions and when announced parts come out', () {
    final info = parseShikiPartInfo({
      'data': {
        'animes': [
          {
            'id': '59928',
            'description': 'Второй сезон [i]«Волчицы»[/i].',
            'airedOn': {'year': 2027, 'month': 1, 'day': 14},
          },
          {
            'id': '61973',
            'description': null,
            'airedOn': {'year': 2027, 'month': null, 'day': null},
          },
          {
            'id': '62244',
            'airedOn': {'year': 2026, 'month': 3},
          },
        ],
      },
    });
    expect(info[59928], ('Второй сезон «Волчицы».', '2027-01-14'));
    expect(info[61973], ('', '2027'));
    expect(info[62244]!.$2, '2026-03');
    expect(TitlePart(out: '2027-01-14').expected, '14 января 2027');
    expect(TitlePart(out: '2026-03').expected, 'в марте 2026');
    expect(TitlePart(year: '2028').expected, 'в 2028');
    expect(TitlePart().expected, '');
    // Kept with the part.
    final p = TitlePart.fromJson(TitlePart(about: 'О чём').toJson());
    expect(p.about, 'О чём');
  });
}
