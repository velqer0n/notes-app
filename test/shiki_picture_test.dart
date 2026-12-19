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

void main() {
  setUp(() {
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
