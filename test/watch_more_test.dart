import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/profile.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/screens/editor_screen.dart';

import 'fakes.dart';
import 'helpers.dart';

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

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(Key(key)));
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

Future<Node> _open(
  WidgetTester tester,
  List<TitlePart> parts, [
  void Function(Node)? prep,
]) async {
  final (app, _) = await startApp(tester);
  await setupVault(tester);
  final v = app.vault;
  final t = await io(tester, () async {
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Аля',
      template: 'title',
    );
    t.data['kind'] = 'Аниме';
    applyParts(t, parts);
    prep?.call(t);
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
  return t;
}

void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  test('a watch date changes in place: no repeated diary lines', () async {
    final (_, v) = await newVault();
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Кагуя',
      template: 'title',
    );
    applyParts(t, [TitlePart(count: 12), TitlePart(kind: 'Фильм', count: 4)]);
    markWatched(t, 1, 12, day: '2024-05');
    setWatchDay(t, 1, 12, '2023');
    expect([for (final e in t.diary) (e.day, e.from, e.to)], [('2023', 1, 12)]);
    expect(watchDayOf(t, 1, 12), '2023');
    // One episode on its own day, the rest keep theirs.
    setWatchDay(t, 5, 5, '2023-02-01');
    expect(
      [for (final e in t.diary) (e.day, e.from, e.to)],
      [('2023', 1, 4), ('2023', 6, 12), ('2023-02-01', 5, 5)],
    );
    setWatchDay(t, 5, 5, '2023');
    expect([for (final e in t.diary) (e.day, e.from, e.to)], [('2023', 1, 12)]);
    // A film not marked yet: marked with its date.
    setWatchDay(t, 13, 16, '2024-08');
    expect(watchedTotal(t), 16);
    expect(watchDayOf(t, 13, 16), '2024-08');
  });

  test('marking the one missing episode dates only that one', () async {
    episodeClock = () => DateTime(2026, 12, 13);
    addTearDown(() => episodeClock = DateTime.now);
    final (_, v) = await newVault();
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Кагуя',
      template: 'title',
    );
    applyParts(t, [
      TitlePart(count: 2),
      TitlePart(kind: 'OVA / спешл', count: 1),
      TitlePart(count: 3),
    ]);
    markWatched(t, 1, 2, day: '2022-06-25');
    markWatched(t, 4, 6, day: '2022-06-27');
    expect(watchDayOf(t, 4, 6), '2022-06-27');
    expect(toggleWatched(t, 3), isNull);
    expect(watchedTotal(t), 6);
    expect(
      [for (final e in t.diary) (e.day, e.from, e.to)],
      [('2022-06-25', 1, 2), ('2022-06-27', 4, 6), ('2026-12-13', 3, 3)],
    );
  });

  test('old overlapping diary lines are repaired on open', () async {
    final (_, v) = await newVault();
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Кагуя',
      template: 'title',
    );
    applyParts(t, [TitlePart(count: 24), TitlePart(count: 14)]);
    markWatched(t, 1, 38, day: '');
    t.diary = [
      DiaryEntry('2022-06-27', 26, 38),
      DiaryEntry('2026-12-13', 25, 38),
    ];
    expect(migrateLegacy(t), isTrue);
    expect(
      [for (final e in t.diary) (e.day, e.from, e.to)],
      [('2022-06-27', 26, 38), ('2026-12-13', 25, 25)],
    );
    expect(migrateLegacy(t), isFalse);
  });

  test('an announced part counts no episodes', () async {
    final (_, v) = await newVault();
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Аля',
      template: 'title',
    );
    applyParts(t, [
      TitlePart(count: 12),
      TitlePart(kind: 'Фильм', count: 1, soon: true),
    ]);
    expect(progressOf(t).total, 12);
    expect(t.partRanges.last.to < t.partRanges.last.from, isTrue);
    final back = TitlePart.fromJson(
      TitlePart(soon: true, ownCount: true).toJson(),
    );
    expect(back.soon && back.ownCount, isTrue);
    final now = DateTime(2026, 12, 13);
    expect(TitlePart(year: '2027').ahead(now), isTrue);
    expect(TitlePart(year: '2027', count: 12).ahead(now), isFalse);
    expect(TitlePart(year: '2025').ahead(now), isFalse);
  });

  test('seyu: only the Japanese voice stays', () async {
    expect(looksJapanese('Aoi Koga'), isTrue);
    expect(looksJapanese('Ryōta Ōsaka'), isTrue);
    expect(looksJapanese('Кономи Кохара'), isTrue);
    expect(looksJapanese('Erica Mendez'), isFalse);
    expect(looksJapanese('Мишель Рафф'), isFalse);
    expect(
      japaneseVoices([
        ('Аой Кога', 'Aoi Koga'),
        ('Эрика Мендес', 'Erica Mendez'),
        ('Луция', 'Lucía Hernández'),
      ]),
      ['Аой Кога'],
    );
    expect(japaneseVoices([('Эрика Мендес', 'Erica Mendez')]), [
      'Эрика Мендес',
    ]);
    final d = ShikiCharDetails.fromJson({
      'id': 1,
      'name': 'Kaguya',
      'seyu': [
        {'name': 'Aoi Koga', 'russian': 'Аой Кога'},
        {'name': 'Alexis Tipton', 'russian': 'Алексис Типтон'},
      ],
    })!;
    expect(d.seyu, ['Аой Кога']);

    // Already saved with every dub: cleaned when the note is opened.
    final (_, v) = await newVault();
    final ch = await v.createNode(
      NodeType.note,
      null,
      title: 'Кагуя',
      template: 'character',
    );
    ch.profile = [
      ProfileItem(seyuProfileKey, 'Аой Кога, Алексис Типтон, Мишель Рафф'),
    ];
    expect(migrateLegacy(ch), isTrue);
    expect(ch.profileValue(seyuProfileKey), 'Аой Кога');
    expect(migrateLegacy(ch), isFalse);
  });

  testWidgets('watched ×2 at once: each part gets a rewatch', (tester) async {
    episodeClock = () => DateTime(2026, 12, 13);
    addTearDown(() => episodeClock = DateTime.now);
    final t = await _open(tester, [TitlePart(count: 3), TitlePart(count: 2)]);
    await _go(tester, 'markSpans');
    await tester.enterText(find.byKey(const Key('markTo_0')), '5');
    await tester.pumpAndSettle();
    await _tap(tester, 'markWhen_0');
    await _tap(tester, 'watchLongAgo');
    await _tap(tester, 'markMore_0');
    expect(find.text('×2'), findsOneWidget);
    await _tap(tester, 'markSave');
    final parts = t.titleParts;
    expect(watchedTotal(t), 5);
    expect([for (final p in parts) p.rewatches.length], [1, 1]);
  });

  testWidgets('all aired watched, the next season announced: says so', (
    tester,
  ) async {
    episodeClock = () => DateTime(2026, 12, 13);
    addTearDown(() => episodeClock = DateTime.now);
    await _open(tester, [
      TitlePart(count: 2),
      TitlePart(year: '2027'),
    ], (t) => markWatched(t, 1, 2, day: '2025-08'));
    expect(find.textContaining('Просмотрено вышедшее'), findsOneWidget);
    expect(find.byKey(const Key('aheadLine')), findsOneWidget);
    expect(find.textContaining('анонс, 2027'), findsWidgets);
  });

  testWidgets('a diary line: only the date, or "не смотрел" at all', (
    tester,
  ) async {
    episodeClock = () => DateTime(2026, 12, 13);
    addTearDown(() => episodeClock = DateTime.now);
    final t = await _open(
      tester,
      [TitlePart(count: 2), TitlePart(kind: 'OVA / спешл', count: 1)],
      (t) {
        markWatched(t, 1, 2, day: '2022-06-25');
        setWatchDay(t, 3, 3, '2022-06-26');
      },
    );
    await _go(tester, 'diary_1');
    await _tap(tester, 'diaryUnwatch');
    expect(watchedTotal(t), 2);
    expect([for (final e in t.diary) e.day], ['2022-06-25']);
    await _go(tester, 'diary_0');
    await _tap(tester, 'diaryDelete');
    expect(watchedTotal(t), 2);
    expect(t.diary, isEmpty);
  });
}
