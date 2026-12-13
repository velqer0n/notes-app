import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/shikimori_import.dart';

import 'fakes.dart';
import 'helpers.dart';

const _s1 = ShikiRef(37999);
const _s2 = ShikiRef(40591);
const _film = ShikiRef(43608);

Map<String, Object?> _anime(
  ShikiRef r,
  String russian,
  String name,
  String kind,
  int eps,
  String aired,
) => {
  'id': r.id,
  'name': name,
  'russian': russian,
  'kind': kind,
  'episodes': eps,
  'aired_on': aired,
  'status': 'released',
  'image': {'original': '/system/animes/original/${r.id}.jpg'},
  'genres': [
    {'name': 'Comedy', 'russian': 'Комедия'},
    {'name': 'Romance', 'russian': 'Романтика'},
  ],
  'studios': [
    {'name': 'A-1 Pictures'},
  ],
  'description':
      'Ученики [character=1]Кагуя[/character] и Миюки — '
      '[b]гении[/b].\n\n\n\nВойна признаний.',
};

void _internet(FakeServices s) {
  final web = s.web;
  web[shikiSearchUrl('Кагуя')] = [
    {
      'id': _s1.id,
      'name': 'Kaguya-sama wa Kokurasetai',
      'russian': 'Госпожа Кагуя: в любви как на войне',
      'kind': 'tv',
      'episodes': 12,
      'aired_on': '2019-01-12',
    },
  ];
  web[shikiItemUrl(_s1)] = _anime(
    _s1,
    'Госпожа Кагуя: в любви как на войне',
    'Kaguya-sama wa Kokurasetai',
    'tv',
    12,
    '2019-01-12',
  );
  web[shikiItemUrl(_s2)] = _anime(
    _s2,
    'Госпожа Кагуя 2',
    'Kaguya-sama 2',
    'tv',
    12,
    '2020-04-11',
  );
  web[shikiItemUrl(_film)] = _anime(
    _film,
    'Госпожа Кагуя: Первый поцелуй',
    'First Kiss',
    'movie',
    4,
    '2022-12-17',
  );
  web[shikiFranchiseUrl(_s1)] = {
    'nodes': [
      {
        'id': _film.id,
        'date': 1671235200,
        'name': 'Первый поцелуй',
        'kind': 'Фильм',
        'url': '$shikiBase/animes/${_film.id}',
        'year': 2022,
      },
      {
        'id': _s1.id,
        'date': 1547251200,
        'name': 'Госпожа Кагуя',
        'kind': 'TV Сериал',
        'url': '$shikiBase/animes/${_s1.id}',
        'year': 2019,
      },
      {
        'id': _s2.id,
        'date': 1586563200,
        'name': 'Госпожа Кагуя 2',
        'kind': 'TV Сериал',
        'url': '$shikiBase/animes/${_s2.id}',
        'year': 2020,
      },
      {
        'id': 99,
        'date': 1600000000,
        'name': 'Манга',
        'kind': 'Манга',
        'url': '$shikiBase/mangas/99',
        'year': 2015,
      },
      {
        'id': 98,
        'date': 1600000001,
        'name': 'Опенинг',
        'kind': 'Клип',
        'url': '$shikiBase/animes/98',
        'year': 2020,
      },
    ],
  };
  web[shikiRolesUrl(_s1)] = [
    {
      'roles': ['Main'],
      'character': {
        'id': 1,
        'name': 'Kaguya Shinomiya',
        'russian': 'Кагуя Синомия',
        'image': {'original': '/system/characters/original/1.jpg'},
      },
    },
    {
      'roles': ['Supporting'],
      'character': {
        'id': 3,
        'name': 'Chika Fujiwara',
        'russian': 'Тика Фудзивара',
        'image': {'original': '/system/characters/original/3.jpg'},
      },
    },
    {
      'roles': ['Main'],
      'character': {
        'id': 2,
        'name': 'Miyuki Shirogane',
        'russian': 'Миюки Сироганэ',
        'image': {'original': '/assets/globals/missing_original.jpg'},
      },
    },
    {
      'roles': ['Main'],
      'person': {'id': 5, 'name': 'Сэйю'},
    },
  ];
}

