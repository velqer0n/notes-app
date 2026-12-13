import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/title_parts.dart';

import 'fakes.dart';

void main() {
  traditionTests();
  airingTests();
  testWidgets('home: continue watching strip, +1', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Блич',
        template: 'title',
      );
      applyParts(t, [TitlePart(count: 12)]);
      t.data['status'] = 'В процессе';
      await v.save(t);
      final other = await v.createNode(
        NodeType.note,
        null,
        title: 'Наруто',
        template: 'title',
      );
      other.data['status'] = 'Хочу';
      await v.save(other);
      final game = await v.createNode(
        NodeType.note,
        null,
        title: 'Day R',
        template: 'title',
      );
      game.data['kind'] = 'Игра';
      game.data['status'] = 'В процессе';
      await v.save(game);
      final gone = await v.createNode(
        NodeType.note,
        null,
        title: 'Удалённый',
        template: 'title',
      );
      gone.data['status'] = 'В процессе';
      await v.save(gone);
      await v.trash(gone.id);
      return t;
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('continueStrip')), findsOneWidget);
    expect(find.byKey(Key('continue_${t.id}')), findsOneWidget);
    expect(find.text('ПРОДОЛЖИТЬ СМОТРЕТЬ'), findsOneWidget);
    expect(find.text('Day R'), findsOneWidget, reason: 'only its tile');
    expect(find.text('Удалённый'), findsNothing);

    await tester.tap(find.byKey(Key('continuePlus_${t.id}')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(watchedTotal(v.get(t.id)!), 1);
    expect(v.get(t.id)!.diary, isNotEmpty);
  });
}

void traditionTests() {
  testWidgets('tradition: yearly rewatch shows on home', (tester) async {
    episodeClock = () => DateTime(2026, 12, 13);
    addTearDown(() => episodeClock = DateTime.now);
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Кагуя',
        template: 'title',
      );
      applyParts(t, [TitlePart(count: 3)]);
      markWatched(t, 1, 3, day: '2025-12-20');
      t.data['tradition'] = 12;
      await v.save(t);
      return t;
    });
    await tester.pumpAndSettle();
    expect(traditionDue(t, DateTime(2026, 11, 1)), isFalse);
    expect(find.text('Традиция · пора пересмотреть'), findsOneWidget);
    await tester.tap(find.byKey(Key('tradStart_${t.id}')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final n = v.get(t.id)!;
    expect(n.str('status'), 'В процессе');
    expect(n.pastViews, hasLength(1));
    expect(watchedTotal(n), 0);
    expect(find.text('Традиция · пора пересмотреть'), findsNothing);
  });
}

void airingTests() {
  test('airing: weekly next date, caught up stays in progress', () {
    final n = Node(id: 'x', type: NodeType.note, parentId: null, title: 'О');
    n.data['template'] = 'title';
    applyParts(n, [TitlePart(count: 2)]);
    setAiring(n, DateTime(2026, 12, 5, 18));
    final now = DateTime(2026, 12, 13, 10);
    final at = nextAiring(n, now)!;
    expect(at, DateTime(2026, 12, 19, 18));
    expect(airingLabel(at, now), 'сб, 19.12');
    expect(airingLabel(DateTime(2026, 12, 13, 18), now), 'сегодня в 18:00');
    markWatched(n, 1, 2, day: '2026-12-12');
    expect(n.str('status'), 'В процессе');
    addAiredEpisode(n);
    expect(progressOf(n).total, 3);
    expect(n.titleParts.single.count, 3);
  });

  test('shikimori: next episode time of an ongoing', () {
    final d = ShikiDetails.fromJson({
      'id': 5,
      'name': 'X',
      'status': 'ongoing',
      'next_episode_at': '2026-12-19T15:00:00.000+03:00',
    })!;
    expect(d.item.ongoing, isTrue);
    expect(d.nextEpisodeAt!.toUtc(), DateTime.utc(2026, 12, 19, 12));
  });
}
