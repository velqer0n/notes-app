import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/recipe.dart';
import 'package:notty/ui/export_text.dart';

import 'fakes.dart';

void main() {
  test('amounts are parsed and printed nicely', () {
    expect(parseAmount('1,5'), 1.5);
    expect(parseAmount('1/2'), .5);
    expect(parseAmount('1 1/2'), 1.5);
    expect(parseAmount('½'), .5);
    expect(parseAmount('2½'), 2.5);
    expect(parseAmount('abc'), isNull);
    expect(formatAmount(.5), '½');
    expect(formatAmount(1.5), '1½');
    expect(formatAmount(250), '250');
    expect(formatAmount(1 / 3), '⅓');
    expect(formatAmount(1.7), '1,7');
    expect(formatAmount(166.6667), '167');
  });

  test('old "Рис — 1 кг" ingredients and plain steps still read', () {
    final i = Ingredient.fromJson({'text': 'Рис — 1,5 кг', 'done': true});
    expect((i.name, i.amount, i.unit, i.done), ('Рис', 1.5, 'кг', true));
    final odd = Ingredient.fromJson({'text': 'Соль по вкусу'});
    expect((odd.name, odd.amount), ('Соль по вкусу', null));
    expect(CookStep.fromJson('Обжарить').text, 'Обжарить');
    expect(CookStep(text: 'x').toJson(), 'x');
    final s = CookStep.fromJson(
      CookStep(
        text: 'Запечь',
        minutes: 90,
        temp: 180,
        mode: 'Духовка: конвекция',
      ).toJson(),
    );
    expect(s.params, '1 ч 30 мин · 180 °C · Духовка: конвекция');
  });

  test('scaling and the plain text', () {
    final i = Ingredient(name: 'Мука', amount: 300, unit: 'г');
    expect(i.describe(2), 'Мука — 600 г');
    expect(
      Ingredient(name: 'Яйца', amount: 3, unit: 'шт').quantity(.5),
      '1½ шт',
    );
    expect(Ingredient(name: 'Соль', unit: 'по вкусу').quantity(3), 'по вкусу');
    final n = Node(id: 'r', type: NodeType.note, title: 'Пирог');
    n.data.addAll({
      'template': 'recipe',
      'servings': '4',
      'prep': '15',
      'ingredients': [i.toJson()],
      'steps': [
        CookStep(text: 'Замесить', minutes: 10).toJson(),
        CookStep(text: 'Испечь', minutes: 40, temp: 180).toJson(),
      ],
    });
    expect(totalMinutes(n), 65);
    final t = exportText(n);
    expect(t, contains('Ингредиенты (на 4 порц.):\n• Мука — 300 г'));
    expect(t, contains('2. Испечь [40 мин · 180 °C]'));
  });

  testWidgets('recipe: amounts with units, portions, step timer', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      final r = await v.createNode(
        NodeType.note,
        null,
        title: 'Блины',
        template: 'recipe',
      );
      r.data['servings'] = '2';
      await v.save(r);
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Блины'));
    await pumpIo(tester);
    await tester.pumpAndSettle();

    Future<void> scrollTo(Key k) async {
      await tester.dragUntilVisible(
        find.byKey(k),
        find.byType(ListView).first,
        const Offset(0, -250),
      );
      await tester.pumpAndSettle();
    }

    await scrollTo(const Key('ingAdd'));
    await tester.tap(find.byKey(const Key('ingAdd')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('ingName_0')), 'Молоко');
    await tester.enterText(find.byKey(const Key('ingAmount_0')), '500');
    await tester.tap(find.byKey(const Key('ingUnit_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('unit_мл')));
    await tester.pumpAndSettle();
    final r = v.all.firstWhere((n) => n.title == 'Блины');
    expect(ingredientsOf(r).single.describe(), 'Молоко — 500 мл');

    // 2 → 3 portions: 750 мл, the recipe itself is unchanged.
    await tester.tap(find.byKey(const Key('servPlus')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ingQty_Молоко')), findsOneWidget);
    expect(find.text('750 мл'), findsOneWidget);
    expect(ingredientsOf(r).single.amount, 500);
    await tester.tap(find.byKey(const Key('servReset')));
    await tester.pumpAndSettle();

    // A step with time, temperature and mode.
    await scrollTo(const Key('stepAdd'));
    await tester.tap(find.byKey(const Key('stepAdd')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('stepText_0')), 'Жарить');
    await tester.tap(find.byKey(const Key('stepParams_0')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('spMinutes')), '3');
    await tester.enterText(find.byKey(const Key('spTemp')), '200');
    await tester.tap(find.byKey(const Key('spMode_Сковорода: средний огонь')));
    await tester.tap(find.byKey(const Key('spSave')));
    await tester.pumpAndSettle();
    expect(
      stepsOf(r).single.params,
      '3 мин · 200 °C · Сковорода: средний огонь',
    );

    // Timer: a notification in 3 minutes, a running countdown, stop.
    await tester.ensureVisible(find.byKey(const Key('stepTimer_0')));
    await tester.tap(find.byKey(const Key('stepTimer_0')));
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 2));
    final n = services.scheduled.single;
    expect(n.payload, r.id);
    expect(n.body, 'Шаг 1 готов: Жарить');
    expect(find.textContaining('2:5'), findsOneWidget);
    await tester.tap(find.byKey(const Key('stepTimer_0')));
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(services.scheduled, isEmpty);
    await tester.pump(const Duration(seconds: 2));
  });
}
