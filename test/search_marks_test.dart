import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/shikimori.dart';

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
    await tester.tap(find.byKey(const Key('mark_Романтика')));
    await tester.pumpAndSettle();
    expect(find.text('Кагуя'), findsOneWidget);
    expect(find.text('Тоннель в лето'), findsOneWidget);
    expect(find.text('Гинтама'), findsNothing);
    await tester.tap(find.byKey(const Key('mark_Комедия')));
    await tester.pumpAndSettle();
    expect(find.text('Кагуя'), findsOneWidget);
    expect(find.text('Тоннель в лето'), findsNothing);
    expect(find.text('Гинтама'), findsNothing);
    // With words too: both have to fit.
    await tester.enterText(find.byKey(const Key('searchField')), 'гинтама');
    await tester.pumpAndSettle();
    expect(find.text('Кагуя'), findsNothing);
    expect(find.textContaining('Романтика + Комедия'), findsOneWidget);
  });
}