void main() {
  setUp(() => shikiPause = Duration.zero);

  test('characters of the same work; short part names', () async {
    final (_, v) = await newVault();
    Future<Node> make(String title, String tpl, Map<String, Object> d) async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: title,
        template: tpl,
      );
      n.data.addAll(d);
      await v.save(n);
      return n;
    }

    final old = await make('Госпожа Кагуя: в любви как на войне', 'title', {});
    final manga = await make('Кагуя — манга', 'title', {
      'franchise': 'Госпожа Кагуя',
    });
    final fresh = await make('госпожа кагуя  в любви как на войне!', 'title', {
      'franchise': 'Госпожа Кагуя',
    });
    final chika = await make('Тика', 'character', {
      'sourceId': old.id,
      'rating': 9,
    });
    final kaguya = await make('Кагуя', 'character', {
      'sourceId': manga.id,
      'role': 'Главный герой',
    });
    await make('Чужой', 'character', {});
    expect(v.sameTitles(fresh).map((t) => t.id), [old.id]);
    expect(v.workCharacters(fresh).map((c) => c.id), [kaguya.id, chika.id]);
    expect(v.workCharacters(old).map((c) => c.id), [kaguya.id, chika.id]);

    const t = 'Госпожа Кагуя: в любви как на войне';
    expect(shortPartName('$t — Первый поцелуй', [t]), 'Первый поцелуй');
    expect(shortPartName('$t OVA', [t, 'Кагуя']), 'OVA');
    expect(shortPartName(t, [t]), t);
  });

  test('parses search, details, roles and franchise', () {
    final s = FakeServices(Directory.systemTemp);
    _internet(s);
    final list = parseShikiList(s.web[shikiSearchUrl('Кагуя')]);
    expect(list.single.title, 'Госпожа Кагуя: в любви как на войне');
    expect(list.single.year, 2019);
    expect(shikiTitleKind(list.single), 'Аниме');

    final d = ShikiDetails.fromJson(s.web[shikiItemUrl(_s1)])!;
    expect(d.genres, ['Комедия', 'Романтика']);
    expect(d.studios, ['A-1 Pictures']);
    expect(d.description, 'Ученики Кагуя и Миюки — гении.\n\nВойна признаний.');
    expect(d.item.image, '$shikiBase/system/animes/original/37999.jpg');

    final roles = parseShikiRoles(s.web[shikiRolesUrl(_s1)]);
    expect(roles.map((c) => c.title), [
      'Кагуя Синомия',
      'Миюки Сироганэ',
      'Тика Фудзивара',
    ]);
    expect(roles[1].image, isNull); // "missing" picture
    expect(roles.last.main, isFalse);

    final fr = parseShikiFranchise(s.web[shikiFranchiseUrl(_s1)]);
    expect(fr.map((f) => f.ref.id), [_s1.id, _s2.id, 98, _film.id]);
    expect(fr.map((f) => f.kind), ['tv', 'tv', 'music', 'movie']);
    expect(shikiPartKind('movie'), 'Фильм');

    expect(ShikiRef.parse(_s1.key), _s1);
    expect(ShikiRef.parse('m5'), const ShikiRef(5, manga: true));
    expect(ShikiRef.parse('x'), isNull);
    final m = ShikiItem.fromJson({
      'id': 7,
      'name': 'Solo',
      'kind': 'manhwa',
      'chapters': 200,
    }, manga: true)!;
    expect(shikiTitleKind(m), 'Манхва');
    expect(m.count, 200);
    expect(parseShikiList({'error': 'x'}), isEmpty);
  });

  testWidgets('a title is filled from Shikimori: parts, characters, poster', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    _internet(services);
    final v = app.vault;
    // Watched part of season 2 by hand already, with a rated episode.
    final t = (await tester.runAsync(
      () =>
          v.createNode(NodeType.note, null, title: 'Кагуя', template: 'title'),
    ))!;
    t.data['kind'] = 'Аниме';
    t.data['genres'] = ['Школа'];
    t.titleParts = [
      TitlePart(kind: 'Сезон', count: 12),
      TitlePart(kind: 'Сезон', count: 12, rating: 9),
    ];
    t.setEpisode(14, EpisodeMark(rating: 10));
    setProgress(t, 15);
    // Kaguya is already in the notebook, under her short name as alias.
    final kaguya = (await tester.runAsync(
      () => v.createNode(
        NodeType.note,
        null,
        title: 'Кагуя-сама',
        template: 'character',
      ),
    ))!;
    kaguya.data['aliases'] = ['Кагуя Синомия'];
    await tester.runAsync(() => v.save(t));
    await tester.runAsync(() => v.save(kaguya));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Кагуя').first);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shikiButton')));
    await pumpUntil(tester, find.byKey(Key('shikiResult_${_s1.id}')));
    await tester.tap(find.byKey(Key('shikiResult_${_s1.id}')));
    await pumpUntil(tester, find.byKey(const Key('shikiApply')));

    // The opening clip is left out; the film and both seasons are offered.
    await tester.tap(find.byKey(const Key('shikiPartsMore')));
    await tester.pump();
    expect(find.byKey(const Key('shikiPart_98')), findsNothing);
    expect(find.byKey(Key('shikiPart_${_film.id}')), findsOneWidget);
    await tester.tap(find.byKey(const Key('shikiOptName')));
    await tester.pump();
    await tester.drag(find.byType(ListView).last, const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shikiOptSupporting')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('shikiApply')));
    for (var i = 0; i < 100; i++) {
      await pumpIo(tester, rounds: 10);
      if (find.byKey(const Key('shikiBusy')).evaluate().isEmpty) break;
    }
    await tester.pumpAndSettle();

    final n = v.get(t.id)!;
    expect(n.title, 'Госпожа Кагуя: в любви как на войне');
    expect(n.data['shiki'], 'a37999');
    expect(n.str('year'), '2019');
    expect(n.str('author'), 'A-1 Pictures');
    expect(n.data['genres'], ['Школа', 'Комедия', 'Романтика']);
    expect(n.data['aliases'], ['Kaguya-sama wa Kokurasetai']);
    expect(n.text, contains('Война признаний'));
    // Hand-made seasons were matched in order; the film was added.
    final parts = n.titleParts;
    expect(parts.map((p) => p.kind), ['Сезон', 'Сезон', 'Фильм']);
    expect(parts.map((p) => p.count), [12, 12, 4]);
    expect(parts[1].rating, 9);
    expect(parts[2].name, 'Госпожа Кагуя: Первый поцелуй');
    expect(parts.map((p) => p.src), ['a37999', 'a40591', 'a43608']);
    expect(progressOf(n), (done: 15, total: 28));
    expect(n.episodeMarks[14]?.rating, 10);
    expect(n.data['photoId'], isNotNull);
    expect(
      services.downloads,
      contains('$shikiBase/system/animes/original/37999.jpg'),
    );

    // Kaguya was found by her alias; the others were made.
    expect(v.get(kaguya.id)!.data['sourceId'], t.id);
    final chars = v.charactersOf(t.id);
    expect(chars.length, 3);
    final miyuki = chars.firstWhere((c) => c.title == 'Миюки Сироганэ');
    expect(miyuki.str('role'), 'Главный герой');
    expect(miyuki.data['aliases'], ['Miyuki Shirogane']);
    expect(miyuki.data['photoId'], isNull); // Shikimori had no picture
    final chika = chars.firstWhere((c) => c.title == 'Тика Фудзивара');
    expect(chika.str('role'), 'Второстепенный');
    expect(chika.data['photoId'], isNotNull);

    // The screen was reopened with the new title, and the button is gone.
    expect(find.text('Госпожа Кагуя: в любви как на войне'), findsWidgets);
    expect(find.byKey(const Key('shikiButton')), findsNothing);

    // Again: nothing is duplicated.
    var done = false;
    () async {
      final again = await loadShiki(
        services,
        parseShikiList(services.web[shikiSearchUrl('Кагуя')]).single,
      );
      await applyShiki(
        v,
        services,
        n,
        again!,
        ShikiOptions()
          ..supporting = true
          ..parts = {_s1.id, _s2.id, _film.id},
      );
      done = true;
    }();
    for (var i = 0; i < 100 && !done; i++) {
      await pumpIo(tester, rounds: 10);
    }
    expect(done, isTrue);
    expect(v.charactersOf(t.id).length, 3);
    expect(v.get(t.id)!.titleParts.length, 3);
  });

  testWidgets('no internet: a clear message, nothing changes', (tester) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    services.webError = Exception('offline');
    final t = (await tester.runAsync(
      () => app.vault.createNode(
        NodeType.note,
        null,
        title: 'Наруто',
        template: 'title',
      ),
    ))!;
    await tester.pumpAndSettle();
    await tester.tap(find.text('Наруто'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shikiButton')));
    await pumpUntil(tester, find.byKey(const Key('shikiError')));
    await tester.tap(find.text('ОТМЕНА'));
    await tester.pumpAndSettle();
    expect(app.vault.get(t.id)!.data['shiki'], isNull);
  });
}
