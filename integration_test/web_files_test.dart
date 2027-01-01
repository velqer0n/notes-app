import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:notty/data/web_files.dart';
import 'package:notty/data/web_photos.dart';
import 'package:notty/services/platform_services.dart';

/// Android's own browser window over a site made here: files of a page are
/// found, a part is marked by touches, «Скачать» is told and not gone round.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('files of a site', (t) async {
    final zip = Uint8List.fromList([
      0x50,
      0x4b,
      3,
      4,
      for (var i = 0; i < 99999; i++) i % 250,
    ]);
    final asked = <String>[];
    final server = await HttpServer.bind('127.0.0.1', 0);
    final base = 'http://127.0.0.1:${server.port}';
    server.listen((q) async {
      final a = q.response;
      asked.add(q.uri.path);
      switch (q.uri.path) {
        case '/list':
          a.headers
            ..contentType = ContentType('text', 'html', charset: 'utf-8')
            ..set('set-cookie', 'who=me; Path=/');
          a.write(
            '<meta name=viewport content="width=device-width"><body style="margin:0">'
            '${[for (var i = 1; i < 6; i++) '<div class="r" style="height:90px"><a style="display:block;height:80px" href="/f/Kano%20$i.zip">Kano $i</a></div>'].join()}'
            '<a id="dl" href="/dl">Скачать</a> <a id="go" href="/go">Скачать</a>',
          );
        case '/go':
          a.statusCode = 302;
          a.headers.set('location', '/dl');
        case '/favicon.ico':
          a.statusCode = 404;
        default:
          if (!(q.headers.value('cookie') ?? '').contains('who=me')) {
            a.statusCode = 403;
            break;
          }
          a.headers
            ..contentType = ContentType('application', 'zip')
            ..set('content-disposition', 'attachment; filename="Kano 9.zip"');
          a.add(zip);
      }
      await a.close();
    });

    final s = RealPlatformServices();
    final page = s.openWeb()!;
    await t.pumpWidget(
      Directionality(textDirection: TextDirection.ltr, child: page.view()),
    );
    Future<void> wait(FutureOr<bool> Function() ok, String what) async {
      for (var i = 0; i < 60; i++) {
        await t.pump(const Duration(milliseconds: 250));
        if (await ok()) return;
      }
      fail('$what; asked: $asked; wish: ${page.wish.value?.url}');
    }

    await page.open('$base/list');
    PageLook? l;
    await wait(() async {
      try {
        l = PageLook.of(await page.run(collectScript));
      } catch (_) {}
      return l != null && l!.fresh.isNotEmpty;
    }, 'nothing found');
    final g = WebGathering()..take(l!);
    debugPrint('files: ${[for (final f in g.files) f.shown]}');
    expect(g.files, hasLength(7));
    expect(g.files.first.shown, 'Kano 1.zip');

    // Touches mark and open nothing.
    await page.run(startScript);
    expect(WebArea.of(await page.run(areaScript('range'))), isNotNull);
    final top = MediaQueryData.fromView(t.view).size;
    debugPrint('files: screen $top');
    await t.tapAt(Offset(top.width / 2, 90 + 40));
    await t.pump(const Duration(seconds: 1));
    await t.tapAt(Offset(top.width / 2, 3 * 90 + 40));
    await t.pump(const Duration(seconds: 1));
    final a = WebArea.of(await page.run(areaScript('say')))!;
    debugPrint('files: marked ${a.count} ${a.from} ${a.to}');
    expect(page.wish.value, isNull);
    expect(a.whole, isTrue);
    expect(a.count, 3);
    await page.run(areaScript('off'));

    for (final what in [
      "document.querySelector('.r a')",
      "document.getElementById('dl')",
      "document.getElementById('go')",
    ]) {
      asked.clear();
      page.wish.value = null;
      await page.run('(function(){ $what.click(); return "null" })()');
      await wait(() => page.wish.value != null, what);
      debugPrint('files: $what → ${page.wish.value!.url}, asked $asked');
      expect(page.wish.value!.file, isTrue);
      // It stays still after that.
      await t.pump(const Duration(seconds: 2));
      final n = asked.length;
      await t.pump(const Duration(seconds: 2));
      expect(asked.length, n);
    }

    final dir = await Directory.systemTemp.createTemp('wf');
    final f = File('${dir.path}/x');
    final r = await s.saveWeb('$base/go', f, agent: await page.agent());
    expect(r.ok, isTrue);
    expect(r.name, 'Kano 9.zip');
    expect(await f.readAsBytes(), zip);
    expect(endingOf(zip), 'zip');
    await page.forget();
    page.dispose();
    await server.close(force: true);
  }, timeout: const Timeout(Duration(minutes: 4)));
}
