import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/relations.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/screens/tree_screen.dart';

import 'fakes.dart';

Future<Node> _make(
  WidgetTester tester,
  Vault v,
  String title, {
  String? template,
  Map<String, dynamic> data = const {},
}) async {
  final n = (await tester.runAsync(
    () => v.createNode(NodeType.note, null, title: title, template: template),
  ))!;
  if (data.isNotEmpty) {
    n.data.addAll(data);
    await tester.runAsync(() => v.save(n));
  }
  return n;
}

Future<void> _settle(WidgetTester tester) async {
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

Finder _vertical() => find
    .byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    )
    .first;

/// Scrolls [f] into view, clear of the bottom bar.
Future<void> _show(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 200, scrollable: _vertical());
  await tester.pumpAndSettle();
  unawaited(Scrollable.ensureVisible(tester.element(f), alignment: 0.4));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('family tree: cards, kinship, quick add', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final minato = await _make(
      tester,
      v,
      'Минато',
      template: 'character',
      data: {'gender': 'Мужской'},
    );
    final naruto = await _make(
      tester,
      v,
      'Наруто',
      template: 'character',
      data: {'gender': 'Мужской'},
    );
    final boruto = await _make(
      tester,
      v,
      'Боруто',
      template: 'character',
      data: {'gender': 'Мужской'},
    );
    await tester.runAsync(() => v.addRelation(naruto, 'parent', minato));
    await tester.runAsync(() => v.addRelation(boruto, 'parent', naruto));
    await tester.pumpAndSettle();

    // From the card: "Связи" → "Древо".
    unawaited(openNode(tester.element(find.byType(Scaffold).first), boruto));
    await _settle(tester);
    await charTab(tester, 'rels');
    await tester.scrollUntilVisible(
      find.byKey(const Key('openTree')),
      200,
      scrollable: _vertical(),
    );
    await tester.tap(find.byKey(const Key('openTree')));
    await _settle(tester);
    expect(find.byType(TreeScreen), findsOneWidget);
    for (final n in [minato, naruto, boruto]) {
      expect(find.byKey(Key('tree_${n.id}')), findsOneWidget);
    }
    expect(find.textContaining('поколений: 3'), findsOneWidget);

    // Seen from Боруто, Минато is his grandfather.
    await tester.tap(find.byKey(Key('tree_${minato.id}')));
    await tester.pumpAndSettle();
    expect(find.textContaining('дедушка'), findsOneWidget);

    // Quick add: a daughter for Минато, created right here.
    await tester.tap(find.byKey(const Key('treeAdd_child')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('pickerSearch')),
      'Нару-младшая',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pickerCreate')));
    await _settle(tester);
    final kid = v.all.firstWhere((n) => n.title == 'Нару-младшая');
    expect(find.byKey(Key('tree_${kid.id}')), findsOneWidget);

    // The way up to the ancestors does not fold in the tree of one person;
    // in the whole family a branch does, and shows how many are hidden.
    if (find.byKey(const Key('treeSideKin')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('treeWhole')));
      await tester.pumpAndSettle();
    }
    await tester.longPress(find.byKey(Key('tree_${naruto.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('tree_${boruto.id}')), findsNothing);
    expect(find.byKey(Key('treeFolded_${naruto.id}')), findsOneWidget);
  });

  testWidgets('organisation: roles, former members, former leader', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final akatsuki = await _make(tester, v, 'Акацуки', template: 'group');
    final pain = await _make(tester, v, 'Пейн', template: 'character');
    final itachi = await _make(tester, v, 'Итачи', template: 'character');
    final oro = await _make(tester, v, 'Орочимару', template: 'character');
    for (final m in [itachi, oro]) {
      await tester.runAsync(() => v.addRelation(akatsuki, 'hasMember', m));
    }
    await tester.runAsync(() => v.addRelation(akatsuki, 'leader', pain));
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), akatsuki));
    await _settle(tester);

    Future<void> menu(Node m) async {
      await _show(tester, find.byKey(Key('member_${m.id}')));
      await tester.longPress(find.byKey(Key('member_${m.id}')));
      await tester.pumpAndSettle();
    }

    await _show(tester, find.text('Лидеры (1)'));
    await menu(itachi);
    await tester.tap(find.byKey(const Key('memberRole_разведчик')));
    await _settle(tester);
    RelView rel(Node m, String kind) => v
        .relationsOf(akatsuki)
        .firstWhere((r) => r.other.id == m.id && r.kind.id == kind);
    expect(rel(itachi, 'hasMember').role, 'разведчик');
    expect(find.text('разведчик'), findsOneWidget);

    await menu(oro);
    await tester.tap(find.byKey(const Key('memberFormer')));
    await _settle(tester);
    expect(rel(oro, 'hasMember').former, isTrue);
    expect(find.text('Бывшие (1)'), findsOneWidget);

    await menu(pain);
    await tester.tap(find.byKey(const Key('memberExLeader')));
    await _settle(tester);
    expect(rel(pain, 'leader').former, isTrue);
    expect(find.text('Лидеры (1)'), findsNothing);
    expect(find.text('Бывшие (2)'), findsOneWidget);
    expect(find.text('бывш. лидер'), findsOneWidget);
  });

  testWidgets('relation details: former, source, spoiler hidden until tap', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final obito = await _make(tester, v, 'Обито', template: 'character');
    final tobi = await _make(tester, v, 'Тоби', template: 'character');
    await tester.runAsync(
      () => v.addRelation(obito, 'custom', tobi, label: 'он же'),
    );
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), obito));
    await _settle(tester);
    await charTab(tester, 'rels');
    final chip = find.byKey(const Key('rel_Тоби'));
    await _show(tester, chip);
    await tester.longPress(chip);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('relMore')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('relSource_аниме')));
    await tester.tap(find.byKey(const Key('relSpoiler')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('relSpoilerUntil')),
      '4-я война',
    );
    await tester.tap(find.byKey(const Key('relSave')));
    await _settle(tester);
    final r = obito.relations.single;
    expect(r.source, 'аниме');
    expect(r.spoiler, '4-я война');
    expect(find.text('Спойлер (4-я война)'), findsOneWidget);
    expect(find.text('Тоби'), findsNothing);
    await tester.tap(find.text('Спойлер (4-я война)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Тоби'), findsWidgets);
  });

  testWidgets('a folder as a universe: titles in order, nested orgs', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final folder = (await tester.runAsync(
      () => v.createNode(NodeType.folder, null, title: 'Наруто'),
    ))!;
    Future<Node> inside(String t, String tpl, Map<String, dynamic> d) async {
      final n = (await tester.runAsync(
        () => v.createNode(NodeType.note, folder.id, title: t, template: tpl),
      ))!;
      n.data.addAll(d);
      await tester.runAsync(() => v.save(n));
      return n;
    }

    final anime = await inside('Наруто (аниме)', 'title', {'kind': 'Аниме'});
    final manga = await inside('Наруто (манга)', 'title', {'kind': 'Манга'});
    final konoha = await inside('Коноха', 'group', {});
    final anbu = await inside('АНБУ', 'group', {});
    final kakashi = await inside('Какаши', 'character', {});
    await tester.runAsync(() => v.addRelation(anbu, 'partOf', konoha));
    await tester.runAsync(() => v.addRelation(anbu, 'hasMember', kakashi));
    await tester.pumpAndSettle();

    // Marked from the folder's menu.
    await tester.longPress(find.text('Наруто'));
    await tester.pumpAndSettle();
    await tapInMenu(tester, 'action_universe');
    await _settle(tester);
    expect(v.get(folder.id)!.data['universe'], isTrue);
    await tester.tap(find.text('Наруто'));
    await _settle(tester);
    expect(find.byKey(const Key('universeHub')), findsOneWidget);
    // Manga before anime.
    final m = tester.getTopLeft(find.byKey(Key('universeTitle_${manga.id}')));
    final a = tester.getTopLeft(find.byKey(Key('universeTitle_${anime.id}')));
    expect(m.dx, lessThan(a.dx));

    await tester.tap(find.byKey(const Key('universeOrgs')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('orgTree_${anbu.id}')), findsNothing);
    await tester.tap(find.byKey(Key('orgFold_${konoha.id}')));
    await tester.pumpAndSettle();
    final top = tester.getTopLeft(
      find.descendant(
        of: find.byKey(Key('orgTree_${konoha.id}')),
        matching: find.text('Коноха'),
      ),
    );
    final sub = tester.getTopLeft(
      find.descendant(
        of: find.byKey(Key('orgTree_${anbu.id}')),
        matching: find.text('АНБУ'),
      ),
    );
    expect(sub.dx, greaterThan(top.dx));
    expect(sub.dy, greaterThan(top.dy));
    expect(find.textContaining('в подразделениях: 1'), findsOneWidget);
  });
}
