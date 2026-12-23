import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/kitsu.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/ui/shikimori_import.dart';

import 'fakes.dart';
import 'helpers.dart';

/// Pictures whose address has "big" never finish (a line that stalls),
/// until the caller gives them up.
class _Stalling extends FakeServices {
  _Stalling(super.root);
  final gaveUp = <String>[];
  bool cutting = false;

  @override
  bool lineCuts(String url) => cutting;

  @override
  Future<void> download(
    String url,
    File target, {
    void Function(int received, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    if (!url.contains('big')) {
      return super.download(url, target, onProgress: onProgress);
    }
    downloads.add(url);
    while (cancelled == null || !cancelled()) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    gaveUp.add(url);
    throw const HttpException('cancelled');
  }
}

/// Brings a picture little by little, longer than its limit in all.
class _Slow extends FakeServices {
  _Slow(super.root);

  @override
  bool lineCuts(String url) => true;

  @override
  Future<void> download(
    String url,
    File target, {
    void Function(int received, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    for (var i = 1; i <= 10; i++) {
      await Future.delayed(const Duration(milliseconds: 50));
      if (cancelled?.call() ?? false) throw const HttpException('cancelled');
      onProgress?.call(i, 10);
    }
    return super.download(url, target);
  }
}

/// A line that cuts, but lets pictures through.
class _Cutting extends FakeServices {
  _Cutting(super.root);

  @override
  bool lineCuts(String url) => true;
}

void main() {
  setUp(() {
    resetShikiPictures();
    shikiPause = Duration.zero;
    shikiStopped = false;
    shikiBigLimit = const Duration(milliseconds: 200);
  });
  tearDown(() {
    posterSources = PosterSource.values;
    shikiPause = const Duration(milliseconds: 250);
    shikiStopped = false;
    shikiBigLimit = const Duration(seconds: 10);
  });

  test('only Shikimori: a picture that keeps coming is waited for', () async {
    shikiSmallLimit = const Duration(milliseconds: 200);
    addTearDown(() => shikiSmallLimit = const Duration(seconds: 15));
    final (_, v) = await newVault();
    final t = await v.createNode(NodeType.note, null, template: 'title');
    final got = await shikiPicture(
      v,
      _Slow(await tempDir()),
      t,
      'https://x/big.jpg',
      'Постер',
      fallback: 'https://x/small.jpg',
      sources: [PosterSource.shiki],
    );
    expect(got, isNotNull);
  });

  test('a full-size picture that stalls gives way to the small one', () async {
    final (_, v) = await newVault();
    final s = _Stalling(await tempDir());
    final t = await v.createNode(NodeType.note, null, template: 'title');
    final watch = Stopwatch()..start();
    final got = await shikiPicture(
      v,
      s,
      t,
      'https://x/big.jpg',
      'Постер',
      fallback: 'https://x/small.jpg',
    );
    expect(got, isNotNull);
    expect(got!.first, isFalse);
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
    // The stalled download was told to stop, not left running.
    await Future.delayed(const Duration(milliseconds: 100));
    expect(s.gaveUp, ['https://x/big.jpg']);
  });

  test('given up on time: the other Shikimori address is not asked', () async {
    final (_, v) = await newVault();
    final s = _Stalling(await tempDir());
    final t = await v.createNode(NodeType.note, null, template: 'title');
    await shikiPicture(
      v,
      s,
      t,
      'https://shikimori.io/system/big.jpg',
      'Постер',
      fallback: 'https://x/small.jpg',
    );
    await Future.delayed(const Duration(milliseconds: 100));
    expect(s.downloads.where((u) => u.contains('shikimori.one')), isEmpty);
  });

  test('«Отмена» ends a stalled picture at once', () async {
    final (_, v) = await newVault();
    final s = _Stalling(await tempDir());
    final t = await v.createNode(NodeType.note, null, template: 'title');
    shikiBigLimit = const Duration(minutes: 5);
    Timer(const Duration(milliseconds: 150), () => shikiStopped = true);
    final watch = Stopwatch()..start();
    final got = await shikiPicture(
      v,
      s,
      t,
      'https://x/big.jpg',
      'Постер',
      fallback: 'https://x/small.jpg',
    );
    expect(got, isNull);
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    // No small one after a stop.
    expect(s.downloads, ['https://x/big.jpg']);
    await Future.delayed(const Duration(milliseconds: 100));
    expect(s.gaveUp, ['https://x/big.jpg']);
  });

  test('«Стоп» of one load leaves another running beside it', () async {
    final (_, v) = await newVault();
    final s = _Stalling(await tempDir());
    final t = await v.createNode(NodeType.note, null, template: 'title');
    shikiBigLimit = const Duration(milliseconds: 400);
    final a = ShikiRun(), b = ShikiRun();
    Future<ShikiPic?> load(ShikiRun r, String name) => r.run(
      () => shikiPicture(
        v,
        s,
        t,
        'https://x/big-$name.jpg',
        name,
        fallback: 'https://x/small-$name.jpg',
        sources: [PosterSource.shiki],
      ),
    );
    final fa = load(a, 'A');
    final fb = load(b, 'B');
    Timer(const Duration(milliseconds: 100), a.stop);
    final (ga, gb) = (await fa, await fb);
    expect(ga, isNull);
    // B went on: its big one timed out, its small one came.
    expect(gb, isNotNull);
    expect(s.downloads, contains('https://x/small-B.jpg'));
    expect(s.downloads, isNot(contains('https://x/small-A.jpg')));
    expect(b.stopped, isFalse);
  });

  test('a new load does not undo another one\'s «Стоп»', () async {
    final a = ShikiRun()..stop();
    await ShikiRun().run(() async => shikiStopped = false);
    expect(await a.run(() async => shikiStopped), isTrue);
  });

  test('a line that cuts: the small picture at once, no waiting', () async {
    final (_, v) = await newVault();
    final s = _Stalling(await tempDir())..cutting = true;
    final t = await v.createNode(NodeType.note, null, template: 'title');
    shikiBigLimit = const Duration(minutes: 5);
    final got = await shikiPicture(
      v,
      s,
      t,
      'https://x/big.jpg',
      'Постер',
      fallback: 'https://x/small.jpg',
    );
    expect(got!.first, isFalse);
    expect(s.downloads, ['https://x/small.jpg']);
  });

  test('Shikimori stalls: AniList\'s picture, not the small one', () async {
    final (_, v) = await newVault();
    final s = _Stalling(await tempDir());
    final log = <String>[];
    s.netLog = log.add;
    final t = await v.createNode(NodeType.note, null, template: 'title');
    final got = await shikiPicture(
      v,
      s,
      t,
      'https://x/big.jpg',
      'Постер',
      fallback: 'https://x/small.jpg',
      backup: () async => 'https://s4.anilist.co/cover.jpg',
    );
    expect(got!.src, PosterSource.anilist);
    expect(s.downloads.last, 'https://s4.anilist.co/cover.jpg');
    expect(s.downloads, isNot(contains('https://x/small.jpg')));
    expect(log.join('\n'), contains('беру с AniList'));
  });

  test('a cutting line, pictures stuck before: Shikimori\'s full-size one '
      'is still asked first (AniList\'s is a smaller copy)', () async {
    final (_, v) = await newVault();
    final s = FakeServices(await tempDir());
    // Two stuck ones before, then the line says it cuts.
    final stall = _Stalling(await tempDir());
    final t = await v.createNode(NodeType.note, null, template: 'title');
    for (var i = 0; i < 2; i++) {
      await shikiPicture(
        v,
        stall,
        t,
        'https://x/big$i.jpg',
        'Постер',
        backup: () async => 'https://s4.anilist.co/c$i.jpg',
      );
    }
    final cutting = _Cutting(await tempDir());
    final got = await shikiPicture(
      v,
      cutting,
      t,
      'https://x/full.jpg',
      'Постер',
      fallback: 'https://x/small.jpg',
      backup: () async => 'https://s4.anilist.co/c2.jpg',
    );
    expect(got!.src, PosterSource.shiki);
    expect(got.first, isTrue);
    expect(cutting.downloads, ['https://x/full.jpg']);
    expect(s.downloads, isEmpty);
  });

  test('Shikimori has only a small poster: AniList\'s big one first', () async {
    final (_, v) = await newVault();
    final s = _Stalling(await tempDir());
    final t = await v.createNode(NodeType.note, null, template: 'title');
    final got = await shikiPicture(
      v,
      s,
      t,
      'https://x/small.jpg',
      'Постер',
      backup: () async => 'https://s4.anilist.co/cover.jpg',
      preferBackup: true,
    );
    expect(got!.src, PosterSource.anilist);
    expect(s.downloads, ['https://s4.anilist.co/cover.jpg']);
  });

  test('AniList has nothing either: Shikimori\'s small one', () async {
    final (_, v) = await newVault();
    final s = _Stalling(await tempDir());
    final t = await v.createNode(NodeType.note, null, template: 'title');
    final got = await shikiPicture(
      v,
      s,
      t,
      'https://x/big.jpg',
      'Постер',
      fallback: 'https://x/small.jpg',
      backup: () async => null,
    );
    expect(got!.first, isFalse);
    expect(got.src, PosterSource.shiki);
    expect(s.downloads, ['https://x/big.jpg', 'https://x/small.jpg']);
  });

  group('poster sources in the user\'s order', () {
    late Vault v;
    Future<(Node, _Stalling)> setup() async {
      v = (await newVault()).$2;
      final s = _Stalling(await tempDir());
      return (await v.createNode(NodeType.note, null, template: 'title'), s);
    }

    Future<ShikiPic?> get(
      Node t,
      _Stalling s, {
      String kitsu = 'https://media.kitsu.app/k.jpg',
      List<String>? asked,
    }) => shikiPicture(
      v,
      s,
      t,
      'https://x/big.jpg',
      'Постер',
      fallback: 'https://x/small.jpg',
      backup: () async {
        asked?.add('anilist');
        return 'https://s4.anilist.co/a.jpg';
      },
      kitsu: () async {
        asked?.add('kitsu');
        return kitsu;
      },
    );

    test('by default Shikimori, then Kitsu: Shikimori stalls, Kitsu\'s '
        'comes, AniList is not asked', () async {
      final (t, s) = await setup();
      final log = <String>[];
      s.netLog = log.add;
      final asked = <String>[];
      final got = await get(t, s, asked: asked);
      expect(got!.src, PosterSource.kitsu);
      expect(got.late, isTrue);
      expect(s.downloads, [
        'https://x/big.jpg',
        'https://media.kitsu.app/k.jpg',
      ]);
      expect(asked, ['kitsu']);
      expect(log.join('\n'), contains('беру с Kitsu'));
    });

    test('AniList put first: its picture, Shikimori not even asked', () async {
      final (t, s) = await setup();
      posterSources = const [PosterSource.anilist, PosterSource.shiki];
      final asked = <String>[];
      final got = await get(t, s, asked: asked);
      expect(got!.src, PosterSource.anilist);
      expect(got.late, isFalse);
      expect(s.downloads, ['https://s4.anilist.co/a.jpg']);
      expect(asked, ['anilist']);
    });

    test('only one source: when it fails nothing else is taken', () async {
      final (t, s) = await setup();
      posterSources = const [PosterSource.kitsu];
      // Kitsu's stalls ("big" in it); no Shikimori, small or AniList.
      final got = await get(t, s, kitsu: 'https://media.kitsu.app/big.jpg');
      expect(got, isNull);
      expect(s.downloads, ['https://media.kitsu.app/big.jpg']);
    });

    test('Kitsu switched off is never asked', () async {
      final (t, s) = await setup();
      posterSources = const [PosterSource.shiki, PosterSource.anilist];
      final asked = <String>[];
      final got = await get(t, s, asked: asked);
      expect(got!.src, PosterSource.anilist);
      expect(asked, ['anilist']);
    });

    test('Kitsu has no poster: the next one, said in the journal', () async {
      final (t, s) = await setup();
      final log = <String>[];
      s.netLog = log.add;
      final got = await get(t, s, kitsu: '');
      expect(got!.src, PosterSource.anilist);
      expect(log.join('\n'), contains('у Kitsu нет постера'));
    });

    test('everything fails: Shikimori\'s small one, last', () async {
      final (t, s) = await setup();
      posterSources = const [PosterSource.kitsu, PosterSource.shiki];
      final got = await get(t, s, kitsu: 'https://media.kitsu.app/big.jpg');
      expect(got!.src, PosterSource.shiki);
      expect(got.first, isFalse);
      expect(s.downloads.last, 'https://x/small.jpg');
    });
  });

  test('Kitsu does not answer: said so, not «нет постера»; the next one; '
      'Kitsu is asked with the Accept header it takes', () async {
    expect(
      PlatformServices.jsonAccept(kitsuMappingUrl(1)),
      'application/vnd.api+json',
    );
    expect(
      PlatformServices.jsonAccept('https://shikimori.io/api/x'),
      'application/json',
    );
    final (_, v) = await newVault();
    final s = _Stalling(await tempDir());
    final log = <String>[];
    s.netLog = log.add;
    final t = await v.createNode(NodeType.note, null, template: 'title');
    final got = await shikiPicture(
      v,
      s,
      t,
      'https://x/big.jpg',
      'Постер',
      backup: () async => 'https://s4.anilist.co/a.jpg',
      kitsu: () async => throw const HttpException('HTTP 406'),
    );
    expect(got!.src, PosterSource.anilist);
    expect(log.join('\n'), contains('Kitsu не ответил'));
    expect(log.join('\n'), isNot(contains('нет постера')));
  });

  test('AniList does not answer: an error, asked again next time', () async {
    final s = FakeServices(await tempDir());
    s.webError = const SocketException('cut');
    await expectLater(
      aniCover(s, 1, also: [2]),
      throwsA(isA<SocketException>()),
    );
    s.webError = null;
    s.graphql = (_) => {
      'data': {
        'Page': {
          'media': [
            {
              'idMal': 1,
              'coverImage': {'extraLarge': 'https://s4.anilist.co/1.jpg'},
            },
          ],
        },
      },
    };
    expect(await aniCover(s, 1), 'https://s4.anilist.co/1.jpg');
  });

  test('Kitsu: the poster by MyAnimeList id, asked once', () async {
    final s = FakeServices(await tempDir());
    s.web[kitsuMappingUrl(32281)] = {
      'data': [
        {'id': '1', 'type': 'mappings'},
      ],
      'included': [
        {
          'type': 'anime',
          'attributes': {
            'posterImage': {
              'small': 'https://media.kitsu.app/s.jpg',
              'original': 'https://media.kitsu.app/o.jpg',
            },
          },
        },
      ],
    };
    expect(await kitsuCover(s, 32281), 'https://media.kitsu.app/o.jpg');
    s.web.clear();
    expect(await kitsuCover(s, 32281), 'https://media.kitsu.app/o.jpg');
    expect(await kitsuCover(s, 1), isNull);
    expect(kitsuMappingUrl(2, manga: true), contains('myanimelist%2Fmanga'));
  });

  test('settings: order and switched-off sources are kept; never none', () {
    final a = const AppSettings().copyWith(
      posterOrder: const [
        PosterSource.anilist,
        PosterSource.shiki,
        PosterSource.kitsu,
        PosterSource.tmdb,
      ],
      posterOff: {PosterSource.shiki},
    );
    final b = AppSettings.fromJson(a.toJson());
    expect(b.posterOrder, a.posterOrder);
    expect(b.posterSources, [
      PosterSource.anilist,
      PosterSource.kitsu,
      PosterSource.tmdb,
    ]);
    expect(const AppSettings().posterSources, PosterSource.values);
    final none = AppSettings.fromJson({
      'posterOrder': ['kitsu', 'nope'],
      'posterOff': ['shiki', 'kitsu', 'anilist'],
    });
    expect(none.posterOrder, [
      PosterSource.kitsu,
      PosterSource.shiki,
      PosterSource.anilist,
      PosterSource.tmdb,
    ]);
    expect(none.posterSources, [PosterSource.shiki]);
  });

  test('AniList posters: one request for several ids', () async {
    final s = FakeServices(await tempDir());
    var asked = 0;
    s.graphql = (body) {
      asked++;
      return {
        'data': {
          'Page': {
            'media': [
              {
                'idMal': 1,
                'coverImage': {'extraLarge': 'https://s4.anilist.co/1.jpg'},
              },
              {
                'idMal': 2,
                'coverImage': {
                  'extraLarge': 'https://s4.anilist.co/default.jpg',
                  'large': 'https://s4.anilist.co/2.jpg',
                },
              },
            ],
          },
        },
      };
    };
    expect(await aniCover(s, 1, also: [2, 3]), 'https://s4.anilist.co/1.jpg');
    expect(await aniCover(s, 2), 'https://s4.anilist.co/2.jpg');
    expect(await aniCover(s, 3), isNull);
    expect(asked, 1);
  });

  test('pictures come a few at once; the failed ones are given back', () async {
    var running = 0;
    var most = 0;
    var done = 0;
    final jobs = <Future<bool> Function()>[
      for (var i = 0; i < 7; i++)
        () async {
          running++;
          if (running > most) most = running;
          await Future.delayed(const Duration(milliseconds: 30));
          running--;
          done++;
          if (i == 2) throw StateError('one fails');
          return i != 4;
        },
    ];
    final steps = <String>[];
    final failed = await runPieces(
      jobs,
      onProgress: (n, all) => steps.add('$n из $all'),
    );
    expect(done, 7);
    expect(most, 3);
    expect(steps.last, '7 из 7');
    expect(failed, [jobs[2], jobs[4]]);
  });

  test('a stop leaves the rest unstarted and given back', () async {
    var started = 0;
    var stop = false;
    final jobs = <Future<bool> Function()>[
      for (var i = 0; i < 9; i++)
        () async {
          started++;
          await Future.delayed(Duration.zero);
          stop = true;
          return true;
        },
    ];
    final failed = await runPieces(jobs, stopped: () => stop);
    expect(started, 3);
    expect(failed.length, 6);
  });
}
