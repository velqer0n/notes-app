import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/ui/shikimori_import.dart';

import 'fakes.dart';

ShikiItem _f(int id, String name, String kind, {String ru = ''}) =>
    ShikiItem(ref: ShikiRef(id), name: name, russian: ru, kind: kind);

final _bleach = _f(1, 'Bleach', 'tv', ru: 'Блич');
final _war = _f(
  2,
  'Bleach: Sennen Kessen-hen',
  'tv',
  ru: 'Блич: Тысячелетняя кровавая война',
);
final _war2 = _f(
  3,
  'Bleach: Sennen Kessen-hen - Ketsubetsu-tan',
  'tv',
  ru: 'Блич: Тысячелетняя кровавая война — Прощание',
);
final _recap = _f(
  4,
  'Bleach: Sennen Kessen-hen - Ketsubetsu-tan Recap',
  'tv_special',
  ru: 'Блич: Тысячелетняя кровавая война — Прощание. Рекап',
);

ShikiDetails _details(ShikiItem i) => ShikiDetails.fromJson({
  'id': i.ref.id,
  'name': i.name,
  'russian': i.russian,
  'kind': i.kind,
})!;

void main() {
  setUp(() => shikiPause = Duration.zero);

  test('newer Shikimori links become names', () {
    const raw =
        'Японии. [character=195230 алиса-михайловна-кудзё], наполовину '
        'русская. Одноклассник [character=195229 масатика-кудзэ] ленится, '
        'включая [character=195230 alisa]Алю[/character]. '
        'Старая [character=7]Юки[/character].';
    expect(
      cleanShikiText(raw),
      'Японии. Алиса Михайловна Кудзё, наполовину русская. Одноклассник '
      'Масатика Кудзэ ленится, включая Алю. Старая Юки.',
    );
    expect(shikiMentions(raw).map((m) => m.id), [195230, 195229, 7]);
    // Saved with the old cleaning: links left, one glued to the name.
    expect(
      fixShikiLeftovers(
        'одноклассник [character=195229 масатика-кудзэ] не ленится, '
        'включая [character=195230 алиса-михайловна-кудзё]Алю.',
      ),
      'одноклассник Масатика Кудзэ не ленится, включая Алю.',
    );
    expect(fixShikiLeftovers('обычный [текст]'), 'обычный [текст]');
  });

  test('season numbers as on Shikimori; a recap is not checked', () {
    final all = [_bleach, _war, _war2, _recap];
    expect(shikiSeasonNumbers(all), {1: 1, 2: 2, 3: 2});
    expect(shikiMainPart(_war2), isTrue);
    expect(shikiMainPart(_recap), isFalse);
  });

  test('characters and poster follow the checked parts', () async {
    final s = FakeServices(Directory.systemTemp);
    s.web[shikiRolesUrl(_war.ref)] = [
      {
        'roles': ['Main'],
        'character': {'id': 10, 'name': 'Ichigo', 'russian': 'Ичиго'},
      },
      {
        'roles': ['Supporting'],
        'character': {'id': 11, 'name': 'Yhwach', 'russian': 'Яхве'},
      },
    ];
    s.web[shikiRolesUrl(_war2.ref)] = [
      {
        'roles': ['Main'],
        'character': {'id': 11, 'name': 'Yhwach', 'russian': 'Яхве'},
      },
    ];
    s.web[shikiItemUrl(_war.ref)] = {
      'id': 2,
      'russian': 'Блич: Тысячелетняя кровавая война',
      'kind': 'tv',
      'aired_on': '2022-10-11',
      'image': {'original': '/system/animes/original/2.jpg'},
      'studios': [
        {'name': 'Studio Pierrot'},
      ],
    };
    final b = ShikiBundle(
      _details(_bleach),
      [_bleach, _war, _war2],
      [const ShikiCharacter(id: 1, name: 'Old', main: true)],
    );
    final parts = {2, 3};
    expect(b.rolesMissing(parts), isTrue);
    await b.loadRoles(s, parts);
    final cast = b.charactersFor(parts);
    expect(cast.map((c) => (c.title, c.main)), [
      ('Ичиго', true),
      ('Яхве', true), // main in the second part
    ]);
    // Nothing checked: the title found.
    expect(b.charactersFor({}).single.name, 'Old');

    final o = ShikiOptions()..parts = parts;
    final lead = await shikiLeadDetails(s, b, o);
    expect(lead!.item.year, 2022);
    expect(lead.item.image, endsWith('/system/animes/original/2.jpg'));
    // The found title checked too: it stays the lead.
    o.parts = {1, 2};
    expect(await shikiLeadDetails(s, b, o), isNull);
  });
}
