import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/criteria.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/vault.dart';

import 'helpers.dart';

Future<Node> char(Vault v, String title, Map<String, dynamic> data) async {
  final n = await v.createNode(
    NodeType.note,
    null,
    title: title,
    template: 'character',
  );
  n.data.addAll(data);
  await v.save(n);
  return n;
}

void main() {
  test('set by mark, role and title kind; waifu wins', () async {
    final (_, v) = await newVault();
    final hinata = await char(v, 'Хината', {
      'traits': ['Вайфу'],
      'role': 'Главный герой',
    });
    final pain = await char(v, 'Пейн', {'role': 'Злодей'});
    final naruto = await char(v, 'Наруто', {'role': 'Главный герой'});
    final kakashi = await char(v, 'Какаши', {'role': 'Наставник'});
    final nobody = await char(v, 'Кто-то', {});
    expect(autoSetId(hinata), 'waifu');
    expect(autoSetId(pain), 'villain');
    expect(autoSetId(naruto), 'main');
    expect(autoSetId(kakashi), 'side');
    expect(autoSetId(nobody), 'character');

    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Mushoku Tensei',
      template: 'title',
    );
    t.data['kind'] = 'Ранобэ';
    expect(autoSetId(t), 'book');

    // Chosen by hand.
    naruto.data['critSet'] = 'side';
    expect(setIdOf(naruto), 'side');
    // A set of another kind of note is ignored.
    naruto.data['critSet'] = 'anime';
    expect(setIdOf(naruto), 'main');
    chooseSet(naruto, null);

    // Side character chosen by hand, then marked as a waifu: the waifu set
    // wins (it was chosen over «Второстепенный», not over «Вайфу»).
    final mei = await v.createNode(
      NodeType.note,
      null,
      title: 'Мэй Тэруми',
      template: 'character',
    );
    mei.data['role'] = 'Второстепенный';
    chooseSet(mei, 'side');
    expect(setIdOf(mei), 'side');
    mei.data['traits'] = ['Вайфу'];
    expect(setIdOf(mei), 'waifu');
    // Chosen over the waifu set: kept.
    chooseSet(mei, 'side');
    expect(setIdOf(mei), 'side');
    // Old notes (no record of what it was chosen over): a waifu stays one.
    mei.data.remove('critSetFor');
    expect(setIdOf(mei), 'waifu');

    final s = v.settings;
    expect(criteriaFor(hinata, v.all, s), contains('Фигура'));
    expect(criteriaFor(hinata, v.all, s), isNot(contains('Сила')));
  });

  test('waifu types add criteria; common average leaves them out', () async {
    final (_, v) = await newVault();
    final sylphie = await char(v, 'Сильфи', {
      'traits': ['Вайфу'],
      'archetype': ['Уютная'],
      'ratings': {
        'Лицо': 8,
        'Характер': 10,
        'Фигура': 8,
        'Стиль': 10,
        'Уют': 10,
        'Забота': 10,
      },
    });
    final s = v.settings;
    expect(criteriaFor(sylphie, v.all, s), containsAll(['Уют', 'Забота']));
    expect(criteriaAvg(sylphie, s), 9);
    expect(criteriaAvg(sylphie, s, withTypes: true), closeTo(56 / 6, 0.001));
    // Another waifu without that type doesn't get "Уют" offered.
    final eris = await char(v, 'Эрис', {
      'traits': ['вайфу'],
      'archetype': ['Боевая подруга'],
    });
    expect(criteriaFor(eris, v.all, s), isNot(contains('Уют')));
    expect(criteriaFor(eris, v.all, s), contains('Боевой дух'));

    // Personal and criteria scores fall back to each other.
    expect(scoreOf(sylphie, ScoreKind.personal, s), 9);
    sylphie.data['rating'] = 10;
    expect(scoreOf(sylphie, ScoreKind.personal, s), 10);
    expect(scoreOf(sylphie, ScoreKind.criteria, s), 9);
    expect(scoreText(9.25), '9,3');
    expect(scoreText(10), '10');
  });

  test('sets changed in settings, saved and read back', () async {
    final (_, v) = await newVault();
    final hinata = await char(v, 'Хината', {
      'traits': ['Вайфу'],
    });
    final s = v.settings.copyWith(
      criteriaSets: {
        'waifu': ['Лицо', 'Улыбка'],
      },
    );
    expect(criteriaFor(hinata, v.all, s).take(2), ['Лицо', 'Улыбка']);
    final back = AppSettings.fromJson(s.toJson());
    expect(back.criteriaSets['waifu'], ['Лицо', 'Улыбка']);
    expect(
      SortSpec.fromJson(
        const SortSpec(SortMode.rating, score: ScoreKind.criteria).toJson(),
      ).score,
      ScoreKind.criteria,
    );
  });

  test('tier list: mark fills the pool, thresholds place, pins stay', () async {
    final (_, v) = await newVault();
    final hinata = await char(v, 'Хината', {
      'traits': ['Вайфу'],
      'rating': 10,
    });
    final sylphie = await char(v, 'Сильфи', {
      'traits': ['Вайфу'],
      'archetype': ['Уютная'],
      // Four of seven rated: enough for tiers.
      'ratings': {'Лицо': 8, 'Характер': 9, 'Фигура': 8, 'Стиль': 9},
    });
    final eris = await char(v, 'Эрис', {
      'traits': ['Вайфу'],
      'archetype': ['Боевая подруга'],
      'rating': 8,
    });
    final unrated = await char(v, 'Новая', {
      'traits': ['Вайфу'],
    });
    await char(v, 'Итачи', {'rating': 10});
    final tier = await v.createNode(
      NodeType.note,
      null,
      title: 'Вайфу',
      template: 'tier',
    );
    tier.data['tierTag'] = 'Вайфу';
    final rows = tierRows(tier);
    const mins = {'S+': 9.5, 'S': 9.0, 'A': 8.2, 'B': 7.0};
    for (final r in rows) {
      r.min = mins[r.name];
    }
    setTiers(tier, rows, const []);

    expect(syncTier(tier, v), isTrue);
    String? where(Node n) {
      for (final r in tierRows(tier)) {
        if (r.items.any((e) => e.targetId == n.id)) return r.name;
      }
      return tierPool(tier).any((e) => e.targetId == n.id) ? 'pool' : null;
    }

    expect(where(hinata), 'S+');
    expect(where(sylphie), 'A'); // no stars → criteria 8.5
    expect(where(eris), 'B');
    expect(where(unrated), 'pool');
    expect(
      [
        for (final r in tierRows(tier)) ...r.items,
        ...tierPool(tier),
      ].map((e) => e.text),
      isNot(contains('Итачи')),
    );
    expect(syncTier(tier, v), isFalse); // nothing new

    // Moved by hand to S → pinned, stays when the rating changes.
    final r2 = tierRows(tier);
    final b = r2.firstWhere((r) => r.name == 'B');
    final s = r2.firstWhere((r) => r.name == 'S');
    final e = b.items.removeAt(0)..pinned = true;
    s.items.add(e);
    setTiers(tier, r2, tierPool(tier));
    eris.data['rating'] = 5;
    syncTier(tier, v);
    expect(where(eris), 'S');
    // Rated later: moves out of the pool by itself.
    unrated.data['rating'] = 9;
    syncTier(tier, v);
    expect(where(unrated), 'S');

    // "Разложить заново": the pin goes, Эрис (5) falls below every tier.
    syncTier(tier, v, relayout: true);
    expect(where(eris), 'pool');

    // Only one type, scored with the type's own criteria too.
    tier.data['tierType'] = 'Уютная';
    tier.data['tierScore'] = 'criteria';
    sylphie.data['ratings'] = {
      'Лицо': 8,
      'Характер': 9,
      'Фигура': 9,
      'Стиль': 10,
      'Уют': 10,
    };
    syncTier(tier, v);
    expect(where(sylphie), 'S'); // 9.2 with "Уют"
  });

  test('ratings left from another set are hidden and not counted', () async {
    final (_, v) = await newVault();
    const s = AppSettings();
    // Was a plain character, rated, then became a waifu.
    final eris = await char(v, 'Эрис', {
      'traits': ['Вайфу'],
      'ratings': {
        'Лицо': 10,
        'Фигура': 8,
        'Внешность': 10,
        'История': 3,
        'Сила': 5,
        'Улыбка': 9,
      },
    });
    final list = criteriaFor(eris, v.all, s);
    expect(list, containsAll(setItems('waifu', s)));
    expect(list, isNot(contains('Внешность')));
    expect(list, isNot(contains('История')));
    expect(list, isNot(contains('Сила')));
    // A criterion no set knows is the user's own: it stays.
    expect(list, contains('Улыбка'));
    expect(criteriaAvg(eris, s), closeTo((10 + 8 + 9) / 3, 0.001));
    // Added by hand: shown even though another set has it.
    eris.criteriaOwn = {'История'};
    expect(criteriaFor(eris, v.all, s), contains('История'));
    // Back to the plain set: the old ratings come back.
    chooseSet(eris, 'character');
    expect(criteriaFor(eris, v.all, s), contains('Внешность'));
  });
}
