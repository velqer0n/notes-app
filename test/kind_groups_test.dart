import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/kind_groups.dart';
import 'package:notty/data/models.dart';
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
  test('characters split by organisation (with its parts), gender', () async {
    final (_, v) = await newVault();
    final f = await v.createFolder(null, 'Блич');
    final gotei = await v.createNode(
      NodeType.note,
      f.id,
      title: 'Готей 13',
      template: 'group',
    );
    final squad = await v.createNode(
      NodeType.note,
      f.id,
      title: '4 отряд',
      template: 'group',
    );
    await v.addRelation(squad, 'partOf', gotei);
    final a = await v.createNode(
      NodeType.note,
      f.id,
      title: 'Унохана',
      template: 'character',
    );
    a.data['gender'] = 'Женский';
    await v.save(a);
    final b = await v.createNode(
      NodeType.note,
      f.id,
      title: 'Ичиго',
      template: 'character',
    );
    b.data['gender'] = 'Мужской';
    await v.save(b);
    await v.addRelation(squad, 'hasMember', a);
    final subs = kindSubs('Персонажи', [a, b], v.orgIndex());
    final labels = [for (final s in subs) '${s.label}·${s.depth}·${s.count}'];
    expect(labels, containsAll(['Готей 13·0·1', '4 отряд·1·1']));
    expect(labels, containsAll(['Женские·0·1', 'Мужские·0·1']));
    final org = subs.firstWhere((s) => s.label == 'Готей 13');
    expect(fitsKindSub(a, org.id, v.orgIndex()), isTrue);
    expect(fitsKindSub(b, org.id, v.orgIndex()), isFalse);
    // One value for everyone splits nothing.
    expect(
      kindSubs('Персонажи', [a], v.orgIndex()).where((s) => s.section == 'Пол'),
      isEmpty,
    );
  });

  testWidgets('kind chips gather from subfolders and open their lines', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      final u = await v.createFolder(null, 'Вселенная');
      final chars = await v.createFolder(u.id, 'Персонажи');
      final girls = await v.createFolder(chars.id, 'Девушки');
      for (var i = 0; i < 6; i++) {
        final c = await v.createNode(
          NodeType.note,
          i < 3 ? girls.id : chars.id,
          title: 'Герой $i',
          template: 'character',
        );
        c.data['gender'] = i < 3 ? 'Женский' : 'Мужской';
        await v.save(c);
      }
      for (var i = 0; i < 2; i++) {
        final t = await v.createNode(
          NodeType.note,
          u.id,
          title: 'Банкай $i',
          template: 'technique',
        );
        await v.save(t);
      }
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Вселенная'));
    await _settle(tester);
    // Only a folder and two notes here, but the characters inside count.
    expect(find.byKey(const Key('kindChips')), findsOneWidget);
    expect(find.text('Персонажи 6'), findsOneWidget);
    await tester.tap(find.byKey(const Key('kind_Персонажи')));
    await _settle(tester);
    expect(find.byKey(const Key('kindSubs')), findsOneWidget);
    await tester.tap(find.byKey(const Key('kindSub_Женские')));
    await _settle(tester);
    expect(find.text('Персонажи: Женские 3'), findsOneWidget);
    expect(find.byType(ItemTile), findsNWidgets(3));
    // The whole kind again.
    await tester.ensureVisible(find.byKey(const Key('kind_Персонажи')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('kind_Персонажи')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('kindSub_all')));
    await _settle(tester);
    expect(find.byType(ItemTile), findsNWidgets(6));
    await tester.drag(find.byKey(const Key('kindChips')), const Offset(600, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('kind_all')));
    await _settle(tester);
    expect(find.byType(ItemTile), findsNWidgets(3));
  });

  testWidgets('organisations in the list fold, and stay as left', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      final u = await v.createFolder(null, 'Вселенная');
      Future<Node> org(String title, [Node? up]) async {
        final g = await v.createNode(
          NodeType.note,
          u.id,
          title: title,
          template: 'group',
        );
        if (up != null) await v.addRelation(g, 'partOf', up);
        return g;
      }

      final a = await org('Готэй'), b = await org('Рейх');
      final squads = [
        await org('1-й отряд', a),
        await org('2-й отряд', a),
        await org('Рыцари', b),
      ];
      for (final (i, g) in squads.indexed) {
        final c = await v.createNode(
          NodeType.note,
          u.id,
          title: 'Герой $i',
          template: 'character',
        );
        await v.addRelation(c, 'member', g);
      }
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Вселенная'));
    await _settle(tester);
    Future<void> tap(String key) async {
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(key)));
      await _settle(tester);
    }

    final squad = find.byKey(const Key('kindSub_1-й отряд'));
    final knights = find.byKey(const Key('kindSub_Рыцари'));
    await tap('kind_Персонажи');
    expect(find.byKey(const Key('kindSub_Готэй')), findsOneWidget);
    expect(squad, findsNothing);
    await tap('kindFold_Готэй');
    expect(squad, findsOneWidget);
    expect(knights, findsNothing);
    await tap('kindFoldAll');
    expect(knights, findsOneWidget);
    await tap('kindFoldAll');
    expect(squad, findsNothing);
    await tap('kindFold_Готэй');
    // Closed and opened again: as it was left.
    await tester.binding.handlePopRoute();
    await _settle(tester);
    await tap('kind_Персонажи');
    expect(squad, findsOneWidget);
    expect(knights, findsNothing);
    await tester.tap(find.text('Организации'));
    await _settle(tester);
    expect(find.byKey(const Key('kindSub_Готэй')), findsNothing);
    await tester.tap(find.text('Организации'));
    await _settle(tester);
    // The chosen one is seen though its organisation is folded.
    await tap('kindSub_1-й отряд');
    expect(find.text('Персонажи: 1-й отряд 1'), findsOneWidget);
  });
}
