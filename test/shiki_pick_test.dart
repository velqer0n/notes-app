import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/shikimori_import.dart';

import 'helpers.dart';

final _rest = [
  for (var i = 1; i <= 122; i++)
    ShikiCharacter(id: i, name: 'Name $i', russian: 'Герой $i'),
];

void main() {
  test('supporting: the first 40, 100, all, or picked', () {
    final o = ShikiOptions();
    expect(o.supportingOf(_rest).length, 40);
    o.supportingLimit = 100;
    expect(o.supportingOf(_rest).length, 100);
    o.supportingLimit = 0;
    expect(o.supportingOf(_rest).length, 122);
    o.pickedSupporting = {5, 120};
    expect(o.supportingOf(_rest).map((c) => c.id), [5, 120]);
  });

  testWidgets('supporting one by one: search, check, done', (tester) async {
    Set<int>? got;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async =>
                got = await pickShikiCharacters(c, _rest, {1, 2}),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text('Выбрано 2 из 122'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('charPickSearch')), '77');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('charPick_77')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('charPickSearch')), '');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('charPick_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('charPickDone')));
    await tester.pumpAndSettle();
    expect(got, {2, 77});
  });

  test('a recap between cours does not split the season', () async {
    const war = 'Тысячелетняя кровавая война';
    final parts = [
      TitlePart(count: 13, season: war),
      TitlePart(count: 13, season: war, name: 'Прощание'),
      TitlePart(kind: 'OVA / спешл', count: 1, name: 'Рекап'),
      TitlePart(count: 14, season: war, name: 'Конфликт'),
      TitlePart(count: 10, season: war, name: 'Бедствие'),
    ];
    final together = seasonsTogether(parts);
    expect(together.map((p) => p.name), [
      '',
      'Прощание',
      'Конфликт',
      'Бедствие',
      'Рекап',
    ]);
    expect(seasonRuns(together), [(0, 3), (4, 4)]);
    expect(seasonTitle(together, together.first), '1 сезон · $war');
    // The first season was long ago, not in the note: this one is 2.
    together.first.seasonNo = 2;
    expect(seasonTitle(together, together[2]), '2 сезон · $war');
    final back = TitlePart.fromJson(together.first.toJson());
    expect(back.seasonNo, 2);

    // An old note in the wrong order is put right when opened.
    final (_, v) = await newVault();
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Блич',
      template: 'title',
    );
    applyParts(t, parts);
    expect(migrateLegacy(t), isTrue);
    expect(t.titleParts.last.name, 'Рекап');
    expect(migrateLegacy(t), isFalse);
  });

  test('numbers go on after a season with its own number', () {
    final parts = [
      TitlePart(count: 12, seasonNo: 3),
      TitlePart(kind: 'Фильм', count: 1),
      TitlePart(count: 12),
    ];
    expect(seasonNumber(parts, parts[0]), 3);
    expect(seasonNumber(parts, parts[2]), 4);
  });
}
