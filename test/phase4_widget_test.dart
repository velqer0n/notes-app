import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/widgets/universe_hub.dart';

import 'fakes.dart';

Future<Node> _make(
  WidgetTester tester,
  Vault v,
  String title, {
  String? template,
  String? parent,
  Map<String, dynamic> data = const {},
}) async {
  final n = (await tester.runAsync(
    () => v.createNode(NodeType.note, parent, title: title, template: template),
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

Future<void> _show(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 200, scrollable: _vertical());
  await tester.pumpAndSettle();
  unawaited(Scrollable.ensureVisible(tester.element(f), alignment: 0.4));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('episode grid: rate, watch up to, fillers, diary', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = await _make(
      tester,
      v,
      'Сериал',
      template: 'title',
      data: {'kind': 'Аниме', 'count': 24},
    );
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), t));
    await _settle(tester);
    // A tap marks one episode watched; skipping asks about the gap.
    await _show(tester, find.byKey(const Key('ep_3')));
    await tester.tap(find.byKey(const Key('ep_3')));
    await _settle(tester);
    expect(progressOf(t).done, 0);
    expect(isWatched(t, 3), isTrue);
    expect(find.textContaining('пропущенные (1–2)'), findsOneWidget);
    await tester.tap(find.text('ДА'));
    await _settle(tester);
    expect(progressOf(t).done, 3);
    expect(t.diary.single.to, 3);
    expect(t.str('status'), 'В процессе');
    // A tap on a watched one opens its card; «Не смотрел» there unwatches
    // the 2nd and keeps the 3rd; watching it again closes the gap.
    await tester.tap(find.byKey(const Key('ep_2')));
    await tester.pumpAndSettle();
    expect(isWatched(t, 2), isTrue);
    await tester.tap(find.byKey(const Key('epWatchTo')));
    await _settle(tester);
    expect(find.textContaining('не просмотрено'), findsOneWidget);
    expect(progressOf(t).done, 1);
    expect(isWatched(t, 3), isTrue);
    expect(isWatched(t, 2), isFalse);
    expect(find.text('Серия 2'), findsOneWidget); // "Смотрю дальше"
    await tester.tap(find.byKey(const Key('ep_2')));
    await _settle(tester);
    expect(progressOf(t).done, 3);
    expect(t.episode(3).seen, isFalse);

    // A long press opens the episode's card.
    await _show(tester, find.byKey(const Key('ep_3')));
    await tester.longPress(find.byKey(const Key('ep_3')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('epRate_9')));
    await tester.pump();
    expect(find.text('Великолепно'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('epNote')), 'лучший бой');
    await tester.tap(find.byKey(const Key('epSave')));
    await _settle(tester);
    expect(progressOf(t).done, 3);
    expect(t.episode(3).rating, 9);
    expect(t.episode(3).note, 'лучший бой');
    expect(find.byKey(const Key('episodeAvg')), findsOneWidget);
    expect(find.textContaining('Дневник'), findsOneWidget);

    // +1 at the top.
    await tester.drag(_vertical(), const Offset(0, 3000));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('continuePlus')));
    await _settle(tester);
    expect(progressOf(t).done, 4);

    // The whole block at once.
    await _show(tester, find.byKey(const Key('seasonAll_0')));
    await tester.tap(find.byKey(const Key('seasonAll_0')));
    await tester.pumpAndSettle();
    // Many at once: when was it watched?
    await tester.tap(find.byKey(const Key('watchToday')));
    await _settle(tester);
    expect(progressOf(t).done, 24);
    expect(t.str('status'), 'Завершено');

    await _show(tester, find.byKey(const Key('markFillers')));
    await tester.tap(find.byKey(const Key('markFillers')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('fillerFrom')), '10');
    await tester.enterText(find.byKey(const Key('fillerTo')), '12');
    await tester.tap(find.byKey(const Key('fillerOn')));
    await _settle(tester);
    expect(episodeStats(t).fillers, 3);
  });

  testWidgets('forms, aliases in search, bestiary', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final folder = (await tester.runAsync(
      () => v.createNode(NodeType.folder, null, title: 'Мир'),
    ))!;
    folder.data['universe'] = true;
    await tester.runAsync(() => v.save(folder));
    final c = await _make(
      tester,
      v,
      'Герой',
      template: 'character',
      parent: folder.id,
      data: {
        'aliases': ['Белый клинок'],
      },
    );
    final beast = await _make(
      tester,
      v,
      'Волк',
      template: 'creature',
      parent: folder.id,
      data: {'kind': 'Зверь', 'danger': 'Средняя'},
    );
    final sword = await _make(
      tester,
      v,
      'Меч',
      template: 'item',
      parent: folder.id,
      data: {'kind': 'Оружие'},
    );
    await tester.runAsync(() => v.addRelation(c, 'owns', sword));
    await tester.pumpAndSettle();
    expect(v.search('белый клинок').map((n) => n.id), contains(c.id));

    unawaited(openNode(tester.element(find.byType(Scaffold).first), c));
    await _settle(tester);
    await _show(tester, find.byKey(const Key('addForm')));
    await tester.tap(find.byKey(const Key('addForm')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('formName')), 'Пробуждение');
    await tester.drag(find.byKey(const Key('formLevel')), const Offset(500, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('formSave')));
    await _settle(tester);
    expect(c.forms.single.name, 'Пробуждение');
    expect(c.forms.single.level, 10);
    expect(find.byKey(const Key('form_0')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await _settle(tester);

    unawaited(
      showBestiary(tester.element(find.byType(Scaffold).first), [beast, sword]),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(Key('best_${beast.id}')), findsOneWidget);
    expect(find.text('Предметы · Оружие (1)'), findsOneWidget);
    expect(find.textContaining('Герой'), findsOneWidget);
  });
}
