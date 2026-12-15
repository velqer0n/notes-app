import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/search_query.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';
import 'helpers.dart';

Future<void> _settle(WidgetTester tester) async {
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

void main() {
  test('search understands types, years, statuses and ratings', () async {
    final q = parseSearch('персонаж кагуя');
    expect(q.template, 'character');
    expect(q.words, ['кагуя']);

    final f = parseSearch('фильм 2019');
    expect((f.kind, f.year), ('Фильм', 2019));

    final r = parseSearch('аниме оценка 9+');
    expect((r.kind, r.minRating), ('Аниме', 9));

    final (_, v) = await newVault();
    Future<Node> title(String name, String kind, int year, int rating) async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: name,
        template: 'title',
      );
      t.data.addAll({'kind': kind, 'year': '$year', 'rating': rating});
      await v.save(t);
      return t;
    }

    final kaguya = await title('Кагуя', 'Аниме', 2019, 9);
    final film = await title('Дитя погоды', 'Фильм', 2019, 8);
    await title('Блич', 'Аниме', 2004, 7);
    final hero = await v.createNode(
      NodeType.note,
      null,
      title: 'Кагуя Синомия',
      template: 'character',
    );
    hero.data['sourceId'] = kaguya.id;
    await v.save(hero);

    expect(v.search('персонаж кагуя'), [hero]);
    expect(v.search('фильм 2019'), [film]);
    expect(v.search('аниме оценка 9+'), [kaguya]);
    // Nothing fits the filters: the words are looked for as text.
    final plain = await v.createNode(
      NodeType.note,
      null,
      title: 'Мой фильм недели',
    );
    await v.save(plain);
    expect(v.search('фильм недели'), [plain]);
  });

  testWidgets('swipe and arrows go through the title\'s characters', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = (await tester.runAsync(
      () =>
          v.createNode(NodeType.note, null, title: 'Кагуя', template: 'title'),
    ))!;
    final chars = <Node>[];
    for (final name in ['Кагуя Синомия', 'Миюки Сироганэ', 'Тика']) {
      final c = (await tester.runAsync(
        () => v.createNode(
          NodeType.note,
          null,
          title: name,
          template: 'character',
        ),
      ))!;
      c.data['sourceId'] = t.id;
      await tester.runAsync(() => v.save(c));
      chars.add(c);
    }
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), chars[0]));
    await _settle(tester);

    final bar = find.byKey(const Key('charSiblings'));
    expect(bar, findsOneWidget);
    final at = tester.widget<Text>(bar).data!;
    expect(at, startsWith('персонаж '));
    expect(at, contains('из 3'));
    final first = int.parse(at.split(' ')[1]);

    await tester.tap(find.byKey(const Key('charNext')));
    await _settle(tester);
    expect(
      tester.widget<Text>(find.byKey(const Key('charSiblings'))).data,
      startsWith('персонаж ${first % 3 + 1} '),
    );

    await tester.fling(
      find.byKey(const Key('charSwipe')),
      const Offset(600, 0),
      1500,
    );
    await _settle(tester);
    expect(
      tester.widget<Text>(find.byKey(const Key('charSiblings'))).data,
      startsWith('персонаж $first '),
    );
  });

  testWidgets('opened from a folder, the swipe stays in that folder', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = (await tester.runAsync(
      () => v.createNode(NodeType.note, null, title: 'Блич', template: 'title'),
    ))!;
    final town = (await tester.runAsync(
      () => v.createNode(NodeType.folder, null, title: 'Каракура'),
    ))!;
    for (final (name, folder) in [
      ('Иноуэ', town.id),
      ('Нимайя', null),
      ('Тацки', town.id),
      ('Куроцучи', null),
    ]) {
      final c = (await tester.runAsync(
        () => v.createNode(
          NodeType.note,
          folder,
          title: name,
          template: 'character',
        ),
      ))!;
      c.data['sourceId'] = t.id;
      await tester.runAsync(() => v.save(c));
    }
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), town));
    await _settle(tester);
    await tester.tap(find.text('Иноуэ'));
    await _settle(tester);
    expect(
      tester.widget<Text>(find.byKey(const Key('charSiblings'))).data,
      contains('из 2'),
    );
    final seen = <String>{};
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byKey(const Key('charNext')));
      await _settle(tester);
      for (final n in ['Иноуэ', 'Нимайя', 'Тацки', 'Куроцучи']) {
        if (find.text(n).evaluate().isNotEmpty) seen.add(n);
      }
    }
    expect(seen, {'Иноуэ', 'Тацки'});
  });

  testWidgets('a tag typed in another case is the one already there', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final a = (await tester.runAsync(
      () => v.createNode(NodeType.note, null, title: 'Первая'),
    ))!;
    a.tags.add('Гений');
    await tester.runAsync(() => v.save(a));
    final b = (await tester.runAsync(
      () => v.createNode(NodeType.note, null, title: 'Вторая'),
    ))!;
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), b));
    await _settle(tester);

    await tester.tap(find.byKey(const Key('editorMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Теги'));
    await tester.pumpAndSettle();
    // The tag in use is offered at once.
    expect(find.byKey(const Key('tagOpt_Гений')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('tagSearch')), 'ген');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tagOpt_Гений')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('tagSearch')), 'гений');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tagAdd')), findsNothing); // no duplicate
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('tagSearch')), 'цундэрэ');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tagAdd')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tagsDone')));
    await _settle(tester);
    expect(v.get(b.id)!.tags, ['Гений', 'цундэрэ']);
  });
}
