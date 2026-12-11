import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/events.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/smart.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/screens/compare_screen.dart';
import 'package:notty/ui/screens/smart_folder_screen.dart';

import 'fakes.dart';

Future<Node> _make(
  WidgetTester tester,
  Vault v,
  String title,
  String template,
  Map<String, dynamic> data,
) async {
  final n = (await tester.runAsync(
    () => v.createNode(NodeType.note, null, title: title, template: template),
  ))!;
  n.data.addAll(data);
  await tester.runAsync(() => v.save(n));
  return n;
}

Future<void> _settle(WidgetTester tester) async {
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('smart folder: rule, live results, created from +', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final a = await _make(tester, v, 'Драма 9', 'title', {
      'kind': 'Аниме',
      'genres': ['Драма'],
      'rating': 9,
    });
    await _make(tester, v, 'Драма 5', 'title', {
      'kind': 'Аниме',
      'genres': ['Драма'],
      'rating': 5,
    });
    await _make(tester, v, 'Комедия 10', 'title', {
      'kind': 'Аниме',
      'genres': ['Комедия'],
      'rating': 10,
    });
    final rule = SmartRule(
      template: 'title',
      fields: {'genres': 'Драма'},
      minRating: 8,
    );
    expect(
      v.allNotes().where((n) => rule.matches(n, v.settings)).map((n) => n.id),
      [a.id],
    );
    expect(rule.describe(), contains('Жанры: Драма'));

    // Created from the "+" sheet: the rule editor opens first.
    unawaited(
      createAndOpen(
        tester.element(find.byType(Scaffold).first),
        NodeType.note,
        null,
        template: 'smart',
      ),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const Key('ruleTpl_title')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('ruleField_genres_Драма')),
      150,
      scrollable: find.byType(Scrollable).last,
    );
    unawaited(
      Scrollable.ensureVisible(
        tester.element(find.byKey(const Key('ruleField_genres_Драма'))),
        alignment: 0.5,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ruleField_genres_Драма')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('ruleSave')),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    unawaited(
      Scrollable.ensureVisible(
        tester.element(find.byKey(const Key('ruleSave'))),
        alignment: 0.5,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Показать (2)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ruleSave')));
    await _settle(tester);
    expect(find.byType(SmartFolderScreen), findsOneWidget);
    expect(find.text('2'), findsWidgets);
    final smart = v.all.firstWhere((n) => n.isSmart);
    expect(smartResults(v, smart).map((n) => n.title), ['Драма 9', 'Драма 5']);

    // A new matching note shows up by itself.
    await _make(tester, v, 'Драма 7', 'title', {
      'genres': ['Драма'],
      'rating': 7,
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('smartCount')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('smartCount'))).data, '3');
  });

  testWidgets('compare: rows, best value, wins', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final a = await _make(tester, v, 'Рэн', 'character', {
      'rating': 8,
      'role': 'Главный герой',
    });
    final b = await _make(tester, v, 'Кайто', 'character', {
      'rating': 6,
      'role': 'Антигерой',
    });
    a.forms = [PowerForm(name: 'База', level: 4)];
    b.forms = [PowerForm(name: 'База', level: 9)];
    await tester.runAsync(() => v.save(a));
    await tester.runAsync(() => v.save(b));
    final battle = await _make(tester, v, 'Бой', 'event', {
      'kind': 'Битва',
      'outcome': 'side1',
    });
    for (final (c, side) in [(a, 1), (b, 2)]) {
      final r = await tester.runAsync(
        () => v.addRelation(battle, 'participant', c),
      );
      await tester.runAsync(
        () => v.updateRelation(battle.id, r!.id, (x) => x.side = side),
      );
    }
    final rows = compareRows(v, [a, b]);
    CompareRow row(String l) => rows.firstWhere((r) => r.label == l);
    expect(row('Оценка').best, 0);
    expect(row('Пик силы').best, 1);
    expect(row('Победы – поражения').values, ['1–0', '0–1']);
    expect(row('Роль').values, ['Главный герой', 'Антигерой']);
    expect(battleRecord(v, a).wins, 1);

    unawaited(
      Navigator.push(
        tester.element(find.byType(Scaffold).first),
        MaterialPageRoute(builder: (_) => CompareScreen(ids: [a.id, b.id])),
      ),
    );
    await _settle(tester);
    expect(find.byKey(const Key('compareTable')), findsOneWidget);
    expect(find.text('лучше в 2'), findsOneWidget);
    expect(find.text('лучше в 1'), findsOneWidget);
  });
}
