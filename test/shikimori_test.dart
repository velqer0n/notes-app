import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/data/profile.dart';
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
  // Details of a main hero (asked one by one).
  web[shikiCharUrl(2)] = {
    'id': 2,
    'name': 'Miyuki Shirogane',
    'russian': 'Миюки Сироганэ',
    'japanese': '白銀 御行',
    'description':
        'Президент студсовета. Влюблён в [character=1]Кагую[/character].',
    'seyu': [
      {'name': 'Makoto Furukawa', 'russian': 'Макото Фурукава'},
    ],
  };
}

void _kaguyaFranchise(FakeServices services) {
  final web = services.web;
  Map<String, Object?> node(int id, int date, String name, String kind) => {
    'id': id,
    'date': date,
    'name': name,
    'kind': kind,
    'url': '$shikiBase/animes/$id',
    'year': date == 0 ? null : 2020,
  };
  web[shikiFranchiseUrl(_s1)] = {
    'nodes': [
      ...(web[shikiFranchiseUrl(_s1)] as Map)['nodes'] as List,
      node(201, 1600000002, 'x He Wei Dao', 'реклама'),
      node(202, 1600000003, 'OVA', 'OVA'),
      node(203, 1700000000, 'Лестница во взрослую жизнь', 'tv спецвыпуск'),
      node(204, 1800000000, 'Фильм', 'Фильм'),
    ],
  };
  final fr = parseShikiFranchise(web[shikiFranchiseUrl(_s1)]);
  Map<String, Object?> a(int id, String kind, int eps, String st) => {
    'id': id,
    'name': '$id',
    'kind': kind,
    'episodes': eps,
    'status': st,
    'aired_on': st == 'anons' ? null : '2020-01-01',
  };
  web[shikiAnimesUrl(
    fr.where((f) => f.kind != 'music').map((f) => f.ref.id),
  )] = [
    a(_s1.id, 'tv', 12, 'released'),
    a(_s2.id, 'tv', 12, 'released'),
    a(_film.id, 'movie', 4, 'released'),
    a(201, 'cm', 1, 'released'),
    a(202, 'ova', 1, 'released'),
    a(203, 'tv_special', 2, 'released'),
    a(204, 'movie', 0, 'anons'),
  ];
}

