import 'dart:io';

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/ui/screens/list_screen.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/ui/shiki_list_import.dart';
import 'package:notty/ui/shikimori_import.dart' show shikiPause;

import 'fakes.dart';
import 'helpers.dart';

Map<String, Object> _anime(int id, String ru, int eps) => {
  'id': id,
  'name': 'Name $id',
  'russian': ru,
  'kind': 'tv',
  'episodes': eps,
  'aired_on': '2019-01-12',
  'status': 'released',
  'image': {'original': '/system/animes/original/$id.jpg'},
};

void main() {
  setUp(() => shikiPause = Duration.zero);

  test('shikimori list: statuses, scores, progress, rewatches', () async {
    final (_, v) = await newVault();
    final s = FakeServices(Directory.systemTemp);
    final mine = await v.createNode(
      NodeType.note,
      null,
      title: 'Госпожа Кагуя',
      template: 'title',
    );
    mine.data['rating'] = 10;
    await v.save(mine);

    final rates = parseShikiRates([
      {
        'score': 8,
        'status': 'completed',
        'episodes': 12,
        'rewatches': 1,
        'anime': _anime(1, 'Госпожа Кагуя', 12),
      },
      {
        'score': 0,
        'status': 'watching',
        'episodes': 5,
        'anime': _anime(2, 'Блич', 13),
      },
      {
        'score': 3,
        'status': 'dropped',
        'episodes': 2,
        'anime': _anime(3, 'Скучное', 12),
      },
      {'status': 'planned', 'anime': _anime(4, 'Потом', 24)},
      {'status': 'planned', 'anime': null},
    ]);
    expect(rates, hasLength(4));
    expect(rates[3].notty, 'Хочу');

    final r = await applyShikiRates(v, s, rates, posters: true);
    expect(r.created, 3);
    expect(r.updated, 1);

    final k = v.get(mine.id)!;
    expect(k.str('shiki'), rates[0].item.ref.key);
    expect(k.rating, 10, reason: 'own score stays');
    expect(watchedTotal(k), 12);
    expect(k.diary, isEmpty, reason: 'no dates from the list');

    Node byTitle(String t) => v.allNotes().firstWhere((n) => n.title == t);
    final b = byTitle('Блич');
    expect(b.str('status'), 'В процессе');
    expect(watchedTotal(b), 5);
    expect(progressOf(b).total, 13);
    expect(b.gallery, isNotEmpty);
    expect(byTitle('Скучное').str('status'), 'Брошено');
    expect(byTitle('Скучное').rating, 3);
    expect(byTitle('Потом').str('status'), 'Хочу');

    // Again: nothing doubles.
    final again = await applyShikiRates(v, s, rates);
    expect(again.created, 0);
    expect(again.updated, 4);
  });

  test('rewatches of a new title become past viewings', () async {
    final (_, v) = await newVault();
    final rates = parseShikiRates([
      {
        'score': 9,
        'status': 'completed',
        'episodes': 12,
        'rewatches': 2,
        'anime': _anime(7, 'Кагуя 3', 12),
      },
    ]);
    await applyShikiRates(v, FakeServices(Directory.systemTemp), rates);
    final n = v.allNotes().single;
    expect(n.pastViews, hasLength(2));
    expect(n.timesWatched, 3);
    expect(n.str('status'), 'Завершено');
  });

  testWidgets('titles list: import from a Shikimori nickname', (tester) async {
    final (app, s) = await startApp(tester);
    await setupVault(tester);
    s.web[shikiRatesUrl('velq')] = [
      {
        'score': 9,
        'status': 'watching',
        'episodes': 3,
        'anime': _anime(11, 'Фрирен', 28),
      },
      {'status': 'planned', 'anime': _anime(12, 'Монолог', 24)},
    ];
    unawaited(
      Navigator.push(
        tester.element(find.byType(Scaffold).first),
        MaterialPageRoute(
          builder: (_) =>
              const ListScreen(kind: ListKind.template, template: 'title'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shikiListImport')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('shikiNick')), 'velq');
    await tester.tap(find.byKey(const Key('shikiNickOk')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('Найдено: 2'), findsOneWidget);
    await tester.tap(find.byKey(const Key('shikiRate_planned')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shikiListGo')));
    for (var i = 0; i < 6; i++) {
      await pumpIo(tester);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(find.text('Добавлено 1, обновлено 0'), findsOneWidget);
    final f = app.vault.allNotes().single;
    expect(f.title, 'Фрирен');
    expect(f.str('status'), 'В процессе');
  });
}
