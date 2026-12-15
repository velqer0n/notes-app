import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/title_parts.dart';

Node _title(List<TitlePart> parts) {
  final t = Node(id: 't', type: NodeType.note, title: 'Безумный азарт')
    ..data.addAll({'template': 'title', 'kind': 'Аниме'});
  applyParts(t, parts);
  return t;
}

void main() {
  test('extras: OVA left unwatched, the title is still finished', () {
    final t = _title([
      TitlePart(kind: 'Сезон', count: 12),
      TitlePart(kind: 'Сезон', count: 12),
      TitlePart(kind: 'OVA / спешл', name: 'Спецвыпуски', count: 3),
    ]);
    expect(t.titleParts.last.extra, isTrue);
    expect(t.titleParts.first.extra, isFalse);
    markWatched(t, 1, 24, day: '2025-01-01');
    refreshDone(t);
    expect(allDone(t), isTrue);
    expect(t.str('status'), 'Завершено');
    expect(extrasProgress(t), (done: 0, total: 3));
    // The OVA is still there to watch, and counts once watched.
    markWatched(t, 25, 27, day: '2025-02-01');
    expect(extrasProgress(t), (done: 3, total: 3));
    expect(watchedTotal(t), 27);
  });

  test('extras: set by hand, and an OVA-only series has none', () {
    final t = _title([
      TitlePart(kind: 'Сезон', count: 12),
      TitlePart(kind: 'OVA / спешл', count: 2, extraSet: false),
    ]);
    markWatched(t, 1, 12, day: '2025-01-01');
    expect(allDone(t), isFalse, reason: 'this OVA is main story');
    expect(TitlePart.fromJson(t.titleParts.last.toJson()).extraSet, isFalse);

    final ova = _title([
      TitlePart(kind: 'OVA / спешл', count: 2),
      TitlePart(kind: 'OVA / спешл', count: 2),
    ]);
    expect(extraEpisodes(ova), isEmpty);
    markWatched(ova, 1, 2, day: '2025-01-01');
    expect(allDone(ova), isFalse);
  });

  test('an announced OVA is nothing to wait for; old notes settle', () {
    final t = _title([
      TitlePart(kind: 'Сезон', count: 12),
      TitlePart(kind: 'OVA / спешл', soon: true),
    ]);
    expect(hasPartAhead(t), isFalse);
    markWatched(t, 1, 12, day: '2025-01-01');
    t.data['status'] = 'В процессе';
    expect(settleExtras(t), isTrue);
    expect(t.str('status'), 'Завершено');
    expect(settleExtras(t), isFalse, reason: 'nothing more to settle');
    // However it came back to «Смотрю», it settles again.
    t.data['status'] = 'В процессе';
    expect(settleExtras(t), isTrue);
    expect(t.str('status'), 'Завершено');
  });

  test('an OVA put in between watched seasons is not watched by that', () {
    final t = _title([
      TitlePart(kind: 'Сезон', count: 12),
      TitlePart(kind: 'Сезон', count: 12),
    ]);
    markWatched(t, 1, 12, day: '2025-01-01');
    markWatched(t, 13, 24, day: '2025-02-01');
    final parts = t.titleParts;
    applyParts(t, [
      parts[0],
      TitlePart(kind: 'OVA / спешл', name: 'Спецвыпуски', count: 3),
      parts[1],
      TitlePart(kind: 'OVA / спешл', name: 'Близнецы', count: 6),
    ]);
    expect(watchedIn(t, 1, 12), 12);
    expect(watchedIn(t, 13, 15), 0, reason: 'the specials');
    expect(watchedIn(t, 16, 27), 12, reason: 'season 2 still watched');
    expect(watchedIn(t, 28, 33), 0);
    expect(
      [for (final e in t.diary) (e.day, e.from, e.to)],
      [('2025-01-01', 1, 12), ('2025-02-01', 16, 27)],
    );
    expect(allDone(t), isTrue);
    expect(extrasProgress(t), (done: 0, total: 9));
  });

  test('Kakegurui: допы counted by parts the same everywhere', () {
    final t = _title([
      TitlePart(kind: 'Сезон', count: 12),
      TitlePart(kind: 'OVA / спешл', name: 'Спецвыпуски', count: 3),
      TitlePart(kind: 'Сезон', count: 12),
      TitlePart(kind: 'OVA / спешл', name: 'Близнецы', count: 6),
    ]);
    markWatched(t, 1, 27, day: '2025-01-01');
    // The specials came along by mistake: taken off again.
    unmarkWatched(t, 13, 15);
    expect(t.str('status'), 'Завершено', reason: 'only допы left');
    expect(extraParts(t), (done: 0, total: 2, left: 9));
  });
}
