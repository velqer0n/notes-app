import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';

void main() {
  test('Shikimori search also finds 18+ titles, and more of them', () {
    final u = shikiSearchUrl('Её заветное желание');
    expect(u, contains('censored=false'));
    expect(u, contains('limit=30'));
  });

  testWidgets('search: several genres at once, all of them must be there', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      for (final (name, genres) in [
        ('Кагуя', ['Романтика', 'Комедия']),
        ('Тоннель в лето', ['Романтика', 'Драма']),
        ('Гинтама', ['Комедия']),
      ]) {
        final t = await v.createNode(
          NodeType.note,
          null,
          title: name,
          template: 'title',
        );
        t.data.addAll({'kind': 'Аниме', 'genres': genres});
        await v.save(t);
      }
    });
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.search));
    await tester.pumpAndSettle();
    Future<void> tap(String key) async {
      // The letters of tests are wide: the row goes past the edge.
      final row = find.byKey(const Key('filterBar'));
      if (key.startsWith('filter_')) {
        await tester.drag(row, Offset(key == 'filter_more' ? -900 : -160, 0));
        await tester.pumpAndSettle();
      } else if (key == 'filterOrder') {
        await tester.drag(row, const Offset(900, 0));
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    expect(find.byKey(const Key('searchMarks')), findsNothing);
    await tap('filter_marks');
    await tap('value_Романтика');
    expect(find.text('Показать 2'), findsOneWidget);
    expect(find.text('Комедия · 1'), findsOneWidget);
    await tap('value_Комедия');
    expect(find.text('Показать 1'), findsOneWidget);
    await tap('filterShow');
    expect(find.text('Кагуя'), findsOneWidget);
    expect(find.text('Тоннель в лето'), findsNothing);
    expect(find.text('Гинтама'), findsNothing);
    // Any of them.
    await tap('filter_marks');
    await tester.tap(find.text('Хотя бы один'));
    await tester.pumpAndSettle();
    expect(find.text('Показать 3'), findsOneWidget);
    await tester.tap(find.text('Все сразу'));
    await tester.pumpAndSettle();
    await tap('filterShow');
    // With words too: both have to fit; what is in the way is told.
    await tester.enterText(find.byKey(const Key('searchField')), 'гинтама');
    await tester.pumpAndSettle();
    expect(find.text('Кагуя'), findsNothing);
    await tap('easier_Романтика');
    expect(find.text('Гинтама'), findsOneWidget);

    // Opened again: nothing is on, the last filters are at hand.
    await tester.tap(find.byType(BackButtonIcon));
    await tester.pumpAndSettle();
    expect(v.log.filters.single.said.single.said, 'Комедия');
    await tester.tap(find.byIcon(Icons.search));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('filterChosen')), findsNothing);
    await tap('pastFilter_0');
    expect(find.text('Гинтама'), findsOneWidget);
    expect(find.text('Кагуя'), findsOneWidget);
    await tap('filterClear');

    // Tags after «#», and without one.
    final field = find.byKey(const Key('searchField'));
    await tester.enterText(field, '#');
    await tester.pumpAndSettle();
    expect(find.text('#Комедия · 2'), findsOneWidget);
    await tester.enterText(field, '#др');
    await tester.pumpAndSettle();
    expect(find.text('#Комедия · 2'), findsNothing);
    await tap('offer_Драма');
    expect(find.text('Тоннель в лето'), findsOneWidget);
    expect(find.text('Кагуя'), findsNothing);
    await tap('filterClear');
    await tester.enterText(field, '#романтика -#драма ');
    await tester.pumpAndSettle();
    expect(find.text('Кагуя'), findsOneWidget);
    expect(find.text('Тоннель в лето'), findsNothing);
    expect(find.byKey(const Key('chosen_без «Драма»')), findsOneWidget);

    // Order.
    await tap('filterOrder');
    await tap('order_name');
    expect(find.text('⇅ По названию'), findsOneWidget);
    await tap('filter_more');
    await tester.enterText(find.byKey(const Key('parts_from')), '100');
    await tester.pumpAndSettle();
    expect(find.text('Ничего не найдётся'), findsOneWidget);
    await tap('filterPartClear');
    expect(find.text('Показать 1'), findsOneWidget);
    await tap('filterShow');
  });

  testWidgets('the same in a folder, and from a note to all alike', (t) async {
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node wind;
    await io(t, () async {
      for (final (name, who, score, count) in [
        ('Ветер', 'Студия А', 9, 75),
        ('Кит', 'Студия А', 5, 12),
        ('Пруд', 'Студия Б', 0, 120),
      ]) {
        final n = await v.createNode(
          NodeType.note,
          null,
          title: name,
          template: 'title',
        );
        n.data.addAll({
          'kind': 'Аниме',
          'author': who,
          'count': count,
          'genres': ['Школа'],
          if (score > 0) 'rating': score,
        });
        await v.save(n);
        if (name == 'Ветер') wind = n;
      }
    });
    await t.pumpAndSettle();
    Future<void> tap(String key) async {
      await t.ensureVisible(find.byKey(Key(key)));
      await t.pumpAndSettle();
      await t.tap(find.byKey(Key(key)));
      await t.pumpAndSettle();
    }

    await tap('filter');
    await tap('filter_score');
    await tap('scoreNone');
    await tap('score_9+');
    expect(find.text('Показать 2'), findsOneWidget);
    await tap('filterShow');
    await tap('filterDone');
    expect(find.text('Кит'), findsNothing);
    expect(find.text('Пруд'), findsOneWidget);
    expect(find.textContaining('★ 9–11, без оценки'), findsOneWidget);
    t.widget<InputChip>(find.byKey(const Key('activeFilter'))).onDeleted!();
    await t.pumpAndSettle();
    expect(find.text('Кит'), findsOneWidget);

    wind.data['viewMode'] = true;
    unawaited(openNode(t.element(find.byType(Scaffold).first), wind));
    await pumpIo(t);
    await t.pumpAndSettle();
    await tap('titleInfo');
    expect(find.byKey(const Key('chosen_Студия А')), findsOneWidget);
    expect(find.text('Кит'), findsOneWidget);
    expect(find.text('Пруд'), findsNothing);
    await tap('filter_kind');
    await tap('filterShow');
  });
}
