import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';

ShikiItem _tv(int id, String t) =>
    ShikiItem(ref: ShikiRef(id), name: t, kind: 'tv');

void main() {
  test('Bleach: one season in four cours, numbered once', () {
    final fr = [
      _tv(1, 'Блич'),
      _tv(2, 'Блич: Тысячелетняя кровавая война'),
      _tv(3, 'Блич: Тысячелетняя кровавая война — Разлад'),
      _tv(4, 'Блич: Тысячелетняя кровавая война — Конфликт'),
      _tv(5, 'Блич: Тысячелетняя кровавая война — Бедствие'),
    ];
    final g = shikiSeasonGroups(fr);
    expect(g.keys, [2, 3, 4, 5]);
    expect(g[2], (season: 'Тысячелетняя кровавая война', name: ''));
    expect(g[3]!.name, 'Разлад');

    // Kaguya: separate seasons stay separate.
    expect(
      shikiSeasonGroups([
        _tv(1, 'Госпожа Кагуя: в любви как на войне'),
        _tv(2, 'Госпожа Кагуя: в любви как на войне 2'),
        _tv(3, 'Госпожа Кагуя: в любви как на войне — Ultra Romantic'),
      ]),
      isEmpty,
    );

    final t = Node(id: 't', type: NodeType.note, title: 'Блич')
      ..data['template'] = 'title';
    t.titleParts = [
      TitlePart(count: 366),
      TitlePart(count: 13, season: 'ТКВ'),
      TitlePart(count: 13, season: 'ТКВ', name: 'Разлад'),
      TitlePart(count: 14, season: 'ТКВ'),
      TitlePart(kind: 'Фильм', count: 1),
    ];
    final p = t.titleParts;
    expect(seasonRuns(p), [(0, 0), (1, 3), (4, 4)]);
    expect(partLabel(t, p[0]), '1 сезон');
    expect(partLabel(t, p[1]), 'Часть 1');
    expect(partLabel(t, p[2]), 'Разлад');
    expect(partLabel(t, p[3]), 'Часть 3');
    expect(seasonTitle(p, p[3]), '2 сезон · ТКВ');
  });

  testWidgets('a season in parts shows under one header; join the part '
      'before', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Блич',
        template: 'title',
      );
      applyParts(t, [
        TitlePart(count: 13),
        TitlePart(count: 13, name: 'Тысячелетняя кровавая война'),
        TitlePart(count: 13, name: 'Разлад'),
      ]);
      await v.save(t);
      return t;
    });
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).last), t));
    for (var i = 0; i < 6; i++) {
      await pumpIo(tester);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    final list = find
        .byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        )
        .first;
    await tester.scrollUntilVisible(
      find.byKey(const Key('season_2')),
      200,
      scrollable: list,
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const Key('season_2')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('partJoinPrev')));
    await tester.tap(find.byKey(const Key('partJoinPrev')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('partSave')));
    await pumpIo(tester);
    await tester.pumpAndSettle();

    final p = v.get(t.id)!.titleParts;
    expect(p[1].season, 'Тысячелетняя кровавая война');
    expect(p[1].name, '');
    expect(p[2].season, 'Тысячелетняя кровавая война');
    await tester.scrollUntilVisible(
      find.byKey(const Key('seasonGroup_1')),
      -200,
      scrollable: list,
    );
    expect(find.text('2 сезон · Тысячелетняя кровавая война'), findsOneWidget);
    expect(find.text('Часть 1'), findsOneWidget);
  });
}
