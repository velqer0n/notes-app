import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/ui/shikimori_import.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  test('filters make the address; a plain name search stays as it was', () {
    const f = ShikiFilter(
      genres: {22, 4},
      notGenres: {8},
      kinds: {'tv'},
      from: 2024,
      to: 2020,
      status: 'released',
      score: 7,
      order: 'ranked',
    );
    final u = shikiFindUrl('', f, page: 2);
    expect(u, contains('page=2'));
    expect(u, contains('genre=22,4,!8'));
    expect(u, contains('kind=tv'));
    expect(u, contains('season=2020_2024'));
    expect(u, contains('status=released'));
    expect(u, contains('score=7'));
    expect(u, contains('order=ranked'));
    expect(u, isNot(contains('search=')));
    expect(f.count, 7);
    expect(shikiFindUrl('Кагуя', const ShikiFilter()), shikiSearchUrl('Кагуя'));
    expect(
      shikiFilterText(f),
      'Романтика, Комедия · без: Драма · Сериал · 2024–2020 · Вышло · '
      'оценка от 7',
    );
  });

  testWidgets('search by genres without a name', (tester) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    const want = ShikiFilter(genres: {22}, notGenres: {8}, kinds: {'tv'});
    services.web[shikiFindUrl('', want)] = [
      for (var i = 1; i <= 30; i++)
        {'id': i, 'name': 'Romcom $i', 'kind': 'tv', 'score': '7.5'},
    ];
    services.web[shikiFindUrl('', want, page: 2)] = [
      {'id': 99, 'name': 'Last one', 'kind': 'tv'},
    ];
    final t = (await tester.runAsync(
      () => app.vault.createNode(NodeType.note, null, template: 'title'),
    ))!;
    final ctx = tester.element(find.byType(Scaffold).first);
    showDialog<ShikiItem>(
      context: ctx,
      builder: (_) => ShikiSearchDialog(title: t),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shikiFilters')));
    await tester.pumpAndSettle();
    Future<void> tap(String key) async {
      await tester.dragUntilVisible(
        find.byKey(Key(key)),
        find.byType(ListView).last,
        const Offset(0, -150),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(key)));
      await tester.pump();
    }

    await tap('shikiGenre_22');
    // Twice: without dramas.
    await tap('shikiGenre_8');
    await tap('shikiGenre_8');
    expect(find.text('без: Драма'), findsOneWidget);
    await tap('shikiKind_tv');
    await tester.tap(find.byKey(const Key('shikiFilterApply')));
    await pumpUntil(tester, find.byKey(const Key('shikiResult_1')));
    expect(find.text('Романтика · без: Драма · Сериал'), findsOneWidget);
    expect(find.textContaining('★ 7.5'), findsWidgets);
    await tester.scrollUntilVisible(
      find.byKey(const Key('shikiMore')),
      400,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.byKey(const Key('shikiMore')));
    await pumpUntil(tester, find.byKey(const Key('shikiResult_99')));
  });
}