void main() {
  setUp(() => shikiPause = Duration.zero);

  test('relations guessed from the links in a description', () {
    final ms = shikiMentions(
      'Младшая сестра [character=10]Кэй[/character]. '
      'Его отец — [character=11]Сироганэ-старший[/character]. '
      'Дочь [character=12]Масаюки[/character]. '
      'Бывшая ученица [character=13]Мастера[/character]. '
      '[character=14]Ишигами[/character] — его лучший друг. '
      'Сидит рядом с [character=15]Тикой[/character]. '
      'Сестра [character=10]Кэй[/character] снова.',
      self: 2,
    );
    String t(int id) => ms.firstWhere((m) => m.id == id).type;
    expect(ms.map((m) => m.id), [10, 11, 12, 13, 14, 15]);
    expect(t(10), 'sibling');
    expect(ms.first.note, 'младшая сестра');
    expect(ms.first.name, 'Кэй');
    expect(t(11), 'parent'); // his father is 11
    expect(t(12), 'parent'); // she is 12's daughter
    expect(t(13), 'mentor');
    expect(ms.firstWhere((m) => m.id == 13).former, isTrue);
    expect(t(14), 'friend');
    expect(t(15), ''); // just mentioned
  });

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

    // The anime and its manga are two notes, with characters in common.
    old.data['kind'] = 'Аниме';
    expect(v.sameTitles(fresh, kind: 'Манга'), isEmpty);
    expect(v.otherMakes(fresh, kind: 'Манга').map((t) => t.id), [old.id]);
    expect(v.sameTitles(fresh, kind: 'Фильм').map((t) => t.id), [old.id]);
    fresh.data['kind'] = 'Манга';
    expect(v.workCharacters(fresh).map((c) => c.id), contains(chika.id));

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
    // An ONA in the main story is a season (Chinese web series).
    expect(shikiPartKind('ona'), 'OVA / спешл');
    expect(shikiPartKind('ona', main: true), 'Сезон');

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

  {
    testWidgets('a title is filled from Shikimori: parts, characters, poster '
        '(in the background)', (tester) async {
      final (app, services) = await startApp(tester);
      await setupVault(tester);
      _internet(services);
      // Full-size poster for the first season only.
      services.graphql = (body) {
        final q = '${(body as Map)['query']}';
        if (!q.contains('animes(')) return null;
        // Each part's description, one request for all of them.
        if (q.contains('description')) {
          return {
            'data': {
              'animes': [
                {
                  'id': '40591',
                  'description': 'Второй сезон [b]войны[/b] признаний.',
                  'airedOn': {'year': 2020, 'month': 4, 'day': 11},
                },
              ],
            },
          };
        }
        return {
          'data': {
            'animes': [
              {
                'id': '37999',
                'poster': {
                  'originalUrl': '/uploads/poster/animes/37999/big.jpg',
                },
              },
            ],
          },
        };
      };
      final v = app.vault;
      // Watched part of season 2 by hand already, with a rated episode.
      final t = (await tester.runAsync(
        () => v.createNode(
          NodeType.note,
          null,
          title: 'Кагуя',
          template: 'title',
        ),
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
      // Both seasons are in the note already; the film is new: ticked here.
      expect(find.textContaining('уже в заметке'), findsNWidgets(2));
      await tester.tap(find.byKey(Key('shikiPart_${_film.id}')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('shikiOptName')));
      await tester.pump();
      await tester.drag(find.byType(ListView).last, const Offset(0, -600));
      await tester.pumpAndSettle();
      // Which parts get a poster is asked.
      expect(
        find.byKey(const Key('shikiPartPics_first'), skipOffstage: false),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('shikiOptSupporting')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('shikiApply')));
      // The dialog goes at once; the bar under the screen shows the work.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const Key('shikiApply')), findsNothing);
      expect(find.byKey(const Key('workBar')), findsOneWidget);
      await waitWork(tester);
      // How it ended stays in the bar until closed.
      expect(find.byKey(const Key('workClose')), findsOneWidget);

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
      expect(parts[1].about, 'Второй сезон войны признаний.');
      expect(parts[0].about, '');
      expect(parts[2].name, 'Госпожа Кагуя: Первый поцелуй');
      expect(parts.map((p) => p.src), ['a37999', 'a40591', 'a43608']);
      expect(progressOf(n), (done: 15, total: 28));
      expect(n.episodeMarks[14]?.rating, 10);
      expect(n.data['photoId'], isNotNull);
      // The title's own season reuses its poster.
      expect(parts[0].poster, n.data['photoId']);
      expect(
        services.downloads,
        contains('$shikiBase/uploads/poster/animes/37999/big.jpg'),
      );
      // The small picture is only fetched for the search list's thumbnail.
      expect(
        services.downloadTargets['$shikiBase/system/animes/original/37999.jpg'],
        anyOf(isNull, contains('/web_pics/')),
      );
      expect(services.posted, isNotEmpty);

      // Kaguya was found by her alias; the others were made.
      expect(v.get(kaguya.id)!.data['sourceId'], t.id);
      final chars = v.charactersOf(t.id);
      expect(chars.length, 3);
      final miyuki = chars.firstWhere((c) => c.title == 'Миюки Сироганэ');
      expect(miyuki.str('role'), 'Главный герой');
      expect(miyuki.data['aliases'], ['Miyuki Shirogane', '白銀 御行']);
      expect(miyuki.data['photoId'], isNull); // Shikimori had no picture
      // Main heroes get details by default: description, voice, names.
      expect(miyuki.text, 'Президент студсовета. Влюблён в Кагую.');
      // The link in his description became a relation.
      expect(v.hasRelation(miyuki, 'partner', v.get(kaguya.id)!), isTrue);
      expect(
        miyuki.profile.map((p) => p.value),
        containsAll(['Макото Фурукава', '白銀 御行']),
      );
      final chika = chars.firstWhere((c) => c.title == 'Тика Фудзивара');
      expect(chika.str('role'), 'Второстепенный');
      expect(chika.data['photoId'], isNotNull);

      // Its characters came into the folder: the title is pinned on top.
      expect(v.get(t.id)!.pinned, isTrue);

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

      // Posters for the first season only: the others are left without.
      Future<void> fill(PartPics pics) async {
        n.titleParts = [for (final p in n.titleParts) p..poster = ''];
        var ready = false;
        () async {
          final b = await loadShiki(
            services,
            parseShikiList(services.web[shikiSearchUrl('Кагуя')]).single,
          );
          await applyShiki(
            v,
            services,
            n,
            b!,
            ShikiOptions()
              ..main = false
              ..partPics = pics
              ..parts = {_s1.id, _s2.id, _film.id},
          );
          ready = true;
        }();
        for (var i = 0; i < 100 && !ready; i++) {
          await pumpIo(tester, rounds: 10);
        }
        await waitWork(tester);
      }

      await fill(PartPics.first);
      expect(n.titleParts.map((p) => p.poster.isNotEmpty), [
        true,
        false,
        false,
      ]);
      expect(n.titleParts.map((p) => p.noPoster), [false, true, true]);
      await fill(PartPics.none);
      expect(n.titleParts.every((p) => p.poster.isEmpty), isTrue);
      expect(v.get(t.id)!.pinned, isTrue); // not unpinned the second time
    });
  }

  test('which parts get a poster', () {
    final parts = [
      TitlePart(id: 'o', kind: 'OVA / спешл', count: 1),
      TitlePart(id: 'a', count: 12),
      TitlePart(id: 'f', kind: 'Фильм', count: 1),
      TitlePart(id: 'b', count: 12),
    ];
    expect(PartPics.all.of(parts), {'o', 'a', 'f', 'b'});
    expect(PartPics.main.of(parts), {'a', 'f', 'b'});
    expect(PartPics.first.of(parts), {'a'});
    expect(PartPics.none.of(parts), isEmpty);
    // The last choice is kept for next time.
    final o = ShikiOptions()
      ..useDefaults((ShikiOptions()..partPics = PartPics.first).defaults);
    expect(o.partPics, PartPics.first);
  });

  testWidgets('franchise: episodes shown, only the story checked', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    _internet(services);
    _kaguyaFranchise(services);
    final t = (await tester.runAsync(
      () => app.vault.createNode(
        NodeType.note,
        null,
        title: 'Кагуя',
        template: 'title',
      ),
    ))!;
    await tester.pumpAndSettle();
    await tester.tap(find.text('Кагуя').first);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shikiButton')));
    await pumpUntil(tester, find.byKey(Key('shikiResult_${_s1.id}')));
    await tester.tap(find.byKey(Key('shikiResult_${_s1.id}')));
    await pumpUntil(tester, find.byKey(const Key('shikiApply')));
    expect(t.id, isNotEmpty);

    // 12 + 12 + 4 + 2: seasons, the film and the TV special.
    expect(find.text('Будет частей: 4 · 30 эп.'), findsOneWidget);
    tester.view.physicalSize = const Size(1080, 6000);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pump();
    await tester.tap(find.byKey(const Key('shikiPartsMore')));
    await tester.pump();
    bool checked(int id) => find
        .descendant(
          of: find.byKey(Key('shikiPart_$id')),
          matching: find.byIcon(Icons.check_box),
        )
        .evaluate()
        .isNotEmpty;
    for (final id in [_s1.id, _s2.id, _film.id, 203]) {
      expect(checked(id), isTrue, reason: '$id');
    }
    for (final id in [201, 202, 204]) {
      expect(checked(id), isFalse, reason: '$id');
    }
    expect(find.text('ТВ-спецвыпуск · 2020 · 2 эп.'), findsOneWidget);
    expect(find.text('Реклама · 2020 · 1 эп.'), findsOneWidget);
    expect(find.text('Анонсы — ещё не вышли'), findsOneWidget);
    expect(find.text('Фильм · 2020 · 4 эп.'), findsOneWidget);
  });

  testWidgets('another film in the graph: listed apart, not ticked', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    _internet(services);
    _kaguyaFranchise(services);
    // Shikimori links one more film, only by «прочее».
    final fr = services.web[shikiFranchiseUrl(_s1)] as Map;
    final nodes = [
      ...fr['nodes'] as List,
      {
        'id': 205,
        'date': 1900000000,
        'name': 'Дитя погоды',
        'kind': 'Фильм',
        'url': '$shikiBase/animes/205',
        'year': 2019,
      },
    ];
    services.web[shikiFranchiseUrl(_s1)] = {
      'nodes': nodes,
      'links': [
        for (final n in nodes)
          if (n['id'] != _s1.id && n['id'] != 205)
            {'source_id': _s1.id, 'target_id': n['id'], 'relation': 'sequel'},
        {'source_id': _s1.id, 'target_id': 205, 'relation': 'other'},
      ],
    };
    final ids = parseShikiFranchise(services.web[shikiFranchiseUrl(_s1)])
        .where((f) => f.kind != 'music')
        .map((f) => f.ref.id);
    final old = parseShikiFranchise(fr)
        .where((f) => f.kind != 'music')
        .map((f) => f.ref.id);
    services.web[shikiAnimesUrl(ids)] = [
      ...services.web[shikiAnimesUrl(old)] as List,
      {
        'id': 205,
        'name': '205',
        'kind': 'movie',
        'episodes': 1,
        'status': 'released',
        'aired_on': '2019-07-19',
      },
    ];
    await tester.runAsync(
      () => app.vault.createNode(
        NodeType.note,
        null,
        title: 'Кагуя',
        template: 'title',
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Кагуя').first);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shikiButton')));
    await pumpUntil(tester, find.byKey(Key('shikiResult_${_s1.id}')));
    await tester.tap(find.byKey(Key('shikiResult_${_s1.id}')));
    await pumpUntil(tester, find.byKey(const Key('shikiApply')));
    // The same as without it: seasons, the film and the TV special.
    expect(find.text('Будет частей: 4 · 30 эп.'), findsOneWidget);
    tester.view.physicalSize = const Size(1080, 6000);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pump();
    // Folded into one line: shown when asked.
    expect(find.byKey(const Key('shikiApart')), findsOneWidget);
    expect(find.byKey(const Key('shikiPart_205')), findsNothing);
    await tester.tap(find.byKey(const Key('shikiApart')));
    await tester.pump();
    expect(find.byKey(const Key('shikiPart_205')), findsOneWidget);
    expect(find.textContaining('null'), findsNothing);
    await tester.tap(find.byKey(const Key('shikiApart')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('shikiPartsMore')));
    await tester.pump();
    expect(
      find.text('Похоже, другой тайтл (связан рекламой или камео)'),
      findsOneWidget,
    );
    final row = find.byKey(const Key('shikiPart_205'));
    expect(row, findsOneWidget);
    expect(
      find.descendant(of: row, matching: find.byIcon(Icons.check_box)),
      findsNothing,
    );
    // Still one tap to take it in.
    await tester.tap(row);
    await tester.pump();
    expect(find.text('Будет частей: 5 · 31 эп.'), findsOneWidget);
    // Its characters are being loaded: let that finish.
    for (var i = 0; i < 5; i++) {
      await pumpIo(tester);
      await tester.pump(const Duration(seconds: 1));
    }
  });

  testWidgets('a title with a season: it stays, nothing new is ticked', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    _internet(services);
    _kaguyaFranchise(services);
    final v = app.vault;
    final t = (await tester.runAsync(
      () =>
          v.createNode(NodeType.note, null, title: 'Кагуя', template: 'title'),
    ))!;
    t.data['kind'] = 'Аниме';
    applyParts(t, [TitlePart(kind: 'Сезон', count: 12, rating: 9)]);
    final mine = t.titleParts.single.id;
    await tester.runAsync(() => v.save(t));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Кагуя').first);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shikiButton')));
    await pumpUntil(tester, find.byKey(Key('shikiResult_${_s1.id}')));
    await tester.tap(find.byKey(Key('shikiResult_${_s1.id}')));
    await pumpUntil(tester, find.byKey(const Key('shikiApply')));
    tester.view.physicalSize = const Size(1080, 6000);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pump();

    expect(find.byKey(const Key('shikiHave')), findsOneWidget);
    expect(find.text('Уже в заметке — 1'), findsOneWidget);
    expect(
      find.text('Новых частей не добавится · ваши 1 остаются'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('shikiOptSeasons')));
    await tester.pump();
    expect(find.textContaining('Добавится: '), findsOneWidget);

    // One by one: the season in the note can't be unticked.
    await tester.tap(find.byKey(const Key('shikiPartsMore')));
    await tester.pump();
    expect(find.textContaining('уже в заметке'), findsOneWidget);
    await tester.tap(find.byKey(Key('shikiPart_${_s1.id}')));
    await tester.pump();
    expect(find.textContaining('уже в заметке'), findsOneWidget);

    await tester.tap(find.byKey(const Key('shikiApply')));
    await waitWork(tester);
    // Asked once, so the line in the shade is seen.
    expect(services.permissionAsks, 1);
    // Shikimori had only small posters for some parts and AniList had none
    // (not answered here): it says so, and offers the big ones later.
    expect(services.posted.map((b) => '$b'), anyElement(contains('idMal_in')));
    expect(find.textContaining('маленьких постеров'), findsOneWidget);
    expect(find.text('ЗАМЕНИТЬ НА БОЛЬШИЕ'), findsOneWidget);
    final parts = v.get(t.id)!.titleParts;
    expect(parts.length, 4);
    final first = parts.firstWhere((p) => p.id == mine);
    expect(first.rating, 9);
    expect(first.src, _s1.key);
    // The TV special is main story, though its kind is «OVA / спешл».
    final special = parts.firstWhere((p) => p.src.endsWith('203'));
    expect(special.extra, isFalse);
    // The ticks used are the defaults next time.
    expect(v.settings.shikiDefaults['main'], isTrue);
  });

  test('own default ticks: kept in settings, used by the dialog', () {
    final o = ShikiOptions()
      ..main = false
      ..charDetails = 'none'
      ..supportingLimit = 100;
    final s = AppSettings.fromJson(
      const AppSettings().copyWith(shikiDefaults: o.defaults).toJson(),
    );
    final n = ShikiOptions()..useDefaults(s.shikiDefaults);
    expect(n.main, isFalse);
    expect(n.charDetails, 'none');
    expect(n.supportingLimit, 100);
    expect(n.charSeyu, isTrue);
  });

  testWidgets('parts did not load: said so, «Повторить» brings them', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    _internet(services);
    _kaguyaFranchise(services);
    services.failUrls.addAll(shikiTries(shikiFranchiseUrl(_s1)));
    await tester.runAsync(
      () => app.vault.createNode(
        NodeType.note,
        null,
        title: 'Кагуя',
        template: 'title',
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Кагуя').first);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shikiButton')));
    await pumpUntil(tester, find.byKey(Key('shikiResult_${_s1.id}')));
    await tester.tap(find.byKey(Key('shikiResult_${_s1.id}')));
    await pumpUntil(tester, find.byKey(const Key('shikiApply')));
    expect(find.byKey(const Key('shikiPartsFailed')), findsOneWidget);
    expect(find.text('Сезоны и фильмы не загрузились'), findsOneWidget);
    services.failUrls.clear();
    await tester.tap(find.byKey(const Key('shikiPartsRetry')));
    await pumpUntil(tester, find.text('Будет частей: 4 · 30 эп.'));
    expect(find.byKey(const Key('shikiPartsFailed')), findsNothing);
    for (var i = 0; i < 5; i++) {
      await pumpIo(tester);
      await tester.pump(const Duration(seconds: 1));
    }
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
    // A screen of its own now: closed by its back button.
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(app.vault.get(t.id)!.data['shiki'], isNull);
  });

  test('franchise: all loaded, another film told apart, Naruto films kept', () {
    Map<String, Object> node(int id, String kind, String name, int year) => {
      'id': id,
      'date': year * 1000,
      'name': name,
      'url': '/animes/$id',
      'kind': kind,
      'year': year,
    };
    final json = {
      'current_id': 1,
      'nodes': [
        node(1, 'movie', 'Твоё имя', 2016),
        node(2, 'cm', 'x Suntory', 2016),
        node(3, 'movie', 'Дитя погоды', 2019),
        node(4, 'special', 'Твоё имя: спешл', 2017),
        node(5, 'cm', 'Дитя погоды: Рекламные ролики', 2019),
      ],
      'links': [
        {'source_id': 1, 'target_id': 2, 'relation': 'other'},
        {'source_id': 2, 'target_id': 3, 'relation': 'other'},
        {'source_id': 3, 'target_id': 1, 'relation': 'character'},
        {'source_id': 1, 'target_id': 4, 'relation': 'side_story'},
        {'source_id': 3, 'target_id': 5, 'relation': 'other'},
      ],
    };
    // Everything is loaded, as before…
    expect(parseShikiFranchise(json), hasLength(5));
    // …but the other film and its adverts are told apart; its own advert
    // and special are not.
    expect(shikiApartIds(json, 1), {3, 5});
    // From the other film it is the other way round.
    expect(shikiApartIds(json, 3), {1, 4});
    // Naruto's films: linked loosely, but named alike — one story.
    final naruto = {
      'nodes': [
        node(10, 'tv', 'Наруто', 2002),
        node(11, 'movie', 'Наруто 1: Махач на снежной принцессе', 2004),
        node(12, 'ova', 'Наруто: Найти красный клевер', 2003),
      ],
      'links': [
        {'source_id': 10, 'target_id': 11, 'relation': 'other'},
        {'source_id': 10, 'target_id': 12, 'relation': 'side_story'},
      ],
    };
    expect(shikiApartIds(naruto, 10), isEmpty);
  });

  test('live Shikimori graphs: Your Name and Naruto', () {
    // Saved answers of shikimori.io (Dec 2026) for /animes/ID/franchise.
    Object? live(int id) => jsonDecode(
      File('test/fixtures/shiki_franchise_$id.json').readAsStringSync(),
    );
    String names(Object? j, Set<int> ids) => [
      for (final n in (j as Map)['nodes'] as List)
        if (ids.contains(n['id'])) n['name'],
    ].join(' | ');
    final yourName = live(32281);
    // The other film and its adverts (linked to Your Name directly, too).
    expect(
      names(yourName, shikiApartIds(yourName, 32281)),
      'Дитя погоды | Дитя погоды: Рекламные ролики',
    );
    final naruto = live(20);
    // Films, specials, Boruto stay; only Ninku (a crossover) is apart.
    expect(
      names(naruto, shikiApartIds(naruto, 20)),
      'Нинку: Спецвыпуск | Нинку. Фильм | Нинку',
    );
  });
}
