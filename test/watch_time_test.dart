import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/period_stats.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/screens/watch_calendar_screen.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  test('length: own episode, then its part, then the title', () async {
    final (_, v) = await newVault();
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Блич',
      template: 'title',
    );
    applyParts(t, [
      TitlePart(count: 13, minutes: 24),
      TitlePart(kind: 'Фильм', count: 1, minutes: 95),
      TitlePart(count: 2),
    ]);
    t.setEpisode(13, EpisodeMark(minutes: 47));
    t.data['epMin'] = 23;
    expect(episodeMinutes(t, 1), 24);
    expect(episodeMinutes(t, 13), 47);
    expect(episodeMinutes(t, 14), 95);
    expect(episodeMinutes(t, 15), 23);
    t.data.remove('epMin');
    expect(episodeMinutes(t, 15), isNull);
  });

  test(
    'watch days: episodes, minutes, unknown; stats hours use them',
    () async {
      final (_, v) = await newVault();
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Блич',
        template: 'title',
      );
      applyParts(t, [TitlePart(count: 13, minutes: 30), TitlePart(count: 5)]);
      t.diary = [
        const DiaryEntry('2026-12-01', 1, 4),
        const DiaryEntry('2026-12-02', 13, 15),
        const DiaryEntry('2026-11-30', 5, 5),
      ];
      await v.save(t);
      final days = watchDays(v.allNotes(), '2026-12-01', '2027-01-01');
      expect(days.keys.toSet(), {'2026-12-01', '2026-12-02'});
      final a = days['2026-12-01']!, b = days['2026-12-02']!;
      expect((a.episodes, a.minutes, a.unknown), (4, 120, 0));
      expect((b.episodes, b.minutes, b.unknown), (3, 30, 2));
      final p = periodStats(v.allNotes(), Period.month, DateTime(2026, 12, 5));
      // 4×30 + 30 + 2×24 (unknown count as ~24).
      expect(p.minutes, 198);
      expect(minutesText(198), '3 ч 18 мин');
    },
  );

  test('Shikimori gives the length per anime', () {
    final json = {
      'data': {
        'animes': [
          {'id': '41467', 'duration': 24},
          {'id': '1', 'duration': 0},
        ],
      },
    };
    expect(parseShikiMinutes(json), {41467: 24});
    expect(parseShikiNow(json)[41467]!.minutes, 24);
    expect(shikiPartInfoQuery([1])['query'], contains('duration'));
    expect(shikiNowQuery([1])['query'], contains('duration'));
  });

  testWidgets('the watch calendar shows a day with its time', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final today = dayKey(episodeClock());
    await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Блич',
        template: 'title',
      );
      applyParts(t, [TitlePart(count: 13, minutes: 24)]);
      t.diary = [DiaryEntry(today, 1, 3)];
      await v.save(t);
    });
    await tester.pumpAndSettle();
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(MaterialPageRoute(builder: (_) => const WatchCalendarScreen())),
    );
    await tester.pumpAndSettle();
    expect(find.text('3 серии · 1 ч 12 мин'), findsOneWidget);
    expect(find.text('1ч12'), findsOneWidget);
    expect(find.textContaining('Блич'), findsWidgets);
  });
}
