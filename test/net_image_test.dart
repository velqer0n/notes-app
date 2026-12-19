import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/ui/widgets/net_image.dart';

import 'fakes.dart';
import 'helpers.dart';

/// Pictures whose address has "stuck" never finish, like a line that stalls.
class _Stuck extends FakeServices {
  _Stuck(super.root);
  @override
  Future<void> download(
    String url,
    File target, {
    void Function(int received, int total)? onProgress,
    bool Function()? cancelled,
  }) {
    if (url.contains('stuck')) return Completer<void>().future;
    return super.download(url, target, onProgress: onProgress);
  }
}

void main() {
  test('stuck pictures do not keep the next ones waiting forever', () async {
    NetImage.wait = const Duration(milliseconds: 200);
    addTearDown(() => NetImage.wait = const Duration(seconds: 25));
    final s = _Stuck(await tempDir());
    // More stuck pictures than downloads run at once.
    final stuck = [
      for (var i = 0; i < 6; i++) NetImage.fetchWith(s, 'https://x/stuck$i'),
    ];
    final poster = await NetImage.fetchWith(
      s,
      'https://x/poster.jpg',
    ).timeout(const Duration(seconds: 5));
    expect(poster, isNotNull);
    expect(await poster!.exists(), isTrue);
    // The stuck ones gave up their places and will be tried again later.
    expect(await Future.wait(stuck), everyElement(isNull));
  });

  test('a small copy gives up sooner than a full-size poster', () async {
    NetImage.waitSmall = const Duration(milliseconds: 100);
    NetImage.wait = const Duration(seconds: 30);
    addTearDown(() {
      NetImage.waitSmall = const Duration(seconds: 15);
      NetImage.wait = const Duration(seconds: 25);
    });
    final s = _Stuck(await tempDir());
    final small = await NetImage.fetchWith(
      s,
      'https://x/system/animes/x96/stuck.jpg',
    ).timeout(const Duration(seconds: 5));
    expect(small, isNull);
  });
}
