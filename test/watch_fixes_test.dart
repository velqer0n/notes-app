import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/data/vault.dart';

import 'helpers.dart';

void main() {
  late Vault v;
  setUp(() async {
    (_, v) = await newVault();
    episodeClock = () => DateTime(2026, 12, 14);
  });
  tearDown(() => episodeClock = DateTime.now);

  Future<Node> bleach() async {
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Блич',
      template: 'title',
    );
    applyParts(t, [
      TitlePart(name: 'Часть 1', count: 13),
      TitlePart(name: 'Прощание', count: 13),
    ]);
    return t;
  }

  List<int> todays(Node t) => [
    for (final e in t.diary)
      if (e.day == '2026-12-14')
        for (var i = e.from; i <= e.to; i++) i,
  ]..sort();

  test('two parts in one day are all in the diary', () async {
    final t = await bleach();
    markWatched(t, 1, 9, day: '2026-12-11');
    for (var i = 10; i <= 15; i++) {
      toggleWatched(t, i);
    }
    expect(todays(t), [10, 11, 12, 13, 14, 15]);
    expect(
      partSpan(t, 10, 15),
      contains('Прощание'),
      reason: 'one line across both parts',
    );
  });

  test('a stray unmark and mark again keeps the day of the others', () async {
    final t = await bleach();
    markWatched(t, 1, 9, day: '2026-12-11');
    for (var i = 10; i <= 15; i++) {
      toggleWatched(t, i);
    }
    toggleWatched(t, 10); // unmark by mistake
    expect(isWatched(t, 10), isFalse);
    expect(todays(t), [11, 12, 13, 14, 15]);
    toggleWatched(t, 10); // and back
    expect(todays(t), [10, 11, 12, 13, 14, 15]);
    expect(progressOf(t).done, 15);
    // Earlier days untouched.
    expect(watchDayOf(t, 1, 9), '2026-12-11');
  });

  test('an episode marked out of order gets today', () async {
    final t = await bleach();
    markWatched(t, 1, 5, day: '2026-12-10');
    toggleWatched(t, 8);
    expect(watchDayOf(t, 8, 8), '2026-12-14');
    // Then the gap: absorbed, no second line for 8.
    for (var i = 6; i <= 7; i++) {
      toggleWatched(t, i);
    }
    expect(todays(t), [6, 7, 8]);
    expect(progressOf(t).done, 8);
  });

  test('the date of a part over several days', () async {
    final t = await bleach();
    markWatched(t, 1, 1, day: '2026-11');
    markWatched(t, 2, 9, day: '2026-12-11');
    markWatched(t, 10, 13);
    expect(watchSpanOf(t, 1, 13), ('2026-11', '2026-12-14'));
    expect(watchSpanOf(t, 10, 13), ('2026-12-14', '2026-12-14'));
    expect(watchSpanOf(t, 14, 26), isNull);
  });

  test('rated means watched (once, on the first time through)', () async {
    final t = await bleach();
    markWatched(t, 1, 2, day: '2026-12-11');
    t.setEpisode(3, EpisodeMark(rating: 9));
    t.setEpisode(20, EpisodeMark(rating: 7));
    expect(watchRatedEpisodes(t), isTrue);
    expect(isWatched(t, 3), isTrue);
    expect(isWatched(t, 20), isTrue);
    expect(progressOf(t).done, 3);
    // Unmarked on purpose later: not marked again.
    unmarkWatched(t, 20, 20);
    expect(watchRatedEpisodes(t), isFalse);
    expect(isWatched(t, 20), isFalse);

    // A rewatch keeps old ratings on episodes not seen again.
    final r = await bleach();
    r.setEpisode(4, EpisodeMark(rating: 8));
    r.pastViews = [Viewing(from: '2020', to: '2020')];
    expect(watchRatedEpisodes(r), isFalse);
    expect(isWatched(r, 4), isFalse);
  });

  test('«Жду»: everything out is seen and a part is announced', () async {
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Кагуя',
      template: 'title',
    );
    applyParts(t, [
      TitlePart(count: 12),
      TitlePart(kind: 'Фильм', count: 1, soon: true, year: '2027'),
    ]);
    markWatched(t, 1, 11, day: '2026-12-01');
    expect(t.str('status'), 'В процессе');
    toggleWatched(t, 12);
    expect(t.str('status'), 'Жду');

    // Left as «Смотрю» earlier: fixed on open.
    t.data['status'] = 'В процессе';
    expect(fixWaitStatus(t), isTrue);
    expect(t.str('status'), 'Жду');

    // The film came out: something to watch again.
    final parts = t.titleParts;
    parts.last.soon = false;
    applyParts(t, parts);
    expect(fixWaitStatus(t), isTrue);
    expect(t.str('status'), 'В процессе');
    toggleWatched(t, 13);
    expect(t.str('status'), 'Завершено');
  });

  test('best and worst: every episode with that rating', () async {
    final t = await bleach();
    for (final (i, r) in [(1, 8), (2, 8), (3, 8), (4, 8), (6, 10), (8, 8)]) {
      t.setEpisode(i, EpisodeMark(rating: r));
    }
    t.setEpisode(10, EpisodeMark(rating: 10));
    t.setEpisode(12, EpisodeMark(rating: 10));
    t.setEpisode(14, EpisodeMark(rating: 8));
    final x = ratingExtremes(t);
    expect(x.best!.$1, 10);
    expect(x.best!.$2, [6, 10, 12]);
    expect(x.worst!.$1, 8);
    expect(episodesText(t, x.best!.$2), 'Часть 1 — 6, 10, 12');
    expect(episodesText(t, x.worst!.$2), 'Часть 1 — 1–4, 8 · Прощание — 1');
    expect(episodesText(t, [6]), 'Часть 1, 6-я серия');
    expect(episodesText(t, [1, 3, 5, 7], limit: 2), 'Часть 1 — 1, 3 и ещё 2');
    // All the same: no "worst".
    final one = await bleach();
    one.setEpisode(1, EpisodeMark(rating: 9));
    expect(ratingExtremes(one).worst, isNull);
  });

  test('«Пропущу»: a recap counts as done, without a diary day', () async {
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Блич',
      template: 'title',
    );
    applyParts(t, [
      TitlePart(count: 3),
      // Main story here (an extra would not be waited for anyway).
      TitlePart(name: 'Рекап', kind: 'OVA / спешл', count: 1, extraSet: false),
    ]);
    markWatched(t, 1, 3, day: '2026-12-10');
    final before = t.titleParts;
    final next = t.titleParts..last.skip = true;
    applyParts(t, next);
    syncSkipped(t, before);
    // Not watched — just not waited for.
    expect(isWatched(t, 4), isFalse);
    expect(skippedLeft(t), 1);
    expect(t.str('status'), 'Завершено');
    expect(watchSpanOf(t, 4, 4), isNull);
    expect(t.titleParts.last.skip, isTrue);

    final again = t.titleParts..last.skip = false;
    final was = t.titleParts;
    applyParts(t, again);
    syncSkipped(t, was);
    expect(isWatched(t, 4), isFalse);
    expect(t.str('status'), 'В процессе');
  });

  Future<Node> long() async {
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Блич',
      template: 'title',
    );
    setProgressTotal(t, 20);
    return t;
  }

  test('«не смотрю»: fillers are left out, the title gets finished', () async {
    final t = await long();
    expect(parseRanges('5-8, 12–13 и 20'), [(5, 8), (12, 13), (20, 20)]);
    for (final (a, b) in parseRanges('5-8, 12-13')) {
      markFillers(t, a, b, true);
      setSkipped(t, a, b, true);
    }
    expect(skippedLeft(t), 6);
    markWatched(t, 1, 20, day: '2026-12-10');
    // Skipped ones stay unwatched; the diary has no day for them.
    expect(isWatched(t, 6), isFalse);
    expect(watchedTotal(t), 14);
    expect(watchSpanOf(t, 6, 6), isNull);
    expect(t.str('status'), 'Завершено');
    expect(nextEpisode(t), 21);
  });

  test('«не смотрю» one by one: next episode jumps over it', () async {
    final t = await long();
    markWatched(t, 1, 4, day: '2026-12-10');
    setSkipped(t, 5, 6, true);
    expect(nextEpisode(t), 7);
    // +1 from the continue card: no gap to offer before 7.
    expect(toggleWatched(t, nextEpisode(t)), isNull);
    expect(isWatched(t, 7), isTrue);
    expect(watchedTotal(t), 5);
    // Watched after all: not skipped any more.
    toggleWatched(t, 5);
    expect(skippedEpisodes(t).contains(5), isFalse);
    // A watched one can't be skipped.
    setSkipped(t, 1, 1, true);
    expect(skippedEpisodes(t).contains(1), isFalse);
  });

  test('the last ones skipped: finished, then back when unskipped', () async {
    final t = await long();
    setSkipped(t, 19, 20, true);
    for (var i = 1; i <= 18; i++) {
      toggleWatched(t, i);
    }
    expect(t.str('status'), 'Завершено');
    setSkipped(t, 19, 20, false);
    expect(t.str('status'), 'В процессе');
  });

  test('a skipped part from before is unwatched once', () async {
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Блич',
      template: 'title',
    );
    applyParts(t, [
      TitlePart(count: 3),
      TitlePart(name: 'Рекап', kind: 'OVA / спешл', count: 2, skip: true),
    ]);
    markWatched(t, 1, 3, day: '2026-12-10');
    setProgress(t, 5); // the old way: watched, no day
    expect(unwatchOldSkips(t), isTrue);
    expect(isWatched(t, 4), isFalse);
    expect(isWatched(t, 3), isTrue);
    expect(t.str('status'), 'Завершено');
    expect(unwatchOldSkips(t), isFalse);
  });
}
