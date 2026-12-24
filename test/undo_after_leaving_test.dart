import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/recipe.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/widgets/recipe_view.dart';

import 'fakes.dart';

/// «ОТМЕНИТЬ» of a message is still there after the note was left: what it
/// brings back must reach the disk, not only the screen that is gone.
void main() {
  Future<void> open(WidgetTester t, Node n) async {
    unawaited(openNode(t.element(find.byType(Scaffold).first), n));
    await pumpIo(t);
  }

  Future<void> leave(WidgetTester t) async {
    t.state<NavigatorState>(find.byType(Navigator).first).pop();
    await pumpIo(t, rounds: 20);
  }

  testWidgets('an episode marked by mistake', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final title = await io(tester, () async {
      final n = await app.vault.createNode(
        NodeType.note,
        null,
        title: 'Клинок',
        template: 'title',
      );
      n.data['kind'] = 'Аниме';
      applyParts(n, [TitlePart(count: 12)]);
      markWatched(n, 1, 3, day: '2026-01-01');
      await app.vault.save(n);
      return n;
    });
    await open(tester, title);
    await tester.ensureVisible(find.byKey(const Key('ep_4')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('ep_4')));
    await pumpIo(tester, rounds: 10);
    expect(isWatched(title, 4), isTrue);
    await leave(tester);
    // Another day is asked for although the note is closed.
    await tester.tap(find.text('ДРУГОЙ ДЕНЬ'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Вчера'));
    await pumpIo(tester, rounds: 10);
    expect(tester.takeException(), isNull);
    final day = DateTime.now().subtract(const Duration(days: 1));
    expect(watchDayOf(title, 4, 4), dayKey(day));
  });

  testWidgets('an ingredient and a step', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final dish = await io(tester, () async {
      final n = await app.vault.createNode(
        NodeType.note,
        null,
        title: 'Суп',
        template: 'recipe',
      );
      n.data['ingredients'] = [
        Ingredient(name: 'Лук').toJson(),
        Ingredient(name: 'Соль').toJson(),
      ];
      n.data['steps'] = [CookStep(text: 'Варить').toJson()];
      n.data['viewMode'] = false;
      await app.vault.save(n);
      return n;
    });
    for (final (remove, count) in [
      (
        find.descendant(
          of: find.byType(IngredientsView),
          matching: find.widgetWithIcon(IconButton, Icons.close),
        ),
        () => ingredientsOf(dish).length,
      ),
      (
        find.descendant(
          of: find.byType(CookStepsView),
          matching: find.widgetWithIcon(IconButton, Icons.close),
        ),
        () => stepsOf(dish).length,
      ),
    ]) {
      final was = count();
      await open(tester, dish);
      await tester.tap(find.byTooltip('Редактировать'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.ensureVisible(remove.first);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(remove.first);
      await pumpIo(tester, rounds: 10);
      expect(count(), was - 1);
      await leave(tester);
      final saved = app.vault.get(dish.id)!.updatedAt;
      await tester.tap(find.text('ВЕРНУТЬ'));
      await pumpIo(tester, rounds: 10);
      expect(tester.takeException(), isNull);
      expect(count(), was);
      expect(app.vault.get(dish.id)!.updatedAt.isBefore(saved), isFalse);
    }
  });
}
