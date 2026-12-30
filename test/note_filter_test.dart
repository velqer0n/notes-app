import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/day_log.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/note_filter.dart';
import 'package:notty/data/vault.dart';

import 'helpers.dart';

void main() {
  late Vault v;
  late Map<String, Node> by;

  Future<Node> add(
    String title,
    Map<String, dynamic> d, {
    List<String> tags = const [],
    String? parent,
  }) async {
    final n = await v.createNode(NodeType.note, parent, title: title);
    n.data.addAll({'template': 'title', ...d});
    n.tags = [...tags];
    await v.save(n);
    return by[title] = n;
  }

  setUp(() async {
    v = (await newVault()).$2;
    by = {};
    await add('Ветер', {
      'kind': 'Аниме',
      'rating': 9,
      'genres': ['Школа', 'Драма'],
      'count': 75,
      'author': 'Студия А',
      'year': '2019',
    });
    await add(
      'Кит',
      {
        'kind': 'Манга',
        'rating': 5,
        'genres': ['Школа'],
        'count': 120,
        'author': 'kano',
        'artists': ['tori'],
      },
      tags: ['школа', 'море'],
    );
    await add('Пруд', {
      'kind': 'Аниме',
      'genres': ['Комедия'],
      'count': 12,
    });
  });

  Set<String> found(NoteFilter f) => {
    for (final n in FilterPool(v, v.allNotes()).found(f)) n.title,
  };

  test('genres and tags: all, any, without', () {
    expect(found(NoteFilter.of(Facet.marks, ['Школа', 'Драма'])), {'Ветер'});
    expect(found(NoteFilter.of(Facet.marks, ['Драма', 'Комедия'])), <String>{});
    expect(found(NoteFilter.of(Facet.marks, ['Драма', 'Комедия'], any: true)), {
      'Ветер',
      'Пруд',
    });
    final f = NoteFilter()
      ..turn(Facet.marks, 'Драма')
      ..turn(Facet.marks, 'Драма');
    expect(found(f), {'Кит', 'Пруд'});
    expect(f.said.single.said, 'без «Драма»');
    f.turn(Facet.marks, 'Драма');
    expect(f.isEmpty, isTrue);
    // Two kinds are always «one or the other».
    expect(found(NoteFilter.of(Facet.kind, ['Аниме', 'Манга'])).length, 3);
    expect(found(NoteFilter.of(Facet.people, ['tori'])), {'Кит'});
  });

  test('numbers from and to', () {
    expect(found(NoteFilter()..setRange(Range.score, 5, 8)), {'Кит'});
    expect(found(NoteFilter()..setRange(Range.score, 9, 9)), {'Ветер'});
    expect(found(NoteFilter()..unrated = true), {'Пруд'});
    expect(
      found(
        NoteFilter()
          ..unrated = true
          ..setRange(Range.score, 9, 10),
      ),
      {'Ветер', 'Пруд'},
    );
    expect(found(NoteFilter()..setRange(Range.parts, 100, null)), {'Кит'});
    expect(found(NoteFilter()..setRange(Range.parts, 30, 12)), {'Пруд'});
    expect(found(NoteFilter()..setRange(Range.year, null, 2020)), {'Ветер'});
    expect(found(NoteFilter()..setRange(Range.added, -7, null)).length, 3);
    by['Кит']!.data['diary'] = [
      {'d': '2020-05-03', 'a': 1, 'b': 2},
    ];
    expect(found(NoteFilter()..setRange(Range.seen, 20200501, 20200601)), {
      'Кит',
    });
  });

  test('numbers beside the values, and what to take off', () {
    final p = FilterPool(v, v.allNotes());
    final all = p.counts(NoteFilter(), Facet.marks);
    // «Школа» and «школа» are one.
    expect(all.first, ('Школа', 2));
    expect(all.length, 4);
    final f = NoteFilter.of(Facet.marks, ['Школа']);
    expect(p.counts(f, Facet.marks).toSet(), {
      ('Школа', 2),
      ('Драма', 1),
      ('море', 1),
    });
    f.pick(Facet.marks).any = true;
    expect(p.counts(f, Facet.marks), contains(('Комедия', 1)));
    f.pick(Facet.marks)
      ..any = false
      ..yes.add('Комедия');
    f.setRange(Range.score, 8, 10);
    expect(p.found(f), isEmpty);
    final e = p.easier(f);
    expect((e.single.said, e.single.gives), ('Комедия', 1));
    expect(p.kinds(p.notes), 'аниме 2 · манга 1');
  });

  test('order, words kept, and the last ten', () async {
    final p = FilterPool(v, v.allNotes());
    List<String> by(FoundOrder o) {
      final l = [...p.notes];
      p.sort(l, NoteFilter(order: o));
      return [for (final n in l) n.title];
    }

    expect(by(FoundOrder.score), ['Ветер', 'Кит', 'Пруд']);
    expect(by(FoundOrder.name), ['Ветер', 'Кит', 'Пруд']);
    expect(by(FoundOrder.longest), ['Кит', 'Ветер', 'Пруд']);
    expect(by(FoundOrder.shortest).first, 'Пруд');

    for (var i = 1; i <= 12; i++) {
      keepFilter(v, NoteFilter()..setRange(Range.parts, i, null));
    }
    final f = NoteFilter.of(Facet.marks, ['Школа'])
      ..setRange(Range.score, 5, null);
    keepFilter(v, f);
    keepFilter(v, f);
    expect(v.log.filters.length, 10);
    final back = DayLog.fromJson(
      jsonDecode(jsonEncode(v.log.toJson())) as Map<String, dynamic>,
    );
    expect(back.filters.first.said.map((x) => x.said), ['Школа', '★ от 5']);
  });

  test('a tag only behind a password is not kept', () async {
    final shut = await v.createNode(NodeType.folder, null, title: 'x');
    await add('Тайна', {}, tags: ['секрет'], parent: shut.id);
    await v.setFolderPassword(shut.id, 'abc');
    await v.unlockFolder(shut.id, 'abc');
    keepFilter(v, NoteFilter.of(Facet.marks, ['секрет']));
    expect(v.log.filters, isEmpty);
    keepFilter(v, NoteFilter.of(Facet.marks, ['море']));
    expect(v.log.filters.length, 1);
  });

  test('tags typed after #', () {
    var s = splitTags('#школа -#драма кит #к');
    expect(s.yes, ['школа']);
    expect(s.no, ['драма']);
    expect((s.rest, s.typing, s.minus), ('кит', 'к', false));
    s = splitTags('-#');
    expect((s.typing, s.minus), ('', true));
    expect(splitTags('#a', done: true).yes, ['a']);
    final p = FilterPool(v, v.allNotes());
    expect(tagOffers(p, NoteFilter(), '').first.$1, 'Школа');
    expect(
      [for (final x in tagOffers(p, NoteFilter(), 'к')) x.$1],
      ['Комедия', 'Школа'],
    );
    expect(tagWritten(p, 'комедия'), 'Комедия');
  });
}
