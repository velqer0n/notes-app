import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/data/tmdb.dart';
import 'package:notty/ui/screens/settings_screen.dart'
    show SettingsScreen, SettingsSection;
import 'package:notty/ui/shikimori_import.dart';

import 'fakes.dart';
import 'helpers.dart';

const _key = '0123456789abcdef0123456789abcdef';

Map<String, Object?> _results(List<Map<String, Object?>> r) => {'results': r};

void main() {
  setUp(() {
    resetShikiPictures();
    tmdbKey = _key;
    shikiPause = Duration.zero;
  });
  tearDown(() {
    tmdbKey = '';
    posterSources = PosterSource.values;
    shikiPause = const Duration(milliseconds: 250);
  });

  test('a key: the short API Key works, the long token is told apart', () {
    expect(tmdbKeyProblem(_key), isNull);
    expect(tmdbKeyProblem(''), isNull);
    expect(tmdbKeyProblem('eyJhbGciOiJIUzI1NiJ9.x.y'), contains('токен'));
    expect(tmdbKeyProblem('abc'), contains('32 знака'));
    final u = tmdbSearchUrl(
      _key,
      'Сердцу хочется кричать',
      movie: true,
      year: 2015,
    );
    expect(u, contains('/search/movie'));
    expect(u, contains('primary_release_year=2015'));
    expect(u, contains('api_key=$_key'));
    expect(
      tmdbSearchUrl(_key, 'x', movie: false, year: 2019),
      contains('first_air_date_year=2019'),
    );
  });

  test('search results: anime first, those without a poster dropped; a '
      'season by the year it came out, specials not', () {
    final hits = parseTmdbSearch(
      _results([
        {
          'id': 1,
          'poster_path': '/us.jpg',
          'original_language': 'en',
          'first_air_date': '2013-04-07',
        },
        {'id': 2, 'poster_path': null, 'original_language': 'ja'},
        {
          'id': 3,
          'poster_path': '/jp.jpg',
          'original_language': 'ja',
          'first_air_date': '2013-04-07',
        },
      ]),
    );
    expect([for (final h in hits) h.id], [3, 1]);
    expect(hits.first.poster, '$tmdbImage/jp.jpg');
    expect(hits.first.year, 2013);
    final tv = {
      'seasons': [
        {
          'season_number': 0,
          'air_date': '2017-01-01',
          'poster_path': '/sp.jpg',
        },
        {
          'season_number': 1,
          'air_date': '2013-04-07',
          'poster_path': '/s1.jpg',
        },
        {
          'season_number': 2,
          'air_date': '2017-04-01',
          'poster_path': '/s2.jpg',
        },
      ],
    };
    expect(parseTmdbSeasonPoster(tv, 2017), '$tmdbImage/s2.jpg');
    expect(parseTmdbSeasonPoster(tv, 2020), isNull);
    expect(tmdbBaseName('Атака титанов 2'), 'Атака титанов');
    expect(tmdbBaseName('Shingeki no Kyojin Season 2'), 'Shingeki no Kyojin');
    expect(
      tmdbBaseName('Kaguya-sama wa Kokurasetai: Tensai-tachi'),
      'Kaguya-sama wa Kokurasetai',
    );
  });

  test('a film by its Russian name and year', () async {
    final s = FakeServices(await tempDir());
    s.web[tmdbSearchUrl(
      _key,
      'Сердцу хочется кричать',
      movie: true,
      year: 2015,
    )] = _results([
      {
        'id': 7,
        'poster_path': '/kokoro.jpg',
        'original_language': 'ja',
        'release_date': '2015-09-19',
      },
    ]);
    expect(
      await tmdbCover(
        s,
        names: ['Сердцу хочется кричать', 'Kokoro ga'],
        year: 2015,
        movie: true,
      ),
      '$tmdbImage/kokoro.jpg',
    );
  });

  test('the first season: its own poster, not the series\' (TMDB puts '
      'the latest season\'s there)', () async {
    final s = FakeServices(await tempDir());
    s.web[tmdbSearchUrl(
      _key,
      'Sousou no Frieren',
      movie: false,
      year: 2023,
    )] = _results([
      {
        'id': 209867,
        'poster_path': '/season2-art.jpg',
        'original_language': 'ja',
        'first_air_date': '2023-09-29',
      },
    ]);
    s.web[tmdbTvUrl(_key, 209867)] = {
      'seasons': [
        {
          'season_number': 0,
          'air_date': '2023-01-01',
          'poster_path': '/sp.jpg',
        },
        {'season_number': 1, 'air_date': '2023-09-29', 'poster_path': '/1.jpg'},
        {'season_number': 2, 'air_date': '2026-01-16', 'poster_path': '/2.jpg'},
      ],
    };
    expect(
      await tmdbCover(
        s,
        names: ['Sousou no Frieren'],
        year: 2023,
        movie: false,
      ),
      '$tmdbImage/1.jpg',
    );
    // One season and no poster of its own: the series' is that season's.
    resetShikiPictures();
    s.web[tmdbTvUrl(_key, 209867)] = {
      'seasons': [
        {'season_number': 1, 'air_date': '2023-09-29'},
      ],
    };
    expect(
      await tmdbCover(
        s,
        names: ['Sousou no Frieren'],
        year: 2023,
        movie: false,
      ),
      '$tmdbImage/season2-art.jpg',
    );
  });

  test('a second season: not a series of that name that year, so the '
      'series by its name and, in it, the season of that year', () async {
    final s = FakeServices(await tempDir());
    s.web[tmdbSearchUrl(_key, 'Attack on Titan', movie: false)] = _results([
      {
        'id': 1429,
        'poster_path': '/aot.jpg',
        'original_language': 'ja',
        'first_air_date': '2013-04-07',
      },
    ]);
    s.web[tmdbTvUrl(_key, 1429)] = {
      'seasons': [
        {'season_number': 1, 'air_date': '2013-04-07', 'poster_path': '/1.jpg'},
        {'season_number': 2, 'air_date': '2017-04-01', 'poster_path': '/2.jpg'},
      ],
    };
    expect(
      await tmdbCover(
        s,
        names: ['Attack on Titan Season 2'],
        year: 2017,
        movie: false,
      ),
      '$tmdbImage/2.jpg',
    );
    // No season that year: nothing, not the series' poster.
    resetShikiPictures();
    expect(
      await tmdbCover(
        s,
        names: ['Attack on Titan Season 9'],
        year: 2030,
        movie: false,
      ),
      isNull,
    );
  });

  test('in the order of sources: TMDB first is asked first; without a key '
      'it is skipped, not asked', () async {
    final (_, v) = await newVault();
    final s = FakeServices(await tempDir());
    final t = await v.createNode(NodeType.note, null, template: 'title');
    posterSources = const [PosterSource.tmdb, PosterSource.shiki];
    var asked = 0;
    Future<String?> tmdb() async {
      asked++;
      return 'https://image.tmdb.org/t/p/w780/x.jpg';
    }

    final got = await shikiPicture(
      v,
      s,
      t,
      'https://x/big.jpg',
      'Постер',
      tmdb: tmdb,
    );
    expect(got!.src, PosterSource.tmdb);
    expect(s.downloads, ['https://image.tmdb.org/t/p/w780/x.jpg']);
    noteShikiPic(t, got.id, false, src: got.src);
    expect(shikiPicSrc(t, got.id), PosterSource.tmdb);
    tmdbKey = '';
    s.downloads.clear();
    final again = await shikiPicture(
      v,
      s,
      t,
      'https://x/big.jpg',
      'Постер',
      tmdb: tmdb,
    );
    expect(again!.src, PosterSource.shiki);
    expect(asked, 1);
  });

  testWidgets('«Ключ TMDB»: checked with TMDB; a key it does not take is '
      'not kept; a token is told apart', (tester) async {
    final (app, s) = await startApp(tester);
    await setupVault(tester);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(
      MaterialPageRoute<void>(
        builder: (_) => const SettingsScreen(section: SettingsSection.anime),
      ),
    );
    await tester.pumpAndSettle();
    final tile = find.byKey(const Key('tmdbKeyTile'));
    Future<void> enter(String k) async {
      // The word about the last one goes by itself.
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        tile,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, k);
      await tester.tap(find.text('СОХРАНИТЬ'));
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    await enter('eyJhbGciOiJIUzI1NiJ9.long.token');
    expect(find.textContaining('нужен короткий'), findsOneWidget);
    expect(app.vault.settings.tmdbKey, '');
    s.webError = const HttpException('HTTP 401');
    await enter(_key);
    expect(find.text('TMDB не принял этот ключ'), findsOneWidget);
    expect(app.vault.settings.tmdbKey, '');
    s.webError = null;
    s.web[tmdbCheckUrl(_key)] = {'images': {}};
    await tester.pump(const Duration(seconds: 5));
    await enter(_key);
    expect(app.vault.settings.tmdbKey, _key);
    expect(tmdbKey, _key);
    expect(find.textContaining('…cdef'), findsOneWidget);
  });
}
