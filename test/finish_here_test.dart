import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/profile.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/data/year_summary.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/screens/editor_screen.dart';

import 'fakes.dart';

Finder get _list => find
    .descendant(
      of: find.byType(EditorScreen),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    )
    .first;

Future<void> _go(WidgetTester tester, String key) async {
  final f = find.byKey(Key(key));
  if (f.evaluate().isEmpty) {
    await tester.scrollUntilVisible(f, 200, scrollable: _list);
  }
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

void main() {
  test('finish here: the rest becomes «не смотрю», and back again', () {
    final t = Node(id: 't', type: NodeType.note, title: 'SAO')
      ..data.addAll({'template': 'title', 'kind': 'Аниме'});
    applyParts(t, [
      TitlePart(kind: 'Сезон', count: 2),
      TitlePart(kind: 'Сезон', count: 2),
      TitlePart(kind: 'Сезон', count: 2),
      TitlePart(kind: 'OVA / спешл', count: 1),
    ]);
    markWatched(t, 1, 3, day: '2025-01-01');
    refreshDone(t);
    expect(
      partsToStop(t),
      isEmpty,
      reason: 'mid-season: «Хватит» waits for the end of the part',
    );
    markWatched(t, 4, 4, day: '2025-01-02');
    refreshDone(t);
    expect(t.str('status'), isNot('Завершено'));
    expect(partsToStop(t).length, 1, reason: 'the OVA is no main story');

    finishHere(t);
    expect(t.str('status'), 'Завершено');
    expect(t.titleParts.where((p) => p.skip).length, 1);
    expect(watchedTotal(t), 4, reason: 'what was watched stays');
    expect(partsToStop(t), isEmpty);

    unfinish(t);
    expect(t.data.containsKey('stoppedAt'), isFalse);
    expect(t.titleParts.where((p) => p.skip), isEmpty);
    expect(t.str('status'), 'В процессе');
  });

  testWidgets(
    '«Хватит — закончить здесь» on the card, then «Смотреть дальше»',
    (tester) async {
      final (app, _) = await startApp(tester);
      await setupVault(tester);
      final v = app.vault;
      final t = await io(tester, () async {
        final t = await v.createNode(
          NodeType.note,
          null,
          title: 'SAO',
          template: 'title',
        );
        applyParts(t, [TitlePart(count: 2), TitlePart(count: 2)]);
        markWatched(t, 1, 2, day: '2025-01-01');
        await v.save(t);
        return t;
      });
      await tester.pumpAndSettle();
      unawaited(openNode(tester.element(find.byType(Scaffold).last), t));
      for (var i = 0; i < 6; i++) {
        await pumpIo(tester);
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();

      await _go(tester, 'finishHere');
      expect(find.text('Закончить здесь?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('finishHereOk')));
      await pumpIo(tester);
      await tester.pumpAndSettle();
      expect(v.get(t.id)!.str('status'), 'Завершено');
      expect(find.byKey(const Key('stoppedLine')), findsOneWidget);
      expect(find.byKey(const Key('finishHere')), findsNothing);

      await _go(tester, 'stoppedUndo');
      expect(v.get(t.id)!.data.containsKey('stoppedAt'), isFalse);
      expect(find.byKey(const Key('finishHere')), findsOneWidget);
    },
  );

  test('other names: «А / Б» splits; old age goes to «Анкета»', () {
    expect(splitTitleNames('Kaguya-sama / Госпожа Кагуя'), [
      'Kaguya-sama',
      'Госпожа Кагуя',
    ]);
    expect(splitTitleNames('Fate/Zero'), isNull);
    expect(splitTitleNames('Re:Zero'), isNull);

    final c = Node(id: 'c', type: NodeType.note, title: 'Кагуя')
      ..data.addAll({'template': 'character', 'age': '17'});
    expect(migrateLegacy(c), isTrue);
    expect(c.data.containsKey('age'), isFalse);
    expect(c.profileValue('Возраст'), '17');
    expect([for (final f in c.template!.fields) f.key], isNot(contains('age')));
  });

  test('a season rewatched on its own counts in «Итоги»', () {
    final t = Node(id: 't', type: NodeType.note, title: 'Кагуя')
      ..data.addAll({'template': 'title', 'kind': 'Аниме'});
    applyParts(t, [
      TitlePart(count: 2, rewatches: ['2026-03-01']),
      TitlePart(count: 2),
    ]);
    expect(yearSummary([t], 2026).rewatched, [t]);
    expect(yearSummary([t], 2025).rewatched, isEmpty);
  });

  testWidgets('a one-episode OVA: its tick comes off with one tap', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'SAO',
        template: 'title',
      );
      t.data['kind'] = 'Аниме';
      applyParts(t, [
        TitlePart(kind: 'Сезон', count: 3),
        TitlePart(kind: 'OVA / спешл', count: 1),
        TitlePart(kind: 'Сезон', count: 3),
      ]);
      // Watched «up to 7» from before: the OVA came along with it.
      t.data['progress'] = 7;
      t.data['status'] = 'Завершено';
      await v.save(t);
      return t;
    });
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).last), t));
    for (var i = 0; i < 6; i++) {
      await pumpIo(tester);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    await _go(tester, 'seasonCheck_1');
    final n = v.get(t.id)!;
    expect(isWatched(n, 4), isFalse);
    expect(watchedIn(n, 5, 7), 3);
    expect(n.str('status'), 'Завершено', reason: 'only an extra is left');
  });
}
