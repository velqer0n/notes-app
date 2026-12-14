import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/title_faces.dart';
import 'package:notty/data/title_info.dart';
import 'package:notty/data/title_sources.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/shikimori_import.dart' show shikiPause, shikiInBar;

import 'fakes.dart';

const _ficbook = '''
<html><head>
<meta property="og:title" content="Тёплый чай">
<meta property="og:description" content="Сиро и Кагуя пьют чай &amp; молчат.">
<meta property="og:image" content="https://ficbook.net/cover.jpg">
</head><body>
<div>Направленность: Гет</div>
<div>Автор: Котик</div>
<div>Фэндом: Кагуя: В любви как на войне (кроссовер)</div>
<div>Пэйринг и персонажи: Сироганэ/Кагуя, Фудзивара</div>
<div>Рейтинг: PG-13</div>
<div>Размер: Миди, 84 страницы, 12 частей</div>
<div>Статус: в процессе</div>
<div>Метки: Флафф, Повседневность, Hurt/Comfort</div>
<div>Описание: Чай.</div>
</body></html>''';

const _ao3 = '''
<html><head><title>Quiet Tea - Chapter 1 - Archive of Our Own</title></head>
<body>
<dl>
<dt>Rating:</dt><dd>Teen And Up Audiences</dd>
<dt>Category:</dt><dd>F/M</dd>
<dt>Fandom:</dt><dd>Kaguya-sama wa Kokurasetai</dd>
<dt>Relationship:</dt><dd>Shirogane Miyuki/Shinomiya Kaguya</dd>
<dt>Additional Tags:</dt><dd>Fluff, Slow Burn</dd>
<dt>Stats:</dt><dd>Published: 2021-03-04 Words: 45,210 Chapters: 9/9 Kudos: 10</dd>
</dl></body></html>''';

Map<String, Object?> _wikiSearch() => {
  'query': {
    'pages': {
      '2': {
        'pageid': 2,
        'index': 2,
        'title': 'Паразиты (мультфильм)',
        'description': 'не то',
      },
      '1': {
        'pageid': 77,
        'index': 1,
        'title': 'Паразиты (фильм, 2019)',
        'description': 'фильм Пон Джун Хо',
        'thumbnail': {'source': 'https://upload.wikimedia.org/small.jpg'},
        'pageprops': {'wikibase_item': 'Q1'},
      },
    },
  },
};

Map<String, Object?> _wikiPage() => {
  'query': {
    'pages': {
      '77': {
        'extract': 'Южнокорейский фильм о двух семьях.',
        'original': {'source': 'https://upload.wikimedia.org/big.jpg'},
      },
    },
  },
};

Map<String, Object?> _claims() {
  Map<String, Object?> item(String id) => {
    'mainsnak': {
      'datavalue': {
        'value': {'id': id},
      },
    },
  };
  return {
    'entities': {
      'Q1': {
        'claims': {
          'P31': [item('Q11424')],
          'P57': [item('Q10')],
          'P161': [item('Q11'), item('Q12')],
          'P495': [item('Q884')],
          'P136': [item('Q130232'), item('Q2484376')],
          'P577': [
            {
              'mainsnak': {
                'datavalue': {
                  'value': {'time': '+2019-05-21T00:00:00Z'},
                },
              },
            },
          ],
          'P2047': [
            {
              'mainsnak': {
                'datavalue': {
                  'value': {
                    'amount': '+132',
                    'unit': 'http://www.wikidata.org/entity/Q7727',
                  },
                },
              },
            },
          ],
        },
      },
    },
  };
}

Map<String, Object?> _labels() {
  Map<String, Object?> l(String s) => {
    'labels': {
      'ru': {'value': s},
    },
  };
  return {
    'entities': {
      'Q10': l('Пон Джун Хо'),
      'Q11': l('Сон Кан Хо'),
      'Q12': l('Чхве У Сик'),
      'Q884': l('Республика Корея'),
      'Q130232': l('драматический фильм'),
      'Q2484376': l('триллер'),
    },
  };
}

/// Lets IO run until [done] (slow CI machines need more rounds).
Future<void> waitFor(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await pumpIo(tester, rounds: 10);
  }
  expect(done(), isTrue);
  await pumpIo(tester);
}

