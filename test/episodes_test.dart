import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';

import 'helpers.dart';

void main() {
  test('diary grows within a day and trims on undo', () async {
    final (_, v) = await newVault();
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Тайтл',
      template: 'title',
    );
    t.data['kind'] = 'Аниме';
    var now = DateTime(2026, 12, 10, 20);
    episodeClock = () => now;
    addTearDown(() => episodeClock = DateTime.now);
    advanceProgress(t, 1);
    advanceProgress(t, 2);
    advanceProgress(t, 3);
    expect(t.diary.single.toJson(), {'d': '2026-12-10', 'a': 1, 'b': 3});
    advanceProgress(t, 2);
    expect(t.diary.single.to, 2);
    now = DateTime(2026, 12, 11, 9);
    advanceProgress(t, 7);
    expect(t.diary, hasLength(2));
    expect((t.diary.last.from, t.diary.last.to, t.diary.last.count), (3, 7, 5));
    expect(progressOf(t).done, 7);
    expect(t.str('status'), 'В процессе');
    expect(diaryDays([t]), {'2026-12-10': 2, '2026-12-11': 5});
  });

  test('episode marks, stats, fillers', () async {
    final (_, v) = await newVault();
    final t = await v.createNode(NodeType.note, null, template: 'title');
    t.data['kind'] = 'Аниме';
    expect(t.hasEpisodes, isTrue);
    t.setEpisode(3, EpisodeMark(rating: 9, note: 'бой'));
    t.setEpisode(5, EpisodeMark(rating: 4));
    t.setEpisode(6, EpisodeMark(rating: 7));
    markFillers(t, 10, 12, true);
    await v.save(t);
    final s = episodeStats(v.get(t.id)!);
    expect(s.rated, 3);
    expect(s.avg, closeTo(20 / 3, 1e-9));
    expect((s.best, s.worst, s.fillers), (3, 5, 3));
    markFillers(t, 10, 12, false);
    expect(t.episodeMarks.keys, [3, 5, 6]);
    t.setEpisode(3, EpisodeMark());
    expect(t.episodeMarks.containsKey(3), isFalse);
    t.data['kind'] = 'Фильм';
    expect(t.hasEpisodes, isFalse);
  });

  test('forms keep order and peak level', () async {
    final (_, v) = await newVault();
    final c = await v.createNode(NodeType.note, null, template: 'character');
    c.forms = [
      PowerForm(name: 'База', level: 3),
      PowerForm(name: 'Вторая форма', level: 8, when: 'серия 40'),
    ];
    await v.save(c);
    expect(v.get(c.id)!.forms.map((f) => f.name), ['База', 'Вторая форма']);
    expect(c.peakLevel, 8);
  });
}
