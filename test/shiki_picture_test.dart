import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/models.dart';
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
    shikiPause = const Duration(milliseconds: 250);
    shikiStopped = false;
    shikiBigLimit = const Duration(seconds: 10);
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
    expect(got!.ani, isTrue);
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
    expect(got!.ani, isFalse);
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
    expect(got!.ani, isTrue);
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
    expect(got.ani, isFalse);
    expect(s.downloads, ['https://x/big.jpg', 'https://x/small.jpg']);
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
