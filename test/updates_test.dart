import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/core/bspatch.dart';
import 'package:notty/data/updates.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/ui/widgets/update_section.dart';

import 'fakes.dart';
import 'helpers.dart';

Map<String, Object?> release(int build, {String body = 'Исправления'}) => {
  'tag_name': 'v1.0.$build',
  'body': body,
  'assets': [
    {
      'name': 'notty-1.0.$build.apk',
      'size': 5 * 1024 * 1024,
      'browser_download_url':
          'https://github.com/velqer0n/notty-releases/releases/download/v1.0.$build/notty-1.0.$build.apk',
    },
  ],
};

void main() {
  test('reads the latest release', () {
    final r = parseRelease(release(14))!;
    expect(r.build, 14);
    expect(r.version, '1.0.14');
    expect(r.apkUrl, endsWith('notty-1.0.14.apk'));
    expect(formatSize(r.size), '5,0 МБ');
    expect(parseRelease({'tag_name': 'v1.0.3', 'assets': []}), isNull);
    expect(parseRelease({'tag_name': 'beta', 'assets': []}), isNull);
    expect(parseRelease('nonsense'), isNull);
  });

  test('takes the APK for this processor, else the universal one', () {
    Map<String, Object?> a(String name, int mb) => {
      'name': name,
      'size': mb * 1024 * 1024,
      'browser_download_url': 'https://x/$name',
    };
    final json = {
      'tag_name': 'v1.0.20',
      'assets': [
        a('notty-1.0.20.apk', 62),
        a('notty-1.0.20-arm64-v8a.apk', 22),
        a('notty-1.0.20-armeabi-v7a.apk', 20),
        a('notty-1.0.20-x86_64.apk', 23),
      ],
    };
    expect(
      parseRelease(json, abi: 'arm64-v8a')!.apkName,
      'notty-1.0.20-arm64-v8a.apk',
    );
    expect(
      parseRelease(json, abi: 'armeabi-v7a')!.apkName,
      'notty-1.0.20-armeabi-v7a.apk',
    );
    expect(parseRelease(json)!.apkName, 'notty-1.0.20.apk');
    expect(parseRelease(json, abi: 'mips')!.apkName, 'notty-1.0.20.apk');
    // Only splits, unknown processor: nothing safe to install.
    final splitsOnly = {
      'tag_name': 'v1.0.21',
      'assets': [a('notty-1.0.21-arm64-v8a.apk', 22)],
    };
    expect(parseRelease(splitsOnly, abi: 'x86_64'), isNull);
  });

  Future<FakeServices> pumpSection(WidgetTester tester, int build) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(body: UpdateSection(buildNo: build)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(app.isUnlocked, isTrue);
    return services;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await pumpIo(tester);
    await tester.pumpAndSettle();
  }

  testWidgets('same version: says it is the latest', (tester) async {
    final s = await pumpSection(tester, 12);
    s.web[releasesApi] = release(12);
    expect(find.text('Версия 1.0.12'), findsOneWidget);
    await tap(tester, 'updateCheck');
    expect(find.text('У вас последняя версия'), findsOneWidget);
    expect(find.byKey(const Key('updateInstall')), findsNothing);
  });

  testWidgets('newer version: downloads and opens the installer', (
    tester,
  ) async {
    final s = await pumpSection(tester, 12);
    s.web[releasesApi] = release(15, body: 'Значки для заметок');
    await tap(tester, 'updateCheck');
    expect(find.text('Доступна версия 1.0.15'), findsOneWidget);
    expect(find.text('Значки для заметок'), findsOneWidget);
    await tap(tester, 'updateInstall');
    await tester.pump(const Duration(seconds: 3));
    expect(s.downloads.single, endsWith('notty-1.0.15.apk'));
    expect(s.openedFiles.single, endsWith('notty-1.0.15.apk'));
  });

  testWidgets('with a patch for the installed version: only the patch is '
      'downloaded and the installer gets the release\'s APK', (tester) async {
    final s = await pumpSection(tester, 14);
    final old = File('test/fixtures/patch_old.bin').readAsBytesSync();
    final want = File('test/fixtures/patch_new.bin').readAsBytesSync();
    const base =
        'https://github.com/velqer0n/notty-releases/releases/download/v1.0.15';
    s.web[releasesApi] = release(15);
    s.web['$base/notty-1.0.15.json'] = {
      'apks': {
        'any': {
          'name': 'notty-1.0.15.apk',
          'size': want.length,
          'sha256': sha256Hex(want),
          'patches': {
            '14': {
              'name': 'p14.patch',
              'size': 364,
              'oldSize': old.length,
              'oldSha256': sha256Hex(old),
            },
          },
        },
      },
    };
    s.files['$base/p14.patch'] = File('test/fixtures/patch_old_to_new.bsdiff')
        .readAsBytesSync();
    final dir = await tester.runAsync(() => tempDir());
    s.apkPath = '${dir!.path}/base.apk';
    File(s.apkPath!).writeAsBytesSync(old);
    await tap(tester, 'updateCheck');
    await tester.tap(find.byKey(const Key('updateInstall')));
    // The patch is applied in an isolate: real time for it.
    for (var i = 0; i < 50 && s.openedFiles.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(s.downloads, ['$base/p14.patch']);
    expect(File(s.openedFiles.single).readAsBytesSync(), want);
    expect(
      BackgroundWork.instance.log.join('\n'),
      contains('собрано из заплатки'),
    );
  });

  testWidgets('downloaded once: «Установить» opens the same file', (
    tester,
  ) async {
    final s = await pumpSection(tester, 12);
    s.web[releasesApi] = release(15);
    await tap(tester, 'updateCheck');
    await tap(tester, 'updateInstall');
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('1.0.15 скачана — установите'), findsOneWidget);
    expect(find.byKey(const Key('updateInstall')), findsNothing);
    await tap(tester, 'updateOpen');
    await tester.pump(const Duration(seconds: 3));
    expect(s.downloads, hasLength(1)); // not downloaded again
    expect(s.openedFiles, hasLength(2));
    expect(s.openedFiles.toSet(), hasLength(1));
  });

  testWidgets('a cut download is not given to the installer', (tester) async {
    final s = await pumpSection(tester, 12);
    s.web[releasesApi] = release(15);
    s.downloadBytes = 40; // of 100
    await tap(tester, 'updateCheck');
    await tap(tester, 'updateInstall');
    await tester.pump(const Duration(seconds: 3));
    expect(s.openedFiles, isEmpty);
    expect(
      find.descendant(
        of: find.byType(UpdateSection),
        matching: find.textContaining('не целиком'),
      ),
      findsOneWidget,
    );
    // The bar under the screen says it too, for any other screen.
    expect(find.byKey(const Key('workLine')), findsOneWidget);
  });

  testWidgets('no internet: a clear message, can retry', (tester) async {
    final s = await pumpSection(tester, 12);
    s.webError = Exception('offline');
    await tap(tester, 'updateCheck');
    expect(find.textContaining('Нет связи'), findsOneWidget);
    s.webError = null;
    s.web[releasesApi] = release(12);
    await tap(tester, 'updateCheck');
    expect(find.text('У вас последняя версия'), findsOneWidget);
  });

  testWidgets('leaving the screen keeps what was found', (tester) async {
    final s = await pumpSection(tester, 12);
    s.web[releasesApi] = release(15);
    await tap(tester, 'updateCheck');
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('updateStatus')), findsNothing);
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: UpdateSection(buildNo: 12)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Доступна версия 1.0.15'), findsOneWidget);
    await tap(tester, 'updateInstall');
    await tester.pump(const Duration(seconds: 3));
    expect(s.openedFiles.single, endsWith('notty-1.0.15.apk'));
  });

  test('the release feed gives the newest version and its APK', () {
    const xml = '''<feed>
<entry><link rel="alternate" type="text/html" href="https://github.com/velqer0n/notty-releases/releases/tag/v1.0.68"/></entry>
<entry><link rel="alternate" type="text/html" href="https://github.com/velqer0n/notty-releases/releases/tag/v1.0.67"/></entry>
</feed>''';
    final r = parseReleaseFeed(xml, abi: 'arm64-v8a')!;
    expect(r.build, 68);
    expect(
      r.apkUrl,
      'https://github.com/velqer0n/notty-releases/releases/download/v1.0.68/notty-1.0.68-arm64-v8a.apk',
    );
    expect(parseReleaseFeed(xml)!.apkName, 'notty-1.0.68.apk');
    expect(parseReleaseFeed('<feed></feed>'), isNull);
  });

  testWidgets('API out of reach: the feed is read instead', (tester) async {
    final s = await pumpSection(tester, 12);
    s.webError = Exception('api blocked');
    s.texts[releasesFeed] = '<link href="https://github.com/velqer0n/notty-releases/releases/tag/v1.0.15"/>';
    await tap(tester, 'updateCheck');
    expect(find.text('Доступна версия 1.0.15'), findsOneWidget);
  });

  testWidgets('a failed download: why, «Повторить» and the browser', (
    tester,
  ) async {
    final s = await pumpSection(tester, 12);
    s.web[releasesApi] = release(15);
    s.downloadError = const SocketException('reset');
    await tap(tester, 'updateCheck');
    await tap(tester, 'updateInstall');
    await tester.pump(const Duration(seconds: 3));
    expect(
      find.descendant(
        of: find.byType(UpdateSection),
        matching: find.textContaining('нет связи'),
      ),
      findsOneWidget,
    );
    // The bar under the screen says it too, for any other screen.
    expect(find.byKey(const Key('workLine')), findsOneWidget);
    await tap(tester, 'updateBrowser');
    expect(s.opened.last, endsWith('notty-1.0.15.apk'));
    s.downloadError = null;
    await tap(tester, 'updateRetry');
    await tester.pump(const Duration(seconds: 3));
    expect(s.openedFiles.single, endsWith('notty-1.0.15.apk'));
  });

  testWidgets('the installer does not open: said so, and not as a cut line', (
    tester,
  ) async {
    final s = await pumpSection(tester, 12);
    s.web[releasesApi] = release(15);
    s.openError = Exception('deaf');
    await tap(tester, 'updateCheck');
    await tap(tester, 'updateInstall');
    await tester.pump(const Duration(seconds: 3));
    final said = find.descendant(
      of: find.byType(UpdateSection),
      matching: find.textContaining('установщик не открылся'),
    );
    expect(said, findsOneWidget);
    // Again: heard, and told again.
    await tap(tester, 'updateRetry');
    await tester.pump(const Duration(seconds: 3));
    expect(said, findsOneWidget);
    s.openError = null;
    await tap(tester, 'updateRetry');
    await tester.pump(const Duration(seconds: 3));
    expect(s.downloads, hasLength(1));
    expect(s.openedFiles, hasLength(1));
  });
}
