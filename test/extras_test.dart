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
    expect(settleExtras(t), isFalse, reason: 'once per note');
  });
}
