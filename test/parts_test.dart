import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/export_text.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  test(
    'parts: ranges, progress, scores, and marks follow their part',
    () async {
      final (_, v) = await newVault();
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Госпожа Кагуя',
        template: 'title',
      );
      t.data['kind'] = 'Аниме';
      final s1 = TitlePart(count: 12, year: '2019', rating: 8);
      final s2 = TitlePart(count: 12, year: '2020');
      final film = TitlePart(kind: 'Фильм', count: 4, rating: 10);
      applyParts(t, [s1, s2, film]);
      expect(progressOf(t).total, 28);
      expect(t.partRanges.map((r) => (r.from, r.to)), [
        (1, 12),
        (13, 24),
        (25, 28),
      ]);
      expect(partLabel(t, s2), '2 сезон');
      expect(partLabel(t, film), 'Фильм');
      expect(partOf(t, 14)!.$2, 2);
      expect(t.hasEpisodes, isTrue);

      // Episode 2 of season 2 rated 6; watched up to its 3rd episode.
      t.setEpisode(14, EpisodeMark(rating: 6, emotions: ['😂']));
      t.setEpisode(16, EpisodeMark(rating: 9));
      advanceProgress(t, 15);
      expect(partsOf(t), (done: 1, total: 3));
      final r2 = t.partRanges[1];
      expect(partProgress(t, r2), (done: 3, total: 12));
      expect(partEpisodeAvg(t, r2), 7.5);
      expect(partScore(t, r2), 7.5);
      expect(partsAverage(t), closeTo((8 + 7.5 + 10) / 3, 0.001));
      expect(partSpan(t, 13, 15), '2 сезон, 1–3');
      expect(partSpan(t, 12, 13), '1 сезон, 12 · 2 сезон, 1');
      expect(partSpan(t, 13, 28), '2 сезон, 1–12 · Фильм, 1–4');

      // Season 1 removed: season 2's marks and position move down with it.
      applyParts(t, [s2, film]);
      expect(progressOf(t).total, 16);
      expect(t.episode(2).rating, 6);
      expect(t.episode(2).emotions, ['😂']);
      expect(t.episode(4).rating, 9);
      expect(progressOf(t).done, 3);
      // Film moved first: season 2 now starts at 5.
      applyParts(t, [film, s2]);
      expect(t.episode(6).rating, 6);
      // The film moved before them is not watched by that.
      expect(watchedIn(t, 1, 4), 0);
      expect(watchedIn(t, 5, 7), 3);
      markWatched(t, 1, 4);

      final txt = exportText(t, vault: v);
      expect(txt, contains('Части: 1 из 2'));
      expect(txt, contains('• 1 сезон · 2020 · 3/12 · оценка 7,5'));
      expect(emotionCounts(t), [('😂', 1)]);
    },
  );

  testWidgets('parts made in a title; an episode card with feelings', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = (await tester.runAsync(() async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Кагуя',
        template: 'title',
      );
      t.data['kind'] = 'Аниме';
      await v.save(t);
      return t;
    }))!;
    final chika = (await tester.runAsync(
      () => v.createNode(
        NodeType.note,
        null,
        title: 'Тика',
        template: 'character',
      ),
    ))!;
    await tester.pumpAndSettle();
    await tester.tap(find.text('Кагуя'));
    await pumpIo(tester);
    await tester.pumpAndSettle();

    Future<void> addPart(String kind, String count, {String? name}) async {
      await tester.scrollUntilVisible(
        find.byKey(const Key('addPart')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('addPart')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('partKind_$kind')));
      await tester.pump();
      if (name != null) {
        await tester.enterText(find.byKey(const Key('partName')), name);
      }
      await tester.enterText(find.byKey(const Key('partCount')), count);
      await tester.tap(find.byKey(const Key('partSave')));
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    await addPart('Сезон', '12');
    await addPart('Сезон', '13', name: 'Ultra Romantic');
    await addPart('Эпилог', '2');
    expect(v.get(t.id)!.titleParts, hasLength(3));
    expect(progressOf(v.get(t.id)!).total, 27);
    expect(find.text('Ultra Romantic'), findsWidgets);

    // Season 2's block, its first episode.
    await tester.scrollUntilVisible(
      find.text('Ultra Romantic').last,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('seasonOpen_1')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('ep_13')));
    await tester.longPress(find.byKey(const Key('ep_13')));
    await tester.pumpAndSettle();
    expect(find.text('Ultra Romantic · серия 1'), findsOneWidget);
    await tester.tap(find.byKey(const Key('epRate_9')));
    await tester.tap(find.byKey(const Key('epEmotion_😭')));
    await tester.tap(find.byKey(const Key('epMore')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('epEvents')), 'Признание');
    await tester.enterText(find.byKey(const Key('epQuote')), '«О, как мило»');
    await tester.ensureVisible(find.byKey(const Key('epAddPerson')));
    await tester.tap(find.byKey(const Key('epAddPerson')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('pickItem_${chika.id}')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('pickManyOk')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('epPerson_Тика')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('epSave')));
    await tester.tap(find.byKey(const Key('epSave')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final m = v.get(t.id)!.episode(13);
    expect(m.rating, 9);
    expect(m.emotions, ['😭']);
    expect(m.events, 'Признание');
    expect(m.quote, '«О, как мило»');
    expect(m.people, [chika.id]);
    expect(find.byKey(const Key('episodeEmotions')), findsOneWidget);
    expect(episodesWith(v.allNotes(), chika.id).single.$2, [13]);
    // Season 2 scores 9 from its episode.
    expect(partScore(v.get(t.id)!, v.get(t.id)!.partRanges[1]), 9);
  });
}
