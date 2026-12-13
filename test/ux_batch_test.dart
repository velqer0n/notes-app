import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/ui/navigation.dart' show openNode;
import 'package:notty/ui/widgets/item_tile.dart';

import 'fakes.dart';
import 'helpers.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await pumpIo(tester);
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

void main() {
  test('an anime shows the characters of the whole universe', () async {
    final (_, v) = await newVault();
    final u = await v.createFolder(null, 'Госпожа Кагуя');
    u.data['universe'] = true;
    await v.save(u);
    final manga = await v.createNode(
      NodeType.note,
      u.id,
      title: 'Кагуя — манга',
      template: 'title',
    );
    final anime = await v.createNode(
      NodeType.note,
      u.id,
      title: 'Кагуя — аниме',
      template: 'title',
    );
    final kaguya = await v.createNode(
      NodeType.note,
      u.id,
      title: 'Кагуя',
      template: 'character',
    );
    kaguya.data['sourceId'] = manga.id;
    await v.save(kaguya);
    expect(v.workCharacters(anime).map((c) => c.id), [kaguya.id]);
    // Outside the universe: not.
    final other = await v.createNode(
      NodeType.note,
      null,
      title: 'Другое',
      template: 'title',
    );
    expect(v.workCharacters(other), isEmpty);
  });

  testWidgets('seen but no episodes marked: no "start watching"', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Атака титанов',
        template: 'title',
      );
      setProgressTotal(t, 2);
      t.data['status'] = 'Завершено';
      await v.save(t);
      return t;
    });
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), t));
    await _settle(tester);
    expect(find.text('НАЧАТЬ СМОТРЕТЬ'), findsNothing);
    expect(find.text('Просмотрено · серии не отмечены'), findsOneWidget);
    await tester.tap(find.byKey(const Key('markAllSeen')));
    await _settle(tester);
    expect(progressOf(v.get(t.id)!).done, 2);
    expect(v.get(t.id)!.str('status'), 'Завершено');
  });

  testWidgets('a mixed folder: kind chips; empty sections wait as chips', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    late Node hero;
    final u = await io(tester, () async {
      final u = await v.createFolder(null, 'Вселенная');
      for (var i = 0; i < 5; i++) {
        final c = await v.createNode(
          NodeType.note,
          u.id,
          title: 'Герой $i',
          template: 'character',
        );
        if (i == 0) hero = c;
      }
      for (var i = 0; i < 3; i++) {
        await v.createNode(
          NodeType.note,
          u.id,
          title: 'Тайтл $i',
          template: 'title',
        );
      }
      return u;
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Вселенная'));
    await _settle(tester);
    expect(find.byKey(const Key('kindChips')), findsOneWidget);
    expect(find.text('Персонажи 5'), findsOneWidget);
    await tester.tap(find.byKey(const Key('kind_Персонажи')));
    await _settle(tester);
    expect(find.byType(ItemTile), findsNWidgets(5));
    expect(u.id, isNotEmpty);

    // A character with an empty section: a chip, not a big empty box.
    hero.sections = [Section(title: 'История')];
    await io(tester, () => v.save(hero));
    unawaited(openNode(tester.element(find.byType(Scaffold).first), hero));
    await _settle(tester);
    final chip = find.byKey(const Key('openSection_История'));
    await tester.scrollUntilVisible(
      chip,
      200,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    expect(chip, findsOneWidget);
    expect(find.text('История'), findsOneWidget); // only the chip
    unawaited(Scrollable.ensureVisible(tester.element(chip), alignment: 0.4));
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await _settle(tester);
    expect(chip, findsNothing);
    expect(find.text('История'), findsOneWidget); // now the section
  });
}