void main() {
  setUp(() => shikiPause = Duration.zero);

  test('faces: kinds, a film without parts is one sitting', () {
    expect(faceOfKind('Дорама'), TitleFace.screen);
    expect(faceOfKind('Ранобэ'), TitleFace.manga);
    expect(faceOfKind('Фанфик'), TitleFace.book);
    final n = Node(id: 'a', type: NodeType.note, title: 'x')
      ..data.addAll({'template': 'title', 'kind': 'Фильм'});
    expect(isMovie(n), isTrue);
    expect(shikiInBar(n), isFalse);
    n.data['kind'] = 'Аниме';
    expect(shikiInBar(n), isTrue);
    n.data['kind'] = 'Дорама';
    expect(shikiInBar(n), isFalse);
  });

  test('create menu: the title is split into faces, next to each other', () {
    final keys = allCreateOptions().map((o) => o.key).toList();
    final i = keys.indexOf('title');
    expect(i, greaterThanOrEqualTo(0));
    for (final k in ['Манга', 'Фильм', 'Книга']) {
      expect(keys, contains(k));
    }
    final labels = allCreateOptions().map((o) => o.label).toList();
    expect(labels, contains('Аниме'));
    expect(labels, contains('Фильм / сериал / дорама'));
    expect(labels, contains('Книга / фанфик'));
  });

  test('books: Google Books and Open Library', () {
    final g = parseGoogleBooks({
      'items': [
        {
          'id': 'abc',
          'volumeInfo': {
            'title': 'Мастер и Маргарита',
            'authors': ['Михаил Булгаков'],
            'publishedDate': '1967-01-01',
            'pageCount': 480,
            'categories': ['Fiction / Fantasy'],
            'description': '<p>Роман.</p><p>О дьяволе.</p>',
            'imageLinks': {
              'thumbnail': 'http://books.google.com/x?id=abc&edge=curl',
            },
          },
        },
      ],
    });
    final b = g.single;
    expect(b.title, 'Мастер и Маргарита');
    expect(b.author, 'Михаил Булгаков');
    expect(b.year, '1967');
    expect(b.pages, 480);
    expect(b.genres, contains('Фэнтези'));
    expect(b.description, 'Роман.\nО дьяволе.');
    expect(b.poster, 'https://books.google.com/x?id=abc');
    expect(b.subtitle, 'Михаил Булгаков · 1967 · 480 стр.');

    final o = parseOpenLibrary({
      'docs': [
        {
          'key': '/works/OL1W',
          'title': 'Dune',
          'author_name': ['Frank Herbert'],
          'first_publish_year': 1965,
          'number_of_pages_median': 612,
          'cover_i': 42,
          'subject': ['Science fiction'],
        },
      ],
    });
    expect(o.single.poster, 'https://covers.openlibrary.org/b/id/42-L.jpg');
    expect(o.single.genres, ['Фантастика']);
    expect(o.single.year, '1965');
  });

  test('Wikipedia + Wikidata: a Korean film', () {
    final found = parseWikiSearch(_wikiSearch());
    expect(found.first.title, 'Паразиты (фильм, 2019)');
    expect(found.first.ref, 'Q1');
    expect(found.first.url, 'pageid:77');
    final i = TitleInfo('Википедия');
    parseWikiPage(_wikiPage(), i);
    expect(i.poster, 'https://upload.wikimedia.org/big.jpg');
    final c = parseWikidataClaims(_claims(), 'Q1');
    expect(c.minutes, 132);
    expect(c.needLabels, containsAll(['Q10', 'Q11', 'Q884']));
    putWikiClaims(i, c, parseWikidataLabels(_labels()));
    expect(i.kind, 'Фильм');
    expect(i.year, '2019');
    expect(i.director, 'Пон Джун Хо');
    expect(i.cast, ['Сон Кан Хо', 'Чхве У Сик']);
    expect(i.country, 'Корея');
    expect(i.genres, containsAll(['Драма', 'Триллер']));
    expect(i.minutes, 132);
  });

  test('a series from Korea is a drama', () {
    final i = TitleInfo('Википедия');
    putWikiClaims(
      i,
      const WikiClaims(
        instanceOf: ['Q5398426'],
        countries: ['Q884'],
        episodes: 16,
        minutes: 60,
      ),
      {'Q884': 'Южная Корея'},
    );
    expect(i.kind, 'Дорама');
    expect(i.episodes, 16);
    expect(i.minutes, 0);
  });

  test('fanfics: Ficbook and AO3 pages', () {
    final f = parseFicPage(_ficbook, 'https://ficbook.net/readfic/123');
    expect(f.source, 'Фикбук');
    expect(f.title, 'Тёплый чай');
    expect(f.description, 'Сиро и Кагуя пьют чай & молчат.');
    expect(f.fandom, 'Кагуя: В любви как на войне');
    expect(f.pairing, ['Сироганэ/Кагуя', 'Фудзивара']);
    expect(f.ficRating, 'PG-13');
    expect(f.focus, 'Гет');
    expect(f.ficSize, 'Миди');
    expect(f.pages, 84);
    expect(f.episodes, 12);
    expect(f.ficState, 'В процессе');
    expect(f.tropes, ['Флафф', 'Повседневность', 'Hurt/Comfort']);
    expect(f.author, 'Котик');

    final a = parseFicPage(_ao3, 'https://archiveofourown.org/works/9');
    expect(a.source, 'AO3');
    expect(a.title, 'Quiet Tea');
    expect(a.ficRating, 'PG-13');
    expect(a.focus, 'Гет');
    expect(a.fandom, 'Kaguya-sama wa Kokurasetai');
    expect(a.episodes, 9);
    expect(a.ficState, 'Завершён');
    expect(a.ficSize, 'Миди');
    expect(a.year, '2021');
    expect(a.tropes, ['Fluff', 'Slow Burn']);
  });

  test('applying: empty fields filled, lists merged, the rest kept', () {
    final t = Node(id: 't', type: NodeType.note, title: '')
      ..data.addAll({
        'template': 'title',
        'kind': 'Фильм',
        'genres': ['Драма'],
        'year': '2000',
      });
    final i = TitleInfo('Википедия')
      ..title = 'Паразиты'
      ..year = '2019'
      ..genres = ['Драма', 'Триллер']
      ..director = 'Пон Джун Хо'
      ..description = 'О двух семьях.';
    final set = applyTitleInfo(t, i, {
      'name',
      'year',
      'genres',
      'director',
      'text',
    });
    expect(t.title, 'Паразиты');
    expect(t.data['year'], '2000');
    expect(t.data['genres'], ['Драма', 'Триллер']);
    expect(t.data['director'], 'Пон Джун Хо');
    expect(t.text, 'О двух семьях.');
    expect(set, isNot(contains('year')));
    applyTitleInfo(t, i, {'year'}, replace: {'year'});
    expect(t.data['year'], '2019');
  });

  testWidgets('a film: filled from Wikipedia, then «Посмотрел»', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = (await tester.runAsync(
      () => v.createNode(
        NodeType.note,
        null,
        title: 'Паразиты',
        template: 'title',
      ),
    ))!;
    t.data['kind'] = 'Фильм';
    await tester.runAsync(() => v.save(t));
    services.web[wikiSearchUrl('Паразиты')] = _wikiSearch();
    services.web[wikiPageUrl(77)] = _wikiPage();
    services.web[wikidataClaimsUrl('Q1')] = _claims();
    final need = parseWikidataClaims(_claims(), 'Q1').needLabels.toList();
    services.web[wikidataLabelsUrl(need)] = _labels();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Паразиты'));
    await pumpUntil(tester, find.byKey(const Key('webFillButton')));
    expect(find.byKey(const Key('shikiButton')), findsNothing);
    expect(find.text('Ещё не смотрел'), findsOneWidget);

    await tester.tap(find.byKey(const Key('webFillButton')));
    await pumpUntil(tester, find.byKey(const Key('webFound_0')));
    await tester.tap(find.byKey(const Key('webFound_0')));
    await pumpUntil(tester, find.byKey(const Key('webApply')));
    expect(find.text('Пон Джун Хо'), findsOneWidget);
    await tester.tap(find.byKey(const Key('webApply')));
    await waitFor(tester, () => t.data['web'] != null);
    await pumpUntil(tester, find.byKey(const Key('movieWatched')));

    final n = v.all.firstWhere((x) => x.id == t.id);
    expect(n.data['director'], 'Пон Джун Хо');
    expect(n.data['country'], 'Корея');
    expect(n.data['minutes'], '132');
    expect(n.data['year'], '2019');
    expect(n.data['web'], 'Википедия:Q1');
    expect(n.text, contains('Южнокорейский фильм'));
    expect(n.str('photoId'), isNotEmpty);
    // Filled: the button goes, the menu keeps it.
    expect(find.byKey(const Key('webFillButton')), findsNothing);

    await tester.pumpAndSettle();
    expect(find.byKey(const Key('movieWatched')), findsOneWidget);
    await tester.tap(find.byKey(const Key('movieWatched')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('watchToday')));
    await waitFor(tester, () => n.str('status') == 'Завершено');
    expect(n.str('status'), 'Завершено');
    expect(find.byKey(const Key('doneLine')), findsOneWidget);
  });

  testWidgets('a fanfic: filled by its link', (tester) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = (await tester.runAsync(
      () => v.createNode(NodeType.note, null, title: '', template: 'title'),
    ))!;
    t.data['kind'] = 'Фанфик';
    t.text = 'черновик';
    await tester.runAsync(() => v.save(t));
    const url = 'https://ficbook.net/readfic/123';
    services.texts[url] = _ficbook;
    await tester.pumpAndSettle();

    await tester.tap(find.text('черновик').first);
    await pumpUntil(tester, find.byKey(const Key('webFillButton')));
    await tester.tap(find.byKey(const Key('webFillButton')));
    await pumpUntil(tester, find.text('ЗАГРУЗИТЬ'));
    await tester.enterText(find.byType(TextField).last, url);
    await tester.tap(find.text('ЗАГРУЗИТЬ'));
    await pumpUntil(tester, find.byKey(const Key('webApply')));
    await tester.tap(find.byKey(const Key('webApply')));
    await waitFor(tester, () => t.data['web'] != null);

    final n = v.all.firstWhere((x) => x.id == t.id);
    expect(n.title, 'Тёплый чай');
    expect(n.data['ficRating'], 'PG-13');
    expect(n.data['focus'], 'Гет');
    expect(n.data['pairing'], ['Сироганэ/Кагуя', 'Фудзивара']);
    expect(n.data['url'], url);
    // No such title in the notebook: the fandom is kept as a franchise.
    expect(n.data['franchise'], 'Кагуя: В любви как на войне');
    expect(progressOf(n).total, 12);
  });
}
