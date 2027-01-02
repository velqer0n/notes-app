import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/relations.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/data/stats.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/ui/navigation.dart' show deleteItems, openNode;
import 'package:notty/ui/theme.dart' show NColors;
import 'package:notty/ui/widgets/criteria_ratings.dart';
import 'package:notty/ui/widgets/item_icon.dart' show SheetGlyph;
import 'package:notty/ui/screens/criteria_settings_screen.dart';
import 'package:notty/ui/screens/drawer_settings_screen.dart';
import 'package:notty/ui/screens/graph_screen.dart';
import 'package:notty/ui/screens/settings_screen.dart'
    show SettingsScreen, SettingsSection, createLinkedSample;
import 'package:notty/ui/widgets/item_tile.dart' show ItemRow;

import 'fakes.dart';

Future<void> settle(WidgetTester tester) async {
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

/// Lets the editor's delayed autosave run.
Future<void> autosave(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 700));
  await settle(tester);
}

Future<void> goBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await settle(tester);
}

/// Scrolls the editor until [key] is on screen.
Future<void> scrollTo(WidgetTester tester, Key key) async {
  await tester.dragUntilVisible(
    find.byKey(key),
    find.byType(ListView).first,
    const Offset(0, -250),
  );
  await tester.pumpAndSettle();
}

