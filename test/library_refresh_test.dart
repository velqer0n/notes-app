import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/core/image_size.dart';
import 'package:notty/data/kitsu.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/library_refresh.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/poster_offers.dart';
import 'package:notty/ui/shikimori_import.dart';

import 'fakes.dart';
import 'helpers.dart';

/// A PNG header saying [w]×[h]: enough for the size check.
List<int> _png(int w, int h) => [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, //
  (w >> 24) & 255, (w >> 16) & 255, (w >> 8) & 255, w & 255, //
  (h >> 24) & 255, (h >> 16) & 255, (h >> 8) & 255, h & 255, //
  8, 6, 0, 0, 0, 0, 0, 0,
];

/// Pictures as wide as the number in their name ("…/w700.png").
class _Sized extends FakeServices {
  _Sized(super.root);

  @override
  Future<void> download(
    String url,
    File target, {
    void Function(int received, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    downloads.add(url);
    final w = int.parse(RegExp(r'w(\d+)').firstMatch(url)!.group(1)!);
    await target.writeAsBytes(_png(w, w * 10 ~/ 7));
  }
}

/// Shikimori's pictures do not come the first time (a cutting line).
class _CutOnce extends _Sized {
  _CutOnce(super.root);
  final _tried = <String>{};

  @override
  Future<void> download(
    String url,
    File target, {
    void Function(int received, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    if (url.contains('shikimori') && _tried.add(url)) {
      downloads.add(url);
      throw const SocketException('cut');
    }
    await super.download(url, target);
  }
}

/// «Заменить» on every poster waiting for a yes.
Future<void> _takeAll(Vault v) async {
  for (final t in v.allNotes()) {
    for (final o in posterOffers(t)) {
      await acceptPosterOffer(v, t, o);
    }
  }
}

void main() {
  setUp(() => shikiPause = Duration.zero);

  test('new seasons and extras are added; the first time only the newer '
      'main story and announcements, old extras left out stay out', () async {
    final (_, v) = await newVault();
    final s = FakeServices(await tempDir());
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Аватар короля',
      template: 'title',
    );
    t.data['shiki'] = 'a33926';
    t.titleParts = [
      TitlePart(kind: 'Сезон', count: 12, src: 'a33926', rating: 9),
      TitlePart(kind: 'Фильм', count: 1, src: 'a40080'),
      TitlePart(kind: 'Сезон', count: 12, src: 'a37932'),
      TitlePart(kind: 'OVA / спешл', count: 12, src: 'a60513'),
    ];
    await v.save(t);
    final graph = jsonDecode(jsonEncode(jsonFixture(33926))) as Map;
    s.web[shikiFranchiseUrl(const ShikiRef(33926))] = graph;
    s.graphql = (body) => {
      'data': {
        'animes': [
          {'id': '49559', 'kind': 'ona', 'status': 'released', 'episodes': 12},
          {
            'id': '62244',
            'kind': 'ona',
            'status': 'anons',
            'airedOn': {'year': 2027, 'month': 3},
          },
          {'id': '64735', 'kind': 'ona', 'status': 'released', 'episodes': 6},
          {'id': '99999', 'kind': 'ova', 'status': 'released', 'episodes': 1},
        ],
      },
    };
    final r = await refreshLibrary(v, s);
    var p = v.get(t.id)!.titleParts;
    expect(p.map((x) => x.src), [
      'a33926',
      'a40080',
      'a37932',
      'a49559',
      'a60513',
      'a62244',
    ]);
    // The third season a season, the fourth an announcement of one.
    expect(p[3].kind, 'Сезон');
    expect(p[3].extra, isFalse);
    expect(p[3].count, 12);
    expect(p[5].soon, isTrue);
    expect(p[5].extra, isFalse);
    expect(p[5].expected, 'в марте 2027');
    expect(p[0].rating, 9);
    expect(r.added, 2);
    expect(r.summary, contains('новых сезонов и допов: 2'));
    final (_, lines) = r.changes[t.id]!;
    expect(lines, anyElement(contains('добавлен')));
    expect(lines, anyElement(contains('анонс')));

    // Again: nothing new.
    final again = await refreshLibrary(v, s);
    expect(again.added, 0);
    expect(v.get(t.id)!.titleParts, hasLength(6));

    // Shikimori adds a special: it comes in, as an extra.
    (graph['nodes'] as List).add({
      'id': 99999,
      'date': 1790000000,
      'name': 'Аватар короля: Спешл',
      'url': '//shikimori.io/animes/99999-x',
      'year': 2026,
      'kind': 'OVA',
    });
    // Looked for once a week: the same day, not asked again.
    expect((await refreshLibrary(v, s)).added, 0);
    final later = v.get(t.id)!;
    later.data['shikiSeenAt'] = DateTime.now()
        .subtract(const Duration(days: 8))
        .toIso8601String();
    await v.save(later);
    final third = await refreshLibrary(v, s);
    p = v.get(t.id)!.titleParts;
    expect(third.added, 1);
    // In Shikimori's order: before the announcement that comes later.
    expect(p.map((x) => x.src).skip(5), ['a99999', 'a62244']);
    expect(p[5].extra, isTrue);
    expect(p[5].name, 'Спешл');

    // Deleted by hand: the update does not bring it back, though it is not
    // among what was seen before.
    Future<int> again3() async {
      final note = v.get(t.id)!;
      note.data
        ..['shikiSeen'] = [
          for (final x in note.data['shikiSeen'] as List)
            if (x != 99999) x,
        ]
        ..['shikiSeenAt'] = '2020-01-01T00:00:00.000';
      await v.save(note);
      return (await refreshLibrary(v, s)).added;
    }

    removeParts(v.get(t.id)!, {p[5].id});
    expect(await again3(), 0);
    expect(v.get(t.id)!.titleParts, hasLength(6));
    // Ticked again in the window: not held back any more.
    keepParts(v.get(t.id)!, {'a99999'});
    expect(await again3(), 1);
  });

  test('the library is brought up to date; what is yours stays', () async {
    final (_, v) = await newVault();
    final tmp = await tempDir();
    final s = FakeServices(tmp);
    // Avatar of the King as the list import left it: every part an ONA,
    // so an extra; the fourth season announced; one part marked by hand.
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Аватар короля',
      template: 'title',
    );
    t.data['shiki'] = 'a33926';
    final own = File('${tmp.path}/mine.jpg')..writeAsBytesSync([1, 2, 3]);
    final mine = await v.addFileAttachment(
      t,
      own,
      kind: AttachmentKind.image,
      name: 'моё.jpg',
    );
    t.titleParts = [
      TitlePart(kind: 'OVA / спешл', count: 12, src: 'a33926', poster: mine.id),
      TitlePart(kind: 'Фильм', count: 1, src: 'a40080', rating: 8),
      TitlePart(kind: 'OVA / спешл', count: 12, src: 'a37932', note: 'моё'),
      TitlePart(kind: 'OVA / спешл', count: 12, src: 'a60513'),
      TitlePart(kind: 'OVA / спешл', src: 'a62244', soon: true),
      TitlePart(kind: 'OVA / спешл', count: 17, src: 'a49559', extraSet: true),
    ];
    t.gallery = [mine.id];
    await v.save(t);
    s.web[shikiFranchiseUrl(const ShikiRef(33926))] = jsonFixture(33926);
    s.graphql = (body) => {
      'data': {
        'animes': [
          {
            'id': '37932',
            'kind': 'ona',
            'status': 'released',
            'episodes': 12,
            'description': 'Близится [b]чемпионат[/b].',
            'airedOn': {'year': 2020, 'month': 9, 'day': 25},
            'poster': {'originalUrl': '/uploads/poster/animes/37932/a.jpg'},
          },
          {
            'id': '62244',
            'status': 'anons',
            'description': 'Четвёртый сезон.',
            'airedOn': {'year': 2027, 'month': 3},
          },
          {
            'id': '33926',
            'kind': 'ona',
            'status': 'released',
            'episodes': 12,
            'poster': {'originalUrl': '/uploads/poster/animes/33926/b.jpg'},
          },
        ],
      },
    };
    final r = await refreshLibrary(v, s);
    final n = v.get(t.id)!;
    final p = n.titleParts;
    // Seasons by the sequel chain; the mini-theatre stays an extra, the
    // part marked by hand keeps its tick, the announcement waits.
    expect(p.map((x) => x.extra), [false, false, false, true, true, true]);
    // Web seasons of the main story are seasons, not «OVA / спешл».
    expect(p[0].kind, 'Сезон');
    expect(p[2].kind, 'Сезон');
    expect(p[5].kind, 'OVA / спешл');
    expect(p[2].about, 'Близится чемпионат.');
    expect(p[2].note, 'моё');
    expect(p[1].rating, 8);
    expect(p[4].soon, isTrue);
    expect(p[4].expected, 'в марте 2027');
    // Your own picture stays the part's poster; a missing one is fetched.
    expect(p[0].poster, mine.id);
    expect(p[2].poster, isNotEmpty);
    // The title's poster was too small (3 bytes, no size): kept as is.
    expect(n.gallery.first, mine.id);
    expect(r.titles, 1);
    expect(r.about, greaterThanOrEqualTo(1));
    expect(r.extras, 2);
    expect(r.summary, contains('сезонов и допов разложено: 2'));
    // Title by title, what changed.
    final (name, lines) = r.changes[t.id]!;
    expect(name, n.displayTitle);
    expect(lines, anyElement(contains('описание')));
    expect(lines, anyElement(contains('в основную историю')));
    expect(lines, anyElement(contains('теперь «Сезон»')));

    // Again: nothing more to do.
    final again = await refreshLibrary(v, s);
    expect(again.extras, 0);
    expect(again.about, 0);
    expect(again.changes, isEmpty);
  });

  test('a single film gets its card with the title\'s poster', () async {
    final (_, v) = await newVault();
    final tmp = await tempDir();
    final s = FakeServices(tmp);
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Тоннель в лето',
      template: 'title',
    );
    t.data['shiki'] = 'a51020';
    t.data['year'] = '2022';
    await v.save(t);
    s.graphql = (_) => {
      'data': {
        'animes': [
          {
            'id': '51020',
            'status': 'released',
            'kind': 'movie',
            'episodes': 1,
            'description': 'Тоннель исполняет желания.',
            'poster': {'originalUrl': '/uploads/poster/animes/51020/a.jpg'},
          },
        ],
      },
    };
    final r = await refreshLibrary(v, s);
    final n = v.get(t.id)!;
    final p = n.titleParts.single;
    expect(p.kind, 'Фильм');
    expect(p.count, 1);
    expect(p.year, '2022');
    expect(p.about, 'Тоннель исполняет желания.');
    // One picture for both: the title's poster.
    expect(n.gallery, hasLength(1));
    expect(p.poster, n.gallery.first);
    expect(s.downloads, hasLength(1));
    expect(r.cards, 1);
  });

  test('AniList\'s smaller copy gives way to Shikimori\'s original; an old '
      'one kept as full-size too, once, when Shikimori\'s is wider', () async {
    final (_, v) = await newVault();
    final s = _Sized(await tempDir());
    Future<Node> title(String shiki, String file, int mark) async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: shiki,
        template: 'title',
      );
      t.data['shiki'] = shiki;
      final f = File('${(await tempDir()).path}/$file.png')
        ..writeAsBytesSync(_png(460, 650));
      final a = await v.addFileAttachment(
        t,
        f,
        kind: AttachmentKind.image,
        name: 'Постер.png',
      );
      t.gallery = [a.id];
      noteShikiPic(
        t,
        a.id,
        mark == 1,
        src: mark == 2 ? PosterSource.anilist : PosterSource.shiki,
      );
      await v.save(t);
      return t;
    }

    final ani = await title('a1', 'w460', 2);
    final old = await title('a2', 'w460', 1);
    final same = await title('a3', 'w460', 1);
    s.graphql = (_) => {
      'data': {
        'animes': [
          for (final (id, w) in [(1, 700), (2, 700), (3, 426)])
            {
              'id': '$id',
              'status': 'released',
              'kind': 'tv',
              'episodes': 12,
              'poster': {'originalUrl': '/uploads/poster/animes/$id/w$w.png'},
            },
        ],
      },
    };
    await refreshLibrary(v, s);
    // A poster there waits beside the new one; «Заменить» on all.
    await _takeAll(v);
    Future<int> width(Node t) async =>
        imageSize(await v.readAttachment(v.get(t.id)!.gallery.first))!.$1;
    expect(await width(ani), 700);
    expect(await width(old), 700);
    // Shikimori's own is no wider: the one there stays, and is not asked
    // again next time.
    expect(await width(same), 460);
    expect(v.get(same.id)!.attachments, hasLength(1));
    s.downloads.clear();
    await refreshLibrary(v, s);
    expect(s.downloads, isEmpty);
  });

  test('AniList stands in when Shikimori\'s poster does not come; at the end '
      'Shikimori\'s full-size one replaces it; the title\'s own part shares '
      'the title\'s poster, no copy', () async {
    final (_, v) = await newVault();
    final s = _CutOnce(await tempDir());
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Сердцу хочется кричать',
      template: 'title',
    );
    t.data['shiki'] = 'a5';
    t.titleParts = [TitlePart(kind: 'Фильм', count: 1, src: 'a5')];
    await v.save(t);
    s.graphql = (body) => '$body'.contains('coverImage')
        ? {
            'data': {
              'Page': {
                'media': [
                  {
                    'idMal': 5,
                    'coverImage': {
                      'extraLarge': 'https://s4.anilist.co/w460.png',
                    },
                  },
                ],
              },
            },
          }
        : {
            'data': {
              'animes': [
                {
                  'id': '5',
                  'status': 'released',
                  'kind': 'movie',
                  'episodes': 1,
                  'poster': {
                    'originalUrl': '/uploads/poster/animes/5/w700.png',
                  },
                },
              ],
            },
          };
    final r = await refreshLibrary(v, s);
    expect(posterOffers(v.get(t.id)!), hasLength(1));
    await _takeAll(v);
    final n = v.get(t.id)!;
    final poster = n.gallery.single;
    expect(imageSize(await v.readAttachment(poster))!.$1, 700);
    expect(n.titleParts.single.poster, poster);
    expect(n.attachments, hasLength(1));
    expect(r.changes[t.id]!.$2, anyElement(contains('в полном размере')));
  });

  test('Kitsu first: AniList\'s copy gives way to Kitsu\'s at the end, '
      'Shikimori is not asked; next time nothing is downloaded', () async {
    posterSources = const [
      PosterSource.kitsu,
      PosterSource.anilist,
      PosterSource.shiki,
    ];
    addTearDown(() => posterSources = PosterSource.values);
    resetShikiPictures();
    final (_, v) = await newVault();
    final s = _Sized(await tempDir());
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Сердцу хочется кричать',
      template: 'title',
    );
    t.data['shiki'] = 'a5';
    final f = File('${(await tempDir()).path}/w460.png')
      ..writeAsBytesSync(_png(460, 650));
    final a = await v.addFileAttachment(
      t,
      f,
      kind: AttachmentKind.image,
      name: 'Постер.png',
    );
    t.gallery = [a.id];
    noteShikiPic(t, a.id, false, src: PosterSource.anilist);
    await v.save(t);
    s.web[kitsuMappingUrl(5)] = {
      'included': [
        {
          'attributes': {
            'posterImage': {'original': 'https://media.kitsu.app/w550.png'},
          },
        },
      ],
    };
    s.graphql = (_) => {
      'data': {
        'animes': [
          {
            'id': '5',
            'status': 'released',
            'kind': 'movie',
            'episodes': 1,
            'poster': {'originalUrl': '/uploads/poster/animes/5/w700.png'},
          },
        ],
      },
    };
    final r = await refreshLibrary(v, s);
    await _takeAll(v);
    final n = v.get(t.id)!;
    expect(imageSize(await v.readAttachment(n.gallery.first))!.$1, 550);
    expect(shikiPicSrc(n, n.gallery.first), PosterSource.kitsu);
    expect(n.attachments.where((x) => x.id == a.id), isEmpty);
    expect(s.downloads.where((u) => u.contains('animes/5')), isEmpty);
    expect(r.changes[t.id]!.$2, anyElement(contains('постер с Kitsu')));
    s.downloads.clear();
    await refreshLibrary(v, s);
    expect(s.downloads, isEmpty);
  });

  test('«Заменить на большие» by hand tries a poster that missed today; '
      'the update on its own waits a day', () async {
    resetShikiPictures();
    final (_, v) = await newVault();
    final s = _Sized(await tempDir());
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Сердцу хочется кричать',
      template: 'title',
    );
    t.data['shiki'] = 'a5';
    final f = File('${(await tempDir()).path}/w460.png')
      ..writeAsBytesSync(_png(460, 650));
    final a = await v.addFileAttachment(
      t,
      f,
      kind: AttachmentKind.image,
      name: 'Постер.png',
    );
    t.gallery = [a.id];
    // AniList's copy stood in; Shikimori's was tried just now and missed.
    noteShikiPic(t, a.id, false, src: PosterSource.anilist);
    t.data['shikiLateAt'] = {a.id: DateTime.now().toIso8601String()};
    await v.save(t);
    s.graphql = (_) => {
      'data': {
        'animes': [
          {
            'id': '5',
            'status': 'released',
            'kind': 'movie',
            'episodes': 1,
            'poster': {'originalUrl': '/uploads/poster/animes/5/w700.png'},
          },
        ],
      },
    };
    await refreshLibrary(v, s);
    expect(s.downloads.where((u) => u.contains('animes/5')), isEmpty);
    await refreshLibrary(v, s, force: true);
    expect(s.downloads.where((u) => u.contains('animes/5')), isNotEmpty);
    expect(posterOffers(v.get(t.id)!), hasLength(1));
  });

  test('stopped: says how far it got, not «всё уже на месте»', () {
    final r = LibraryReport()
      ..total = 7
      ..reached = 3
      ..stopped = true;
    expect(r.summary, 'Остановлено на 3 из 7 — изменений пока нет');
    r.posters = 2;
    r.titles = 1;
    expect(r.summary, startsWith('Остановлено на 3 из 7. Обновлено в 1'));
  });

  test('a franchise kept as one list is left as it is', () async {
    final (_, v) = await newVault();
    final tmp = await tempDir();
    final s = FakeServices(tmp);
    final t = await v.createNode(NodeType.note, null, template: 'title');
    t.data['shiki'] = 'a1';
    t.data['count'] = 48;
    await v.save(t);
    s.graphql = (_) => {
      'data': {
        'animes': [
          {'id': '1', 'status': 'released', 'kind': 'tv', 'episodes': 24},
        ],
      },
    };
    final r = await refreshLibrary(v, s);
    expect(v.get(t.id)!.hasParts, isFalse);
    expect(r.cards, 0);
  });

  test('offline: says so, changes nothing', () async {
    final (_, v) = await newVault();
    final tmp = await tempDir();
    final s = FakeServices(tmp);
    final t = await v.createNode(NodeType.note, null, template: 'title');
    t.data['shiki'] = 'a1';
    await v.save(t);
    s.graphql = (_) => throw const SocketException('нет сети');
    final r = await refreshLibrary(v, s);
    expect(r.offline, isTrue);
    expect(r.summary, contains('проверьте интернет'));
  });

  testWidgets('a folder is refreshed alone, from its menu', (tester) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final asked = <String>[];
    services.graphql = (body) {
      asked.add(jsonEncode(body));
      return {
        'data': {'animes': []},
      };
    };
    await tester.runAsync(() async {
      final f = await v.createNode(NodeType.folder, null, title: 'Сёнен');
      for (final (title, id, folder) in [
        ('Наруто', 'a20', f.id),
        ('Тетрадь смерти', 'a1535', null),
      ]) {
        final t = await v.createNode(
          NodeType.note,
          folder,
          title: title,
          template: 'title',
        );
        t.data['shiki'] = id;
        await v.save(t);
      }
      await v.createNode(NodeType.folder, null, title: 'Пусто');
    });
    await pumpIo(tester);
    await tester.pumpAndSettle();
    // A folder without anime from Shikimori does not offer it.
    await tester.longPress(find.text('Пусто'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('action_shikiRefresh')), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Сёнен'));
    await tester.pumpAndSettle();
    final item = find.byKey(const Key('action_shikiRefresh'));
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    await tester.tap(item);
    await tester.pump();
    // In the background: the bar shows it, its «ИТОГ» opens the report.
    expect(find.byKey(const Key('workBar')), findsOneWidget);
    await waitWork(tester);
    await tester.tap(find.byKey(const Key('workAction')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('libraryReport')), findsOneWidget);
    // Only the folder's anime went out.
    expect(asked.join(), contains('20'));
    expect(asked.join(), isNot(contains('1535')));
  });
}

Object? jsonFixture(int id) => jsonDecode(
  File('test/fixtures/shiki_franchise_$id.json').readAsStringSync(),
);
