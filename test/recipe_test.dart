import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/app_state.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/recipe.dart';
import 'package:notty/ui/export_text.dart';
import 'package:notty/ui/widgets/recipe_view.dart';

import 'fakes.dart';
import 'helpers.dart';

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
    await tester.tap(find.byKey(const Key('viewToggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ingAdd')), findsNothing);
    await tester.tap(find.byKey(const Key('servPlus')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ingQty_Молоко')), findsOneWidget);
    expect(find.text('750 мл'), findsOneWidget);
    expect(ingredientsOf(r).single.amount, 500);
    await tester.tap(find.byKey(const Key('viewToggle')));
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

  testWidgets('a filled recipe opens to be read, locked halfway — to write', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await io(tester, () async {
      final n = await app.vault.createNode(
        NodeType.note,
        null,
        title: 'Борщ',
        template: 'recipe',
      );
      n.data.addAll({
        'cuisine': 'Домашняя',
        'time': '90',
        'ingredients': [Ingredient(name: 'Свёкла', amount: 2).toJson()],
      });
      await app.vault.save(n);
      return n;
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Борщ'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('Домашняя'), findsOneWidget);
    expect(find.text('1 ч 30 мин'), findsOneWidget);
    expect(find.text('Итальянская'), findsNothing);
    expect(find.byKey(const Key('ingAdd')), findsNothing);
    expect(find.textContaining('клан'), findsNothing);

    await tester.tap(find.byKey(const Key('viewToggle')));
    await tester.pumpAndSettle();
    // The rare fields wait under one line.
    expect(find.text('Итальянская'), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('recipeDetails')));
    await tester.tap(find.byKey(const Key('recipeDetails')));
    await tester.pumpAndSettle();
    expect(find.text('Итальянская', skipOffstage: false), findsOneWidget);

    await io(tester, app.lock);
    await tester.pumpAndSettle();
    await io(tester, () => app.unlock('master'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ingAdd')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Борщ').first);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ingAdd')), findsNothing);
    expect(app.vault.get(n.id)!.data.containsKey('viewMode'), isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  test('a line as people write it: name, amount, unit', () {
    (String, double?, String, String)? p(String s) {
      final i = parseIngredient(s);
      return i == null ? null : (i.name, i.amount, i.unit, i.note);
    }

    expect(p('Мука — 300 г'), ('Мука', 300, 'г', ''));
    expect(p('• Мука 300 гр;'), ('Мука', 300, 'г', ''));
    expect(p('2 ст. л. сахара'), ('Сахара', 2, 'ст. л.', ''));
    expect(p('Сахар 2 столовые ложки'), ('Сахар', 2, 'ст. л.', ''));
    expect(p('1 ложка соли'), ('Соли', 1, 'ложка', ''));
    expect(p('Масло: 1/2 ч.л.'), ('Масло', .5, 'ч. л.', ''));
    expect(p('1 лук большой'), ('Лук большой', 1, '', ''));
    expect(p('Лук 1 шт. (крупный)'), ('Лук', 1, 'шт', 'крупный'));
    expect(p('Соль по вкусу'), ('Соль', null, 'по вкусу', ''));
    expect(p('Молоко 2,5% 1 л'), ('Молоко 2,5%', 1, 'л', ''));
    expect(p('Стакан молока'), ('Стакан молока', null, '', ''));
    // Not understood: left whole.
    expect(p('5-6 картофелин'), ('5-6 картофелин', null, '', ''));
    expect(p('Молоко 2,5%'), ('Молоко 2,5%', null, '', ''));
    expect(p('  '), isNull);
  });

  test('units agree with the amount', () {
    String q(double? a, String u) =>
        Ingredient(name: 'x', amount: a, unit: u).quantity();
    expect(
      [
        for (final a in const [1.0, .5, 2.0, 5.0, 11.0, 21.0]) q(a, 'ложка'),
      ],
      ['1 ложка', '½ ложки', '2 ложки', '5 ложек', '11 ложек', '21 ложка'],
    );
    expect(q(1.5, 'стакан'), '1½ стакана');
    expect(q(3, 'ст. л.'), '3 ст. л.');
    expect(q(null, 'г'), '');
    expect(q(null, 'щепотка'), 'щепотка');
    expect(q(1, ''), '1');
  });

  test('steps of a copied recipe lose their numbers', () {
    expect(parseSteps('1. Замесить\n\nШаг 2: Выпекать 40 минут\n3) Остудить'), [
      'Замесить',
      'Выпекать 40 минут',
      'Остудить',
    ]);
  });

  testWidgets('ingredients: the cursor goes on, lists fall into lines', (
    tester,
  ) async {
    final n = Node(id: 'r', type: NodeType.note, title: 'Суп');
    n.data['template'] = 'recipe';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: IngredientsView(node: n, viewMode: false, onChanged: () {}),
          ),
        ),
      ),
    );
    bool focused(Key k) => tester
        .widget<EditableText>(
          find.descendant(
            of: find.byKey(k),
            matching: find.byType(EditableText),
          ),
        )
        .focusNode
        .hasFocus;
    Future<void> next() async {
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
    }

    List<String> all() => [for (final i in ingredientsOf(n)) i.describe()];
    const name0 = Key('ingName_0'), name1 = Key('ingName_1');
    await tester.tap(find.byKey(const Key('ingAdd')));
    await tester.pumpAndSettle();
    expect(focused(name0), isTrue);
    await tester.enterText(find.byKey(name0), 'Морковь');
    await tester.tap(find.byKey(const Key('ingAdd')));
    await tester.pumpAndSettle();
    // What the user met: the keyboard stayed with the first.
    expect(focused(name1), isTrue);
    // Pressed again: the empty one is not doubled.
    await tester.tap(find.byKey(const Key('ingAdd')));
    await tester.pumpAndSettle();
    expect(ingredientsOf(n).length, 2);

    await tester.enterText(find.byKey(name1), '1 лук большой');
    await next();
    expect(all().take(2), ['Морковь', 'Лук большой — 1']);
    expect(focused(const Key('ingName_2')), isTrue);
    await tester.enterText(find.byKey(const Key('ingName_2')), 'Сахар');
    await next();
    expect(focused(const Key('ingAmount_2')), isTrue);
    await tester.enterText(find.byKey(const Key('ingAmount_2')), '2');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ingUnit_2')));
    await tester.pumpAndSettle();
    expect(find.text('столовая ложка'), findsOneWidget);
    await tester.tap(find.byKey(const Key('unit_ложка')));
    await tester.pumpAndSettle();
    expect(all().last, 'Сахар — 2 ложки');

    // «По вкусу» clears the amount on the screen too.
    await tester.tap(find.byKey(const Key('ingUnit_2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('unit_по вкусу')));
    await tester.pumpAndSettle();
    expect(find.text('2'), findsNothing);

    // A whole list in one go.
    await tester.tap(find.byKey(const Key('ingAdd')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('ingName_3')),
      'Мука — 300 г\nМолоко 1 стакан\n\nСоль по вкусу',
    );
    await tester.pumpAndSettle();
    expect(all().skip(3), [
      'Мука — 300 г',
      'Молоко — 1 стакан',
      'Соль — по вкусу',
    ]);
  });

  test('timers follow their steps', () async {
    final app = AppState(
      FakeServices(await tempDir()),
      iterations: testIterations,
      autoBackupAllowed: false,
    );
    for (final i in [0, 2]) {
      await app.startCookTimer(
        'r#$i',
        noteId: 'r',
        title: 'Суп',
        body: 'Шаг ${i + 1} готов',
        duration: const Duration(minutes: 5),
      );
    }
    // The second step went, the third is the second now.
    await app.moveCookTimers('r', (i) => i > 1 ? i - 1 : i);
    expect(
      {for (final e in app.cookTimers.entries) e.key: e.value.body},
      {'r#0': 'Шаг 1 готов', 'r#1': 'Шаг 2 готов'},
    );
    await app.moveCookTimers('r', (i) => i == 0 ? null : 0);
    expect(app.cookTimers.values.single.body, 'Шаг 1 готов');
  });
}