Future<void> menu(WidgetTester tester, String item) async {
  await tester.tap(find.byKey(const Key('editorMenu')));
  await tester.pumpAndSettle();
  if (find.text(item).evaluate().isEmpty) {
    await tester.tap(find.byKey(const Key('menuMore')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(item));
  }
  await tester.tap(find.text(item));
  await settle(tester);
}

Future<void> drawer(WidgetTester tester, String item) async {
  await tester.tap(find.byIcon(Icons.menu));
  await tester.pumpAndSettle();
  // The menu is long: scroll to the item.
  await tester.scrollUntilVisible(
    find.text(item),
    100,
    scrollable: find
        .descendant(of: find.byType(Drawer), matching: find.byType(Scrollable))
        .first,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(item));
  await settle(tester);
}

void main() {
  testWidgets('relations: add a parent, the parent sees the child, graph', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(
      tester,
      () => v.createNode(
        NodeType.note,
        null,
        title: 'Итачи',
        template: 'character',
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Итачи'));
    await settle(tester);

    await charTab(tester, 'rels');
    await scrollTo(tester, const Key('addRelation'));
    await tester.tap(find.byKey(const Key('addRelation')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('relType_parent')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('pickerSearch')), 'Фугаку');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pickerCreate')));
    await settle(tester);

    final itachi = v.all.firstWhere((n) => n.title == 'Итачи');
    final fugaku = v.all.firstWhere((n) => n.title == 'Фугаку');
    expect(fugaku.data['template'], 'character'); // made as a character
    expect(itachi.relations.single.targetId, fugaku.id);
    expect(find.text('Родители'), findsOneWidget);

    // Open the parent: it lists Итачи under "Дети".
    await tester.ensureVisible(find.byKey(const Key('rel_Фугаку')));
    await tester.tap(find.byKey(const Key('rel_Фугаку')));
    await settle(tester);
    await charTab(tester, 'rels');
    await scrollTo(tester, const Key('relations'));
    expect(find.text('Дети'), findsOneWidget);
    expect(find.byKey(const Key('rel_Итачи')), findsOneWidget);

    // Graph and family tree.
    await tester.tap(find.byKey(const Key('openGraph')));
    await settle(tester);
    expect(find.byKey(const Key('gnode_Итачи')), findsOneWidget);
    expect(find.byKey(const Key('gnode_Фугаку')), findsOneWidget);
    await tester.tap(find.byKey(const Key('treeToggle')));
    await settle(tester);
    expect(find.byKey(const Key('gnode_Итачи')), findsOneWidget);
    // Tap another person → focus on them.
    await tester.tap(find.byKey(const Key('gnode_Итачи')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('graphFocus')));
    await settle(tester);
    expect(find.text('Итачи'), findsWidgets);

    // Removing from the other side.
    await goBack(tester);
    await tester.longPress(find.byKey(const Key('rel_Итачи')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('relRemove')));
    await settle(tester);
    expect(itachi.relations, isEmpty);
  });

  testWidgets('"Скрыть лишнее": everything as one text, copied at once', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      final c = await v.createNode(
        NodeType.note,
        null,
        title: 'Сильфиетта',
        template: 'character',
      );
      c.data['role'] = 'Главный герой';
      c.sections = [
        Section(title: 'Характер', text: 'Добрая, застенчивая'),
        Section(title: 'Способности', text: 'Беззвучная магия'),
      ];
      await v.save(c);
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сильфиетта'));
    await settle(tester);

    await tester.tap(find.byKey(const Key('editorMenu')));
    await tester.pumpAndSettle();
    await tapInMenu(tester, 'menu_plain');
    await tester.pumpAndSettle();
    final text = tester
        .widget<SelectableText>(find.byKey(const Key('plainText')))
        .data!;
    expect(text, contains('Роль: Главный герой'));
    expect(text, contains('ХАРАКТЕР\nДобрая, застенчивая'));
    expect(text, contains('СПОСОБНОСТИ\nБеззвучная магия'));
    await tester.tap(find.byKey(const Key('copyAll')));
    await settle(tester);
    expect(services.copied.last.$1, text);
    // Back to the normal view.
    await tester.tap(find.byKey(const Key('plainToggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('titleField')), findsOneWidget);
  });

  testWidgets('bank card: formatting, hidden secrets, screenshots blocked', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    await tester.tap(find.byKey(const Key('fab')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('create_card')));
    await settle(tester);
    expect(services.secure, isTrue);

    await tester.enterText(find.byKey(const Key('titleField')), 'Зарплатная');
    await tester.enterText(
      find.byKey(const Key('card_number')),
      '4111111111111111',
    );
    await tester.enterText(find.byKey(const Key('card_cvv')), '1234567');
    await tester.enterText(find.byKey(const Key('card_expiry')), '1229');
    await tester.pumpAndSettle();
    final node = app.vault.all.firstWhere((n) => n.title == 'Зарплатная');
    expect(node.data['number'], '4111111111111111');
    expect(node.data['cvv'], '1234'); // 4 digits max
    expect(node.data['expiry'], '12/29');
    expect(find.text('4111 1111 1111 1111'), findsOneWidget); // the field
    expect(find.text('•••• 1111'), findsOneWidget); // the picture
    expect(find.text('Visa'), findsWidgets);
    final cvv = tester.widget<TextField>(find.byKey(const Key('card_cvv')));
    expect(cvv.obscureText, isTrue);

    await tester.tap(find.byKey(const Key('copy_number')));
    await settle(tester);
    expect(services.copied.last, (
      '4111111111111111',
      const Duration(seconds: 60),
    ));

    // "Не очищать" in settings: the copy stays.
    await io(
      tester,
      () =>
          app.updateSettings(app.vault.settings.copyWith(clipboardSeconds: 0)),
    );
    await tester.tap(find.byKey(const Key('copy_number')));
    await settle(tester);
    expect(services.copied.last.$2, isNull);

    await goBack(tester);
    await pumpIo(tester);
    expect(services.secure, isFalse);
    expect(find.text('Зарплатная'), findsOneWidget);
  });

  testWidgets('[[link]]: suggestions while typing', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () => v.createNode(NodeType.note, null, title: 'Саске'));
    await io(tester, () => v.createNode(NodeType.note, null, title: 'Итачи'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Итачи'));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('contentField')), 'Брат: [[Са');
    await tester.pumpAndSettle();
    final sasuke = v.all.firstWhere((n) => n.title == 'Саске');
    await tester.tap(find.byKey(Key('wiki_${sasuke.id}')));
    await settle(tester);
    final itachi = v.all.firstWhere((n) => n.title == 'Итачи');
    expect(itachi.text, 'Брат: [[Саске]]');
    await goBack(tester); // saved on leaving
    expect(v.backlinks(sasuke.id).single.id, itachi.id);
  });

  testWidgets('tier list: move an item to S', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Сила',
        template: 'tier',
      );
      setTiers(t, defaultTiers(), [RankEntry(text: 'Какаши')]);
      await v.save(t);
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сила'));
    await settle(tester);
    await scrollTo(tester, const Key('tierItem_Какаши'));
    await tester.tap(find.byKey(const Key('tierItem_Какаши')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('moveTo_S')));
    await settle(tester);
    final t = v.all.firstWhere((n) => n.title == 'Сила');
    expect(
      tierRows(t).firstWhere((r) => r.name == 'S').items.single.text,
      'Какаши',
    );
    expect(tierPool(t), isEmpty);
  });

  testWidgets('tier list: order inside a tier, a level above', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Сила',
        template: 'tier',
      );
      // An older list: S…D, three in B.
      final rows = [
        for (final n in ['S', 'A', 'B']) TierRow(name: n, color: 0xFFFF7F7F),
      ];
      rows[2].items.addAll([
        RankEntry(text: 'Какаши'),
        RankEntry(text: 'Гай'),
        RankEntry(text: 'Асума'),
      ]);
      setTiers(t, rows, []);
      await v.save(t);
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сила'));
    await settle(tester);
    List<String> b() =>
        tierRows(v.all.firstWhere((n) => n.title == 'Сила'))
            .firstWhere((r) => r.name == 'B')
            .items
            .map((e) => e.text)
            .toList();

    // Drag "Асума" onto "Какаши": it goes before him, inside B.
    await scrollTo(tester, const Key('tierItem_Асума'));
    final from = tester.getCenter(find.byKey(const Key('tierItem_Асума')));
    final to = tester.getCenter(find.byKey(const Key('tierItem_Какаши')));
    final g = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 700));
    for (var k = 1; k <= 10; k++) {
      await g.moveTo(Offset.lerp(from, to, k / 10)!);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await settle(tester);
    expect(b(), ['Асума', 'Какаши', 'Гай']);

    // And with the menu: "Гай" one place left.
    await tester.tap(find.byKey(const Key('tierItem_Гай')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tierLeft')));
    await settle(tester);
    expect(b(), ['Асума', 'Гай', 'Какаши']);

    // S+ above S.
    await scrollTo(tester, const Key('tier_S'));
    await tester.tap(find.text('S').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tierAbove')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('СОХРАНИТЬ'));
    await settle(tester);
    expect(
      tierRows(v.all.firstWhere((n) => n.title == 'Сила')).map((r) => r.name),
      ['S+', 'S', 'A', 'B'],
    );
  });

  testWidgets('progress: +1 starts watching', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Наруто',
        template: 'title',
      );
      t.data.addAll({'kind': 'Аниме', 'count': '12', 'status': 'Хочу'});
      await v.save(t);
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Наруто').last);
    await settle(tester);
    // "Начать смотреть: Серия 1" with +1 right at the top.
    expect(find.text('Серия 1'), findsOneWidget);
    await tester.tap(find.byKey(const Key('continuePlus')));
    await settle(tester);
    final t = v.all.firstWhere((n) => n.title == 'Наруто');
    expect(t.data['progress'], 1);
    expect(t.data['status'], 'В процессе');
    expect(find.text('Серия 2'), findsOneWidget);
    expect(find.text('Смотрю'), findsOneWidget);
    // The totals are under "Подробнее".
    await tester.tap(find.byKey(const Key('titleDetails')));
    await settle(tester);
    await scrollTo(tester, const Key('progressPlus'));
    expect(find.text('осталось 11 эп.'), findsOneWidget);
    // Seasons: 3 out, 1 watched.
    await tester.ensureVisible(find.byKey(const Key('partsTotal')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('partsTotal')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '3');
    await tester.tap(find.text('СОХРАНИТЬ'));
    await settle(tester);
    await tester.ensureVisible(find.byKey(const Key('partsPlus')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('partsPlus')));
    await settle(tester);
    expect(partsOf(t), (done: 1, total: 3));
    expect(find.text('осталось 2 сез.'), findsOneWidget);
    // Game fields are not shown for anime.
    expect(find.text('Наиграно часов'), findsNothing);

    // A light novel counts volumes and chapters.
    t.data['kind'] = 'Ранобэ';
    await io(tester, () => v.save(t));
    await goBack(tester);
    await tester.tap(find.text('Наруто').last);
    await settle(tester);
    // «Подробнее» stays open as it was left.
    await scrollTo(tester, const Key('partsValue'));
    expect(find.text('Тома'), findsOneWidget);
    expect(find.text('Главы'), findsWidgets);
  });

  testWidgets('reminder: set from the menu, scheduled, shown', (tester) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    await io(
      tester,
      () => app.vault.createNode(NodeType.note, null, title: 'Серия'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Серия'));
    await settle(tester);
    await menu(tester, 'Напоминание');
    await tester.tap(find.byKey(const Key('rep_week')));
    await tester.enterText(find.byKey(const Key('remText')), 'смотреть');
    await tester.tap(find.byKey(const Key('remSave')));
    await autosave(tester);
    expect(find.byKey(const Key('reminderChip')), findsOneWidget);
    final n = app.vault.all.firstWhere((x) => x.title == 'Серия');
    expect(n.reminder!.repeat, Repeat.week);
    expect(services.scheduled.single.body, 'смотреть');
    expect(services.scheduled.single.payload, n.id);

    // Tapping the notification opens the note.
    await goBack(tester);
    services.onNotificationTap!(n.id);
    await settle(tester);
    expect(find.byKey(const Key('reminderChip')), findsOneWidget);
  });

  testWidgets('history: an earlier version can be put back', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    await io(tester, () async {
      final n = await app.vault.createNode(NodeType.note, null, title: 'План');
      n.text = 'первый вариант';
      await app.vault.save(n);
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('План'));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('contentField')), 'испорчено');
    await autosave(tester);
    await tester.tap(find.byKey(const Key('editorMenu')));
    await tester.pumpAndSettle();
    await tapInMenu(tester, 'menu_history');
    // The list is read from files while a spinner turns: on a slow CI that
    // outlasts pumpAndSettle, so wait for the list itself.
    for (
      var i = 0;
      i < 100 && find.byKey(const Key('version_0')).evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('version_0')));
    await tester.pumpAndSettle();
    expect(find.textContaining('первый вариант'), findsOneWidget);
    await tester.tap(find.byKey(const Key('restoreVersion')));
    await settle(tester);
    final n = app.vault.all.firstWhere((x) => x.title == 'План');
    // Restoring writes files: give a slow CI the time it needs.
    for (var i = 0; i < 50 && n.text != 'первый вариант'; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    expect(n.text, 'первый вариант');
    // The editor was reopened with the restored text (slow CI: wait).
    await pumpUntil(tester, find.text('первый вариант'));
    // The versions sheet may still be closing over the editor.
    for (var i = 0; i < 50; i++) {
      if (find.text('первый вариант').evaluate().length == 1) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    expect(find.text('первый вариант'), findsOneWidget);
  });

  testWidgets('sample universe: graph, stats, calendar, list view', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    await io(tester, () => createLinkedSample(app.vault, null));
    await tester.pumpAndSettle();

    await drawer(tester, 'Граф связей');
    expect(find.byKey(const Key('gnode_Итачи Учиха')), findsOneWidget);
    expect(find.byKey(const Key('gnode_Акацуки')), findsOneWidget);
    await goBack(tester);

    await drawer(tester, 'Статистика');
    expect(find.text('Тайтлов'), findsOneWidget);
    expect(find.text('Любимые жанры'), findsOneWidget);
    await goBack(tester);

    await drawer(tester, 'Календарь');
    expect(find.byKey(const Key('day_1')), findsOneWidget);
    await goBack(tester);

    // Organisation page lists its members.
    await tester.tap(find.text('Наруто').last);
    await settle(tester);
    await tester.tap(find.text('Акацуки'));
    await settle(tester);
    await tester.scrollUntilVisible(
      find.text('Участники (1)'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Участники (1)'), findsOneWidget);
    await goBack(tester);

    // The folder as a list with details.
    await tester.tap(find.byKey(const Key('sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('listView')));
    await settle(tester);
    await tester.tapAt(const Offset(10, 10)); // close the sheet
    await tester.pumpAndSettle();
    expect(find.byType(ItemRow), findsWidgets);
    expect(
      find.textContaining('Аниме · В процессе · 135/220 эп.'),
      findsOneWidget,
    );
  });

  testWidgets('favourites first; "Удалено" goes away by itself', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      await v.createFolder(null, 'Папка');
      await v.createNode(NodeType.note, null, title: 'Арбуз');
      final z = await v.createNode(NodeType.note, null, title: 'Яблоко');
      await v.toggleStar(z.id);
    });
    await tester.pumpAndSettle();
    final ya = tester.getTopLeft(find.text('Яблоко'));
    final folder = tester.getTopLeft(find.text('Папка'));
    final ar = tester.getTopLeft(find.text('Арбуз'));
    // The grid fills rows left to right: favourite first, then the folder.
    expect(ya.dx < folder.dx && folder.dx < ar.dx, isTrue);

    final arbuz = v.all.firstWhere((n) => n.title == 'Арбуз');
    final ctx = tester.element(find.byType(Scaffold).first);
    await io(tester, () => deleteItems(ctx, [arbuz.id]));
    await tester.pumpAndSettle();
    expect(find.textContaining('Удалено'), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
    expect(find.textContaining('Удалено'), findsNothing);
  });

  testWidgets('template fields and ratings survive lock/unlock', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final ids = <String>[];
    await io(tester, () async {
      for (final t in ['title', 'character', 'recipe', 'place']) {
        ids.add(
          (await app.vault.createNode(NodeType.note, null, template: t)).id,
        );
      }
    });
    await tester.pumpAndSettle();
    for (final (i, id) in ids.indexed) {
      final ctx = tester.element(find.byType(Scaffold).first);
      unawaited(openNode(ctx, app.vault.get(id)!));
      await pumpIo(tester);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('titleField')), 'Note $i');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await rateNote(tester, 10);
      await tester.pump();
      await goBackFrom(tester);
    }
    await relock(tester, app);
    for (final (i, id) in ids.indexed) {
      final n = app.vault.get(id)!;
      expect(n.title, 'Note $i');
      expect(n.rating, 10, reason: n.template?.id);
    }
    final st = computeStats(app.vault);
    expect(st.ratingSpread[10], 4);
    expect(st.best.length, 4);
  });

  testWidgets('settings: auto-lock shows the new value and is not reverted', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(
      nav.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
    );
    await tester.pumpAndSettle();
    // Found by search, from the first screen.
    await tester.enterText(find.byKey(const Key('settingsSearch')), 'автоблок');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('autoLock')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('lock_300')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('Через 5 мин'), findsOneWidget);
    // Another switch must not bring 1 minute back.
    await tester.enterText(
      find.byKey(const Key('settingsSearch')),
      'режиме просмотра',
    );
    await tester.pumpAndSettle();
    final sw = find.text('Открывать заметки в режиме просмотра');
    await tester.tap(sw);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(app.vault.settings.openInViewMode, isTrue);
    expect(app.vault.settings.autoLockSeconds, 300);
  });

  testWidgets('settings: sections with what is set; search finds a setting '
      'in any section; a section opens its own page', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(
      nav.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
    );
    await tester.pumpAndSettle();
    for (final sec in SettingsSection.values) {
      await tester.scrollUntilVisible(
        find.byKey(Key('section_${sec.name}')),
        200,
        scrollable: find.byType(Scrollable).last,
      );
    }
    // Settings themselves are not on the first screen.
    expect(find.byKey(const Key('autoLock')), findsNothing);
    expect(find.textContaining('Shikimori → Kitsu → AniList'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('settingsSearch')), 'постер');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('posterSourcesTile')), findsOneWidget);
    expect(find.text('Аниме, комиксы, тайтлы'), findsOneWidget);
    expect(find.byKey(const Key('section_look')), findsNothing);
    await tester.enterText(find.byKey(const Key('settingsSearch')), 'щщщ');
    await tester.pumpAndSettle();
    expect(find.text('Ничего не нашлось'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('settingsSearch')), '');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('section_security')),
      -200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.byKey(const Key('section_security')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('autoLock')), findsOneWidget);
    expect(find.text('Сменить мастер-пароль'), findsOneWidget);
    expect(find.byKey(const Key('theme_light')), findsNothing);
    expect(app.vault.settings.autoLockSeconds, isNot(-2));
  });

  testWidgets('settings: poster sources — order by dragging, one off; the '
      'last one on cannot be switched off', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    addTearDown(() => posterSources = PosterSource.values);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => const SettingsScreen(section: SettingsSection.anime),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final tile = find.byKey(const Key('posterSourcesTile'));
    await tester.scrollUntilVisible(
      tile,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(find.text('Shikimori → Kitsu → AniList'), findsOneWidget);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    // AniList to the top.
    final handle = find.descendant(
      of: find.byKey(const Key('poster_anilist')),
      matching: find.byIcon(Icons.drag_handle),
    );
    final g = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 10; i++) {
      await g.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await g.up();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shikimori'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kitsu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TMDB'));
    await tester.pumpAndSettle();
    // AniList is the only one on: its box does nothing.
    await tester.tap(find.text('AniList'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('posterSourcesSave')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final st = app.vault.settings;
    expect(st.posterOrder.first, PosterSource.anilist);
    expect(st.posterSources, [PosterSource.anilist]);
    expect(posterSources, [PosterSource.anilist]);
    expect(find.text('AniList'), findsOneWidget);
  });

  testWidgets('own role is offered again; new anime opens with keyboard', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final ids = <String>[];
    await io(tester, () async {
      for (final t in ['Наруто', 'Саске']) {
        ids.add(
          (await v.createNode(
            NodeType.note,
            null,
            title: t,
            template: 'character',
          )).id,
        );
      }
    });
    await tester.pumpAndSettle();
    Future<void> open(String id) async {
      final ctx = tester.element(find.byType(Scaffold).first);
      unawaited(openNode(ctx, v.get(id)!));
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    await open(ids[0]);
    await tester.tap(find.byKey(const Key('charRole')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('role_own')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Шиноби');
    await tester.tap(find.text('СОХРАНИТЬ').last);
    await tester.pumpAndSettle();
    await goBackFrom(tester);
    expect(v.get(ids[0])!.str('role'), 'Шиноби');

    await open(ids[1]);
    await tester.tap(find.byKey(const Key('charRole')));
    await tester.pumpAndSettle();
    final chip = find.byKey(const Key('role_Шиноби'));
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    await goBackFrom(tester);
    expect(v.get(ids[1])!.str('role'), 'Шиноби');

    // A new note from a template: the title has the keyboard right away.
    await tester.tap(find.byKey(const Key('fab')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('create_title')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('a note and a template note get their own icon and colour', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      await v.createNode(NodeType.note, null, title: 'Простая');
      await v.createNode(
        NodeType.note,
        null,
        title: 'Наруто',
        template: 'title',
      );
    });
    await tester.pumpAndSettle();
    for (final name in ['Простая', 'Наруто']) {
      await tester.longPress(find.text(name));
      await tester.pumpAndSettle();
      await tapInMenu(tester, 'action_icon');
      await tester.pumpAndSettle();
      if (name == 'Простая') {
        await tester.tap(find.byKey(const Key('icon_heart')));
      }
      await tester.tap(find.byKey(const Key('color_2')));
      await tester.tap(find.byKey(const Key('iconOk')));
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }
    final plain = v.all.firstWhere((n) => n.title == 'Простая');
    final anime = v.all.firstWhere((n) => n.title == 'Наруто');
    expect(plain.emblem, 'heart');
    expect(plain.color, isNotNull);
    expect(anime.emblem, isNull);
    expect(anime.color, isNotNull);
    // The colour reaches the drawn sheet even without a picture.
    final sheet = tester.widget<SheetGlyph>(
      find.descendant(
        of: find
            .ancestor(of: find.text('Наруто'), matching: find.byType(InkWell))
            .first,
        matching: find.byType(SheetGlyph),
      ),
    );
    expect(sheet.tint, Color(anime.color!));
  });

  testWidgets('view mode is remembered; an untitled new note with fields '
      'is kept', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final n = await io(
      tester,
      () => v.createNode(NodeType.note, null, title: 'Смотрю'),
    );
    final at = n.updatedAt;
    await tester.pumpAndSettle();
    Future<void> open(Node x) async {
      unawaited(openNode(tester.element(find.byType(Scaffold).first), x));
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    await open(n);
    await tester.tap(find.byKey(const Key('viewToggle')));
    await pumpIo(tester);
    await goBackFrom(tester);
    await open(n);
    expect(
      tester.widget<TextField>(find.byKey(const Key('titleField'))).readOnly,
      isTrue,
    );
    expect(n.updatedAt, at); // looking is not editing
    await goBackFrom(tester);

    // A new anime: only a rating, no title — must not vanish.
    await tester.tap(find.byKey(const Key('fab')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('create_title')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await rateNote(tester, 8);
    await tester.pump();
    await goBackFrom(tester);
    expect(v.all.where((x) => x.rating == 8), hasLength(1));
  });

  testWidgets('account without a title, with two logins, is kept', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    await tester.tap(find.byKey(const Key('fab')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('create_account')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    // No title: only the fields.
    await tester.enterText(
      find.byKey(const Key('acc_url')),
      'https://www.google.com/',
    );
    await tester.enterText(find.byKey(const Key('acc_login')), 'me.personal');
    await tester.enterText(find.byKey(const Key('acc_password')), 'secret1');
    FocusManager.instance.primaryFocus?.unfocus();
    final add = find.byKey(const Key('addSubAccount'));
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('sub_label_0')), 'Рабочий');
    await tester.enterText(find.byKey(const Key('sub_login_0')), 'me.work');
    await tester.enterText(find.byKey(const Key('sub_password_0')), 'secret2');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await goBackFrom(tester);

    await relock(tester, app);

    final acc = app.vault.byType(NodeType.account).single;
    expect(acc.title, isEmpty);
    expect(acc.displayTitle, 'google.com');
    expect(acc.str('password'), 'secret1');
    final subs = acc.subAccounts;
    expect(subs.single.label, 'Рабочий');
    expect(subs.single.login, 'me.work');
    expect(subs.single.password, 'secret2');
    expect(find.text('google.com'), findsOneWidget);
    // The second login is searchable, its password is not.
    expect(app.vault.search('me.work').single.id, acc.id);
    expect(app.vault.search('secret2'), isEmpty);
  });

  testWidgets('side menu: hide, add and reorder items', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(
      nav.push(
        MaterialPageRoute<void>(builder: (_) => const DrawerSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('drawerOn_settings')),
      200,
    );
    // Settings can't be switched off.
    expect(
      tester
          .widget<Switch>(find.byKey(const Key('drawerOn_settings')))
          .onChanged,
      isNull,
    );
    await tester.ensureVisible(find.byKey(const Key('drawerOn_trash')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('drawerOn_trash')));
    await pumpIo(tester);
    final titles = find.byKey(const Key('drawerOn_titles'));
    await tester.scrollUntilVisible(titles, 200);
    await tester.tap(titles);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    var ids = app.vault.settings.drawerItems!;
    // Hidden ones are kept as «-id», so they stay hidden.
    expect(ids, isNot(contains('trash')));
    expect(ids, contains('-trash'));
    expect(ids.where((i) => !i.startsWith('-')).last, 'titles');

    // Drag "Тайтлы" to the top of the list.
    await tester.scrollUntilVisible(
      find.text('Все заметки'),
      -200,
      scrollable: find.byType(Scrollable).last,
    );
    final handle = find.descendant(
      of: find.byKey(const ValueKey('titles')),
      matching: find.byIcon(Icons.drag_handle),
    );
    await tester.scrollUntilVisible(
      handle,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    unawaited(Scrollable.ensureVisible(tester.element(handle), alignment: 0.5));
    await tester.pumpAndSettle();
    final from = tester.getCenter(handle);
    final g = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 100));
    // Up to the top edge, then hold while the list scrolls itself.
    for (var k = 0; k < 40; k++) {
      await g.moveBy(const Offset(0, -60));
      await tester.pump(const Duration(milliseconds: 16));
    }
    for (var k = 0; k < 140; k++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await g.up();
    await pumpIo(tester);
    await tester.pumpAndSettle();
    ids = app.vault.settings.drawerItems!;
    expect(ids.first, 'titles');

    // The menu shows exactly that.
    await goBackFrom(tester);
    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('drawer_titles')), findsOneWidget);
    expect(find.byKey(const Key('drawer_trash')), findsNothing);
    final top = tester.getTopLeft(find.byKey(const Key('drawer_titles'))).dy;
    final all = tester.getTopLeft(find.byKey(const Key('drawer_all'))).dy;
    expect(top < all, isTrue);
  });

  testWidgets('"+" menu: hidden templates go under "Ещё", order is kept', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(
      nav.push(
        MaterialPageRoute<void>(builder: (_) => const CreateSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    // Hide "Учётка", show "Рецепт".
    await tester.tap(find.byKey(const Key('createOn_account')));
    await pumpIo(tester);
    final recipe = find.byKey(const Key('createOn_recipe'));
    await tester.scrollUntilVisible(recipe, 200);
    unawaited(Scrollable.ensureVisible(tester.element(recipe), alignment: 0.5));
    await tester.pumpAndSettle();
    await tester.tap(recipe);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final s = app.vault.settings;
    expect(s.createItems, isNot(contains('account')));
    expect(s.createItems!.last, 'recipe');
    expect(s.createMore, contains('account'));
    await goBackFrom(tester);

    await tester.tap(find.byKey(const Key('fab')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('create_recipe')), findsOneWidget);
    expect(find.byKey(const Key('create_account')), findsNothing);
    expect(find.text('Ещё (${s.createMore!.length})'), findsOneWidget);
    await tester.tap(find.byKey(const Key('createMore')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('create_account')), findsOneWidget);
    // Collapses again.
    await tester.tap(find.byKey(const Key('createMore')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('create_account')), findsNothing);
  });

  testWidgets('light theme and text size apply and survive locking', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => const SettingsScreen(section: SettingsSection.look),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final light = find.byKey(const Key('theme_light'));
    await tester.scrollUntilVisible(light, 200);
    await tester.ensureVisible(light);
    await tester.pumpAndSettle();
    await tester.tap(light);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final big = find.byKey(const Key('textScale_1.3'));
    await tester.scrollUntilVisible(big, 200);
    await tester.ensureVisible(big);
    await tester.pumpAndSettle();
    await tester.tap(big);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(app.vault.settings.theme, ThemeChoice.light);
    expect(app.vault.settings.textScale, 1.3);

    void expectApplied() {
      final ctx = tester.element(find.byType(Scaffold).last);
      expect(NColors.light, isTrue);
      expect(Theme.of(ctx).brightness, Brightness.light);
      expect(Theme.of(ctx).scaffoldBackgroundColor, NColors.background);
      expect(MediaQuery.textScalerOf(ctx).scale(10), closeTo(13, 0.01));
    }

    expectApplied();
    // Also on the lock screen and after unlocking.
    unawaited(app.lock());
    await pumpUntil(tester, find.byKey(const Key('masterPw')));
    expect(
      Theme.of(tester.element(find.byKey(const Key('masterPw')))).brightness,
      Brightness.light,
    );
    await relock(tester, app);
    expectApplied();

    // Back to dark.
    await io(
      tester,
      () => app.updateSettings(
        app.vault.settings.copyWith(theme: ThemeChoice.dark, textScale: 1.0),
      ),
    );
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(NColors.light, isFalse);
    final ctx = tester.element(find.byType(Scaffold).last);
    expect(Theme.of(ctx).brightness, Brightness.dark);
    expect(MediaQuery.textScalerOf(ctx).scale(10), closeTo(10, 0.01));
  });

  testWidgets('move dialog opens in the item\'s folder, path is tappable', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final anime = await io(
      tester,
      () => v.createNode(NodeType.folder, null, title: 'Аниме'),
    );
    final naruto = await io(
      tester,
      () => v.createNode(NodeType.folder, anime.id, title: 'Наруто'),
    );
    await io(
      tester,
      () => v.createNode(NodeType.folder, anime.id, title: 'Реинкарнация'),
    );
    final sylphy = await io(
      tester,
      () => v.createNode(NodeType.note, naruto.id, title: 'Сильфия'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Аниме'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Наруто').last);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Сильфия'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('action_move')));
    await tester.pumpAndSettle();

    // Starts in "Наруто", where the note already is.
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.text('Нет вложенных папок')),
      findsOneWidget,
    );
    expect(find.text('УЖЕ ЗДЕСЬ'), findsOneWidget);
    expect(find.byKey(Key('crumb_${anime.id}')), findsOneWidget);
    // One tap on "Аниме" in the path, then the sibling folder.
    await tester.tap(find.byKey(Key('crumb_${anime.id}')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: dialog, matching: find.text('Реинкарнация')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('folderHere')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(v.get(sylphy.id)!.parentId)!.title, 'Реинкарнация');

    // The root is one tap away too.
    await goBackFrom(tester);
    await tester.tap(find.text('Реинкарнация').first);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Сильфия'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('action_move')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('crumb_root')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('folderHere')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(sylphy.id)!.parentId, isNull);
  });

  testWidgets('drag and drop: into folders, up, merge and link notes', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    Future<Node> make(NodeType t, String? parent, String title) =>
        io(tester, () => v.createNode(t, parent, title: title));
    final anime = await make(NodeType.folder, null, 'Аниме');
    final mushoku = await make(NodeType.folder, anime.id, 'Реинкарнация');
    final rudeus = await make(NodeType.note, anime.id, 'Рудеус');
    final sylphy = await make(NodeType.note, anime.id, 'Сильфия');
    final roxy = await make(NodeType.note, anime.id, 'Рокси');
    final eris = await make(NodeType.note, anime.id, 'Эрис');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Аниме'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    // Path above the grid.
    expect(find.byKey(const Key('path_root')), findsOneWidget);

    Future<void> drag(Finder from, Finder to) async {
      final g = await tester.startGesture(tester.getCenter(from));
      await tester.pump(const Duration(milliseconds: 700));
      final end = tester.getCenter(to);
      final start = tester.getCenter(from);
      for (var k = 1; k <= 10; k++) {
        await g.moveTo(Offset.lerp(start, end, k / 10)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    // A note onto a folder: moved there.
    await drag(find.text('Эрис'), find.text('Реинкарнация'));
    expect(v.get(eris.id)!.parentId, mushoku.id);
    // A note onto "home" in the path: moved to the root.
    await drag(find.text('Рокси'), find.byKey(const Key('path_root')));
    expect(v.get(roxy.id)!.parentId, isNull);

    // A note onto a note: link them.
    await drag(find.text('Рудеус'), find.text('Сильфия'));
    expect(find.textContaining('Сложить вместе'), findsOneWidget);
    await tester.tap(find.byKey(const Key('action_link')));
    await tester.pumpAndSettle();
    expect(find.text('Кем «Рудеус» приходится «Сильфия»?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('relType_spouse')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final rel = v.relationsOf(v.get(sylphy.id)!).single;
    expect(rel.other.id, rudeus.id);
    expect(rel.kind.id, 'spouse');
    // Seen from Рудеус too.
    expect(v.relationsOf(v.get(rudeus.id)!).single.other.id, sylphy.id);

    // ...or put them together into a new folder.
    await drag(find.text('Рудеус'), find.text('Сильфия'));
    await tester.tap(find.byKey(const Key('action_folder')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('folderName')), 'Семья');
    await tester.tap(find.text('СОХРАНИТЬ'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final family = v.get(v.get(rudeus.id)!.parentId)!;
    expect(family.title, 'Семья');
    expect(family.parentId, anime.id);
    expect(v.get(sylphy.id)!.parentId, family.id);

    // Holding without moving still opens the menu.
    await tester.longPress(find.text('Семья'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('action_move')), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // Inside "Семья": drag onto "Аниме" in the path moves one level up,
    // the path leads back to "Аниме".
    await tester.tap(find.text('Семья'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await drag(find.text('Сильфия'), find.byKey(Key('path_${anime.id}')));
    expect(v.get(sylphy.id)!.parentId, anime.id);
    await tester.tap(find.byKey(Key('path_${anime.id}')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('Сильфия'), findsOneWidget);
    expect(find.text('Рудеус'), findsNothing);
  });

  testWidgets('move dialog: search folders and create one on the spot', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final a = await io(
      tester,
      () => v.createNode(NodeType.folder, null, title: 'Аниме'),
    );
    final deep = await io(
      tester,
      () => v.createNode(NodeType.folder, a.id, title: 'Реинкарнация'),
    );
    final n = await io(
      tester,
      () => v.createNode(NodeType.note, null, title: 'Сильфия'),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Сильфия'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('action_move')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('folderSearch')), 'реинк');
    await tester.pumpAndSettle();
    expect(find.text('Аниме'), findsWidgets); // shown as its path
    await tester.tap(find.byKey(Key('pick_${deep.id}')));
    await tester.pumpAndSettle();
    // New folder inside "Реинкарнация", and the note goes there.
    await tester.tap(find.byKey(const Key('newFolderHere')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('folderName')), 'Героини');
    await tester.tap(find.text('СОХРАНИТЬ'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('folderHere')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final parent = v.get(v.get(n.id)!.parentId)!;
    expect(parent.title, 'Героини');
    expect(parent.parentId, deep.id);
  });

  testWidgets('photo gallery on characters and people', (tester) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final dir = services.root.path;
    for (final (i, c) in [0xE57373, 0x64B5F6, 0x81C784, 0xFFD54F].indexed) {
      services.images.add(
        await io(tester, () => writeImage('$dir/p$i.bmp', c)),
      );
    }
    final hero = await io(
      tester,
      () => v.createNode(
        NodeType.note,
        null,
        title: 'Сильфия',
        template: 'character',
      ),
    );
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), hero));
    await pumpIo(tester);
    await tester.pumpAndSettle();

    Future<void> pick(Key button, Key appears) async {
      await tester.ensureVisible(find.byKey(button));
      // Clear of the bottom bar.
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -150));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(button));
      // Photos are compressed first; slow machines show a spinner longer.
      await pumpUntil(tester, find.byKey(appears));
      for (
        var i = 0;
        i < 100 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
        i++
      ) {
        await pumpIo(tester, rounds: 10);
      }
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    // Two at once from the gallery, then one more (tab "Фото").
    await charTab(tester, 'photos');
    services.pickMany = 2;
    await pick(const Key('galleryAdd'), const Key('galleryThumb_1'));
    expect(find.byKey(const Key('galleryThumb_1')), findsOneWidget);
    services.pickMany = 1;
    await pick(const Key('galleryMore'), const Key('galleryThumb_2'));
    var ids = v.get(hero.id)!.gallery;
    expect(ids, hasLength(3));
    expect(v.get(hero.id)!.data['photoId'], ids.first);

    // The third becomes the main photo (and the note's icon).
    await tester.longPress(find.byKey(const Key('galleryThumb_2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('photoMain')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final third = ids[2];
    ids = v.get(hero.id)!.gallery;
    expect(ids.first, third);
    expect(v.get(hero.id)!.data['photoId'], third);

    // A tap opens them full screen, swipeable.
    await tester.tap(find.byKey(const Key('galleryThumb_1')));
    await tester.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);
    await goBackFrom(tester);

    // Deleting one keeps the rest.
    await tester.longPress(find.byKey(const Key('galleryThumb_0')));
    await tester.pumpAndSettle();
    // Straight to the media trash, with «ОТМЕНИТЬ» on the toast.
    await tester.tap(find.byKey(const Key('photoDelete')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(hero.id)!.gallery, hasLength(2));
    expect(v.get(hero.id)!.attachments, hasLength(2));
    expect(v.get(hero.id)!.data['photoId'], v.get(hero.id)!.gallery.first);

    // Facts about the note, with its size on the phone.
    await tester.tap(find.byKey(const Key('editorMenu')));
    await tester.pumpAndSettle();
    await tapInMenu(tester, 'menu_info');
    await pumpUntil(tester, find.byKey(const Key('noteInfo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('noteInfo')), findsOneWidget);
    expect(find.text('Персонаж'), findsWidgets);
    expect(find.text('фото 2'), findsOneWidget);
    expect(find.byKey(const Key('infoTotal')), findsOneWidget);
    await tester.tap(find.text('ЗАКРЫТЬ'));
    await tester.pumpAndSettle();
    await goBackFrom(tester);

    // Survives locking.
    await relock(tester, app);
    expect(app.vault.get(hero.id)!.gallery, hasLength(2));

    // A person: the avatar adds the first photo, the strip more.
    final p = await io(
      tester,
      () => app.vault.createNode(NodeType.person, null, title: 'Рудеус'),
    );
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), p));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('personAvatar')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('addPhone')));
    await tester.pumpAndSettle();
    await waitAdded(tester);
    expect(app.vault.get(p.id)!.gallery, hasLength(1));
    // Now a tap on the avatar shows the photo.
    await tester.tap(find.byKey(const Key('personAvatar')));
    await tester.pumpAndSettle();
    expect(find.text('1 / 1'), findsOneWidget);
  });

  testWidgets('side menu opens with a swipe, also inside folders', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    await io(
      tester,
      () => app.vault.createNode(NodeType.folder, null, title: 'Аниме'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Аниме'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('drawer_all')), findsNothing);
    await tester.dragFrom(const Offset(60, 500), const Offset(300, 0));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('drawer_all')), findsOneWidget);
    // Back still goes up a level.
    await tester.tapAt(const Offset(380, 400));
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsOneWidget);
  });

  testWidgets('ratings by criteria, own criteria are remembered', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    Future<Node> hero(String t) => io(
      tester,
      () => v.createNode(NodeType.note, null, title: t, template: 'character'),
    );
    final a = await hero('Сильфия');
    final b = await hero('Рокси');
    await tester.pumpAndSettle();

    Future<void> open(Node n) async {
      unawaited(openNode(tester.element(find.byType(Scaffold).first), n));
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    Future<void> tapKey(Key k) async {
      await tester.ensureVisible(find.byKey(k));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(k));
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    await open(a);
    await tapKey(const Key('criteriaToggle'));
    await tapKey(const Key('crit_Внешность_9'));
    await tapKey(const Key('crit_Характер_10'));
    await tapKey(const Key('criteriaAdd'));
    await tester.enterText(find.byType(TextField).last, 'Озвучка');
    await tester.tap(find.text('СОХРАНИТЬ'));
    await tester.pumpAndSettle();
    await tapKey(const Key('crit_Озвучка_8'));
    expect(v.get(a.id)!.criteria, {
      'Внешность': 9,
      'Характер': 10,
      'Озвучка': 8,
    });
    expect(find.textContaining('среднее 9,0'), findsOneWidget);
    await goBackFrom(tester);

    // Another character: the own criterion is offered, "Харизма" removed here.
    await open(b);
    await tapKey(const Key('criteriaToggle'));
    expect(find.byKey(const Key('crit_Озвучка_1')), findsOneWidget);
    await tester.ensureVisible(find.text('Харизма'));
    await tester.longPress(find.text('Харизма'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('УБРАТЬ'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('crit_Сила_1')), findsNothing);
    await goBackFrom(tester);

    await relock(tester, app);
    expect(app.vault.get(a.id)!.criteria['Озвучка'], 8);
    expect(app.vault.get(b.id)!.criteriaOff, {'Харизма'});
    // The first one still has "Харизма".
    expect(
      criteriaFor(app.vault.get(a.id)!, app.vault.all, app.vault.settings),
      containsAll(['Харизма', 'Озвучка']),
    );
  });

  testWidgets('titles in groups: a character picks its title by group', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final anime = await io(
      tester,
      () => v.createNode(NodeType.folder, null, title: 'Аниме'),
    );
    Future<Node> title(String t, String? group, {String? parent}) =>
        io(tester, () async {
          final n = await v.createNode(
            NodeType.note,
            parent,
            title: t,
            template: 'title',
          );
          if (group != null) n.data['franchise'] = group;
          await v.save(n);
          return n;
        });
    await title('Naruto', 'Наруто');
    final boruto = await title('Boruto', 'Наруто');
    await title('Mushoku Tensei', 'Реинкарнация', parent: anime.id);
    await title('Ведьмак 3', null);
    final ch = await io(
      tester,
      () => v.createNode(
        NodeType.note,
        anime.id,
        title: 'Химавари',
        template: 'character',
      ),
    );
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), ch));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pick_sourceId')));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    // Sections: next to the note, then groups, then the rest.
    expect(
      find.descendant(of: dialog, matching: find.text('Рядом (1)')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('Наруто (2)')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('Без группы (1)')),
      findsOneWidget,
    );
    // One group only.
    await tester.tap(find.byKey(const Key('titleGroup_Наруто')));
    await tester.pumpAndSettle();
    expect(find.text('Ведьмак 3'), findsNothing);
    await tester.tap(find.byKey(Key('titlePick_${boruto.id}')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(ch.id)!.data['sourceId'], boruto.id);
  });

  testWidgets('graph filter: only one title, kept after re-entering', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    Future<Node> make(String t, String tpl, [Map<String, dynamic>? d]) async {
      final n = (await tester.runAsync(
        () => v.createNode(NodeType.note, null, title: t, template: tpl),
      ))!;
      if (d != null) {
        n.data.addAll(d);
        await tester.runAsync(() => v.save(n));
      }
      return n;
    }

    final naruto = await make('Наруто', 'title', {'kind': 'Аниме'});
    final berserk = await make('Берсерк', 'title', {'kind': 'Манга'});
    await make('Итачи', 'character', {'sourceId': naruto.id});
    await make('Саске', 'character', {'sourceId': naruto.id});
    await make('Гатс', 'character', {'sourceId': berserk.id});
    await tester.pumpAndSettle();

    Future<void> open() async {
      final nav = Navigator.of(tester.element(find.byType(Scaffold).first));
      unawaited(
        nav.push(MaterialPageRoute<void>(builder: (_) => const GraphScreen())),
      );
      await tester.pumpAndSettle();
    }

    await open();
    expect(find.byKey(const Key('gnode_Гатс')), findsOneWidget);
    await tester.tap(find.byKey(const Key('graphFilter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('gRoot_${naruto.id}')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('gOk')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('gnode_Гатс')), findsNothing);
    expect(find.byKey(const Key('gnode_Итачи')), findsOneWidget);
    expect(app.settings.graph.roots, {naruto.id});

    await goBackFrom(tester);
    await open();
    expect(find.byKey(const Key('gnode_Гатс')), findsNothing);
    expect(find.byKey(const Key('gnode_Саске')), findsOneWidget);

    // Hide characters: only titles are left, too few → hint.
    await tester.tap(find.byKey(const Key('graphFilter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gKind_character')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('gOk')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('По фильтру ничего'), findsOneWidget);

    await tester.tap(find.byKey(const Key('graphFilter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gReset')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('gOk')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('gnode_Гатс')), findsOneWidget);
    expect(app.settings.graph.active, isFalse);
  });

  testWidgets('tier list by mark and thresholds; folder by criteria', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    Future<Node> make(String t, String tpl, Map<String, dynamic> d) async {
      final n = (await tester.runAsync(
        () => v.createNode(NodeType.note, null, title: t, template: tpl),
      ))!;
      n.data.addAll(d);
      await tester.runAsync(() => v.save(n));
      return n;
    }

    final hinata = await make('Хината', 'character', {
      'traits': ['Вайфу'],
      'rating': 10,
      'ratings': {'Лицо': 9, 'Характер': 8, 'Фигура': 8, 'Стиль': 9},
    });
    final eris = await make('Эрис', 'character', {
      'traits': ['Вайфу'],
      'rating': 7,
      'ratings': {'Лицо': 10, 'Характер': 10, 'Фигура': 10, 'Стиль': 10},
    });
    final tier = await make('Лучшие вайфу', 'tier', {});
    await tester.pumpAndSettle();

    // Folder: rating badge, personal → criteria.
    await tester.tap(find.byKey(const Key('sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sort_rating')));
    await pumpIo(tester);
    await tester.ensureVisible(find.byKey(const Key('score_criteria')));
    await tester.tap(find.byKey(const Key('score_criteria')));
    await pumpIo(tester);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(v.sortFor(null).score, ScoreKind.criteria);
    expect(
      find.descendant(
        of: find.byKey(Key('tileScore_${eris.id}')),
        matching: find.text('10'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(Key('tileScore_${hinata.id}')),
        matching: find.text('8,5'),
      ),
      findsOneWidget,
    );
    // Best by criteria first.
    final e = tester.getTopLeft(find.text('Эрис'));
    final h = tester.getTopLeft(find.text('Хината'));
    expect(e.dx < h.dx || e.dy < h.dy, isTrue);

    unawaited(openNode(tester.element(find.byType(Scaffold).first), tier));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('tierAuto')));
    await tester.tap(find.byKey(const Key('tierAuto')));
    await tester.pumpAndSettle();
    // Folder and kind come first in the dialog now: scroll to the marks.
    await tester.ensureVisible(find.byKey(const Key('tierMark_Вайфу')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tierMark_Вайфу')));
    await tester.pump();
    expect(find.byKey(const Key('tierType_Уютная')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('tierMinUsual')));
    await tester.tap(find.byKey(const Key('tierMinUsual')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tierAutoOk')));
    await pumpIo(tester);
    await tester.pumpAndSettle();

    String? where(Node n) {
      final t = v.get(tier.id)!;
      for (final r in tierRows(t)) {
        if (r.items.any((x) => x.targetId == n.id)) return r.name;
      }
      return null;
    }

    expect(where(hinata), 'S+'); // personal 10
    expect(where(eris), 'B'); // personal 7
    expect(find.byKey(const Key('tierMinLabel_S')), findsOneWidget);
    expect(find.textContaining('Авто: все с меткой «Вайфу»'), findsOneWidget);

    // Moved by hand → pinned 📌, stays put after a change of rating.
    await tester.ensureVisible(find.byKey(const Key('tierItem_Эрис')));
    await tester.tap(find.byKey(const Key('tierItem_Эрис')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('moveTo_S')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(where(eris), 'S');
    expect(
      tierRows(v.get(tier.id)!)
          .expand((r) => r.items)
          .firstWhere((x) => x.targetId == eris.id)
          .pinned,
      isTrue,
    );
    await tester.ensureVisible(find.byKey(const Key('tierItem_Эрис')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tierItem_Эрис')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('tierUnpin')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tierUnpin')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(where(eris), 'B');
  });

  testWidgets('criteria sets are edited in settings', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(
      nav.push(
        MaterialPageRoute<void>(builder: (_) => const CriteriaSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('critEdit_waifu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('critItemDel_Голос')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('critItemAdd')));
    await tester.tap(find.byKey(const Key('critItemAdd')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Улыбка');
    await tester.tap(find.text('СОХРАНИТЬ'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final items = app.vault.settings.criteriaSets['waifu']!;
    expect(items, isNot(contains('Голос')));
    expect(items.last, 'Улыбка');
    await tester.tap(find.byKey(const Key('critSetReset')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(app.vault.settings.criteriaSets, isEmpty);
    expect(find.byKey(const Key('critItem_Голос')), findsOneWidget);
  });
}

Future<void> goBackFrom(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await pumpIo(tester);
  await tester.pumpAndSettle();
}
