import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:notty/data/web_chapters.dart';
import 'package:notty/data/web_files.dart';
import 'package:notty/data/web_photos.dart';
import 'package:notty/services/platform_services.dart';

Future<Uint8List> _picture() async {
  final r = ui.PictureRecorder();
  Canvas(r).drawColor(const Color(0xff336699), BlendMode.src);
  final i = await r.endRecording().toImage(600, 900);
  return (await i.toByteData(format: ui.ImageByteFormat.png))!.buffer
      .asUint8List();
}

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
    final png = await _picture();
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
        case '/comic':
          a.headers.contentType = ContentType('text', 'html', charset: 'utf-8');
          a.write(
            '<meta name=viewport content="width=device-width"><body style="margin:0">'
            '<img src="/pic" style="display:block;width:200px;height:300px">'
            '${[for (var i = 1; i < 9; i++) '<div style="height:90px"><a style="display:block;height:60px" href="/read/7/90$i.html">1 - $i Kano</a><button onclick="give($i)" class="btn-download"><svg width=20 height=20></svg></button></div>'].join()}'
            '<script>function give(i){var b=new Blob(["PK"+"x".repeat(2000000)],{type:"application/zip"});'
            'var a=document.createElement("a");a.href=URL.createObjectURL(b);a.download="Kano "+i+".zip";a.click();URL.revokeObjectURL(a.href)}</script>',
          );
        case '/pic':
          a.headers.contentType = ContentType('image', 'png');
          a.add(png);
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
    final view = GlobalKey();
    Widget shown() => KeyedSubtree(key: view, child: page.view());
    await t.pumpWidget(
      Directionality(textDirection: TextDirection.ltr, child: shown()),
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

    // A list of chapters: seen as one, marked by its links and not by the
    // cover above; a button gives a file the page makes itself.
    await page.open('$base/comic');
    PageSniff? w;
    await wait(() async {
      try {
        w = PageSniff.of(await page.run(sniffScript));
      } catch (_) {}
      return w != null && w!.links.length == 8 && w!.buttons == 8;
    }, 'no chapters');
    debugPrint('files: chapters ${[for (final x in w!.links) x.label]}');
    expect(chapterLinks(w!.links), hasLength(8));
    await page.run(areaScript('range'));
    await t.tapAt(const Offset(60, 300 + 30));
    await t.pump(const Duration(seconds: 1));
    await t.tapAt(const Offset(60, 300 + 3 * 90 + 30));
    await t.pump(const Duration(seconds: 1));
    final m = WebArea.of(await page.run(areaScript('say')))!;
    debugPrint('files: links marked ${m.count} ${m.from} ${m.to}');
    expect((m.links, m.count), (true, 4));
    await page.run(areaScript('off'));
    // The same picture by way of the page.
    final pic = await page.picture('$base/pic');
    debugPrint('files: picture ${pic?.length} of ${png.length}');
    expect(pic, png);
    await t.pump(const Duration(seconds: 1));
    page.wish.value = null;
    await page.run(pressScript(5));
    await wait(() => page.wish.value != null, 'button');
    final given = page.wish.value!;
    debugPrint('files: button ${given.url} ${await page.nameOf(given.url)}');
    expect((given.file, given.inside), (true, true));
    expect(await page.nameOf(given.url), startsWith('Kano '));
    var all = 0;
    expect(await page.take(given.url, (x, _) => all += x.length), isTrue);
    expect(all, 2000002);
    // Made small in a corner: the same page goes on, as wide as it was.
    await page.run(
      '(function(){ window.ticks = 0; window.wide = innerWidth;'
      'setInterval(function(){ window.ticks++ }, 100); return "null" })()',
    );
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            Positioned(
              right: 12,
              bottom: 96,
              width: 132,
              height: 210,
              child: FittedBox(
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
                child: SizedBox.fromSize(size: top, child: shown()),
              ),
            ),
          ],
        ),
      ),
    );
    await t.pump(const Duration(seconds: 3));
    final small =
        '${await page.run('(function(){ return JSON.stringify([ticks > 10, Math.abs(innerWidth - wide) < 3, location.pathname, document.visibilityState]) })()')}';
    debugPrint('files: small $small');
    expect(small, contains('true,true'));
    expect(small, contains('/comic'));
    await page.forget();
    page.dispose();
    await server.close(force: true);
  }, timeout: const Timeout(Duration(minutes: 4)));

  // Pages that come only when they are seen: the window stands small in the
  // corner, then the whole app is left for the home screen (.github/phone.sh
  // presses the button when it reads «GO HOME»).
  testWidgets('chapters go on in the corner and behind', (t) async {
    final png = await _picture();
    final server = await HttpServer.bind('127.0.0.1', 0);
    final base = 'http://127.0.0.1:${server.port}';
    server.listen((q) async {
      final a = q.response;
      if (q.uri.path.startsWith('/read/')) {
        final c = q.uri.pathSegments.last;
        a.headers.contentType = ContentType('text', 'html', charset: 'utf-8');
        a.write(
          '<meta name=viewport content="width=device-width"><body style="margin:0">'
          '<div style="position:fixed;bottom:9px;left:9px;z-index:9" id="k"></div>'
          '${[for (var i = 1; i < 13; i++) '<div class="pg" data-n="$i" style="height:600px"></div>'].join()}'
          '<script>setTimeout(function(){ document.getElementById("k").textContent = "1 / 12" }, 2500);'
          'var o = new IntersectionObserver(function(l){ l.forEach(function(x){ if (!x.isIntersecting) return;'
          'o.unobserve(x.target); setTimeout(function(){ var i = new Image(); i.src = "/p/$c/" + x.target.dataset.n + ".png";'
          'i.style.cssText = "width:100%;height:600px;display:block"; x.target.appendChild(i) }, 300) }) });'
          'document.querySelectorAll(".pg").forEach(function(e){ o.observe(e) })</script>',
        );
      } else if (q.uri.path.startsWith('/p/')) {
        a.headers.contentType = ContentType('image', 'png');
        a.add(png);
      } else {
        a.statusCode = 404;
      }
      await a.close();
    });
    final page = RealPlatformServices().openWeb()!;
    final view = GlobalKey();
    Widget shown() => KeyedSubtree(key: view, child: page.view());
    await t.pumpWidget(
      Directionality(textDirection: TextDirection.ltr, child: shown()),
    );
    await t.pump(const Duration(seconds: 1));
    // In the background no frames come: only the clock.
    Future<void> rest(int ms) =>
        t.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));

    Future<int> chapter(int n, {bool open = true}) async {
      if (open) await page.open('$base/read/$n');
      await rest(1500);
      final g = WebGathering();
      await page.run(startScript);
      for (var i = 0, idle = 0; i < 90 && idle < 6; i++) {
        PageLook? l;
        try {
          l = PageLook.of(await page.run(collecting(links: true)));
        } catch (_) {}
        if (l != null) {
          final fresh = g.take(l);
          idle = fresh || !l.end ? 0 : idle + 1;
        }
        await rest(500);
      }
      debugPrint('files: chapter $n: ${g.photos.length}, said ${g.said}');
      return chapterOn(g).length;
    }

    final full = await chapter(1);
    final top = MediaQueryData.fromView(t.view).size;
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            Positioned(
              right: 12,
              bottom: 96,
              width: 132,
              height: 210,
              child: FittedBox(
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
                child: SizedBox.fromSize(size: top, child: shown()),
              ),
            ),
          ],
        ),
      ),
    );
    await t.pump(const Duration(seconds: 1));
    final small = [await chapter(2), await chapter(3)];
    debugPrint('files: GO HOME');
    await rest(15000);
    final behind = await chapter(4);
    debugPrint('files: COME BACK');
    await rest(20000);
    // Passed unseen: from the top again it is all there.
    final after = await chapter(4, open: false);
    debugPrint('files: lazy $full, $small, behind $behind, after $after');
    page.dispose();
    await server.close(force: true);
    expect(full, 12);
    expect(small, [12, 12]);
    expect(after, 12);
  }, timeout: const Timeout(Duration(minutes: 9)));
}
