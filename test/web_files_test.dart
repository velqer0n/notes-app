import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/web_files.dart';
import 'package:notty/data/web_photos.dart';
import 'package:notty/data/web_ways.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/services/pc_link.dart';
import 'package:notty/services/web_page.dart';
import 'package:notty/ui/web/web_files_load.dart';
import 'package:notty/ui/web/web_photos_screen.dart';

import 'fakes.dart';

class _Page extends WebPage {
  List<Map<String, Object?>> looks;

  /// What the page says of the part marked on it.
  Map<String, Object?>? area;
  final acts = <String>[];
  final opened = <String>[];
  var withLinks = false;
  _Page(this.looks);

  @override
  Widget view() => const ColoredBox(color: Colors.black);
  @override
  Future<void> open(String url) async {
    opened.add(url);
    address.value = url;
  }

  @override
  Future<void> reload() async {}
  @override
  Future<bool> back() async => false;
  @override
  Future<Object?> run(String script) async {
    final act = RegExp(r"var act = '(\w+)'").firstMatch(script)?[1];
    if (act != null) {
      if (act != 'say') acts.add(act);
      if (act == 'off') area = null;
      if (act == 'range' || act == 'block') area = {'mode': act, 'n': 0};
      return act == 'top' ? 'null' : jsonEncode(jsonEncode(area));
    }
    if (!script.contains('var links = ')) return 'null';
    withLinks = script.contains('var links = true');
    return jsonEncode(
      jsonEncode(looks.length > 1 ? looks.removeAt(0) : looks.single),
    );
  }

  @override
  Future<String> agent() async => 'Browser';
  @override
  Future<void> forget() async {}
}

class _Services extends FakeServices {
  _Services(super.root);
  late _Page page;
  final there = <String, Uint8List>{};
  final said = <String, String>{};
  final asked = <String>[];

  /// Cut this many times before it comes.
  final breaks = <String, int>{};

  @override
  WebPage? openWeb() => page;
  @override
  Future<int> sizeWeb(
    String url, {
    String agent = '',
    String referer = '',
  }) async => there[url]?.length ?? 0;
  @override
  Future<WebSaved> saveWeb(
    String url,
    File target, {
    String agent = '',
    String referer = '',
    void Function(int got, int total)? onProgress,
    bool Function()? stopped,
  }) async {
    asked.add(url);
    if (said[url] case final p?) return WebSaved(200, url: url, page: p);
    final b = there[url];
    if (b == null) return WebSaved(403, url: url);
    if ((breaks[url] ?? 0) > 0) {
      breaks[url] = breaks[url]! - 1;
      throw const HttpException('cut');
    }
    await target.writeAsBytes(b);
    return WebSaved(200, url: url);
  }
}

Map<String, Object?> _look(List<Map<String, Object?>> l, {String title = ''}) =>
    {
      'first': true,
      'fresh': {for (final (i, x) in l.indexed) '$i': x},
      'seq': [for (final (i, _) in l.indexed) i],
      'tall': 1000,
      'end': true,
      'next': '',
      'title': title,
    };

Map<String, Object?> _file(String url, {String label = '', String size = ''}) =>
    {'y': 'f', 'k': url, 'u': url, 'n': '', 'x': label, 's': size};
Map<String, Object?> _link(String url, String label) => {
  'y': 'l',
  'k': url,
  'u': url,
  'x': label,
};
Map<String, Object?> _photo(int i) => {
  'y': 'p',
  'k': 'https://a.site/p$i',
  'u': 'https://a.site/$i.png',
  't': 'https://a.site/$i.png',
  'p': '',
};

/// One point.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

void main() {
  webBreath = const Duration(milliseconds: 5);

  test('names: of the address, of the answer, of the words beside', () {
    String nice(String url, [String label = '']) =>
        WebFile(url: url, name: nameInAddress(url), label: label).shown;
    expect(nice('https://a.site/f/Kano%201.zip?token=1'), 'Kano 1.zip');
    expect(nice('https://a.site/get.php?file=Kano+2.cbz'), 'Kano 2.cbz');
    // The site's own numbers say nothing, the row does.
    expect(
      nice('https://a.site/f/83f2aa10bc83f2aa10bc.zip', 'Кит глава 3'),
      'Кит глава 3.zip',
    );
    expect(nice('https://a.site/f/123456.zip', 'Скачать (5 МБ)'), '123456.zip');
    expect(nice('https://a.site/f/12.zip', 'Кит'), '12.zip');
    expect(safeFileName('../a/b:c?.zip'), 'a b c.zip');
    expect(nameInAnswer('attachment; filename="a b.zip"'), 'a b.zip');
    expect(
      nameInAnswer("attachment; filename=x; filename*=UTF-8''%D0%9A.zip"),
      'К.zip',
    );
    expect(saysNothing('Скачать ZIP 12,5 МБ'), isTrue);
    expect(saysNothing('Глава 5'), isFalse);
    expect(saysNothing('Открытие сезона'), isFalse);
    expect(sizeIn('ZIP · 12,5 МБ'), (12.5 * (1 << 20)).round());
    expect(sizeIn('5 глав'), 0);
    expect(
      webFileKey('https://a.site/1.zip?token=a&id=2'),
      webFileKey('https://a.site/1.zip?token=b&id=2'),
    );
  });

  test('one thing in several forms; pages of one kind', () {
    WebFile f(String u) => WebFile(url: u, name: nameInAddress(u));
    expect(
      otherForms([
        f('https://a.site/1.zip'),
        f('https://a.site/1.pdf'),
        f('https://a.site/2.pdf'),
      ]),
      {'https://a.site/1.pdf'},
    );
    WebFile l(String u) => WebFile(url: u, page: true);
    expect(
      alikePages([
        l('https://a.site/book/1'),
        l('https://a.site/tag/x'),
        l('https://a.site/book/2'),
        l('https://a.site/about'),
      ]),
      {'https://a.site/book/1', 'https://a.site/book/2'},
    );
  });

  test('the file is found on a page of its own', () {
    final l = filesOnPage(
      '<nav><a href="/rules.pdf">Правила</a></nav><h1>Кит 1</h1>'
          '<a href="/f/1.zip">Скачать</a><a href="/f/1.pdf">PDF</a>'
          '<a href="/app">Скачать приложение</a>',
      'https://a.site/book/1',
    );
    expect(l.single.url, 'https://a.site/f/1.zip');
    expect(l.single.label, 'Кит 1');
    final go = filesOnPage(
      '<h1>Кит</h1><a href="/go/9">Скачать</a><a href="/app">Скачать приложение</a>',
      'https://a.site/book/1',
    );
    expect(go.single.url, 'https://a.site/go/9');
    expect(filesOnPage('<a href="/x">Дальше</a>', 'https://a.site/'), isEmpty);
  });

  test('only from the first to the last, without what was taken out', () {
    final g = WebGathering()
      ..take(PageLook.of(_look([for (var i = 0; i < 8; i++) _photo(i)]))!);
    String id(int i) => 'phttps://a.site/p$i';
    // Marked from the end to the beginning: the same.
    g.cut(WebArea(whole: true, from: id(5), to: id(2), out: {id(3)}));
    expect(
      [for (final p in g.photos) p.url],
      [
        for (final i in [2, 4, 5]) 'https://a.site/$i.png',
      ],
    );
    final h = WebGathering()
      ..take(PageLook.of(_look([for (var i = 0; i < 8; i++) _photo(i)]))!)
      ..cut(WebArea(begun: true, from: id(5), to: id(5)));
    expect(h.photos, hasLength(3));
  });

  group('over a real line', () {
    late HttpServer server;
    late Directory dir;
    late String base;
    final body = Uint8List.fromList([
      0x50, 0x4b, 3, 4, //
      for (var i = 0; i < 300000; i++) i % 251,
    ]);
    final ranges = <String?>[];
    var cut = true, tag = '"a"';

    setUp(() async {
      HttpOverrides.global = null;
      ranges.clear();
      cut = true;
      tag = '"a"';
      dir = await Directory.systemTemp.createTemp('wf');
      server = await HttpServer.bind('127.0.0.1', 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((q) async {
        final a = q.response;
        switch (q.uri.path) {
          case '/go':
            a.headers.set(
              'content-disposition',
              'attachment; filename*=UTF-8\'\'%D0%9A%201.zip',
            );
            await a.redirect(Uri.parse('/f.zip'));
          case '/page':
            a.headers.contentType = ContentType.html;
            a.write('<h1>Кит</h1>');
            await a.close();
          case '/f.zip':
            final said = q.headers.value('range');
            ranges.add(said);
            final same = q.headers.value('if-range') == tag;
            final from = said != null && same
                ? int.parse(RegExp(r'\d+').firstMatch(said)![0]!)
                : 0;
            a.headers.set('etag', tag);
            a.statusCode = from > 0 ? 206 : 200;
            a.contentLength = body.length - from;
            if (cut) {
              cut = false;
              final s = await a.detachSocket();
              s.add(body.sublist(from, from + 100000));
              await s.flush();
              s.destroy();
              return;
            }
            a.add(body.sublist(from));
            await a.close();
          default:
            a.statusCode = 404;
            await a.close();
        }
      });
    });
    tearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    test('cut: gone on with from the same byte', () async {
      final f = File('${dir.path}/x');
      await expectLater(saveAsBrowser('$base/f.zip', f), throwsA(anything));
      expect(await f.exists(), isFalse);
      final r = await saveAsBrowser('$base/f.zip', f);
      expect(r.ok, isTrue);
      expect(ranges.last, startsWith('bytes='));
      expect(ranges.last, isNot('bytes=0-'));
      expect(await f.readAsBytes(), body);
      expect(await dir.list().length, 1);
    });

    test('changed on the site meanwhile: not glued together', () async {
      final f = File('${dir.path}/x');
      await expectLater(saveAsBrowser('$base/f.zip', f), throwsA(anything));
      tag = '"b"';
      expect((await saveAsBrowser('$base/f.zip', f)).ok, isTrue);
      expect(await f.readAsBytes(), body);
    });

    test('the name of the first step; a page is no file', () async {
      cut = false;
      final f = File('${dir.path}/x');
      final r = await saveAsBrowser('$base/go', f);
      expect(r.name, 'К 1.zip');
      final p = await saveAsBrowser('$base/page', File('${dir.path}/y'));
      expect(p.ok, isFalse);
      expect(p.page, contains('Кит'));
      expect((await saveAsBrowser('$base/no', f)).status, 404);
      expect(await sizeAsBrowser('$base/f.zip'), body.length);
    });
  });

  Uint8List comic(int n) {
    final z = Archive();
    for (var i = 1; i <= 2; i++) {
      z.addFile(ArchiveFile.bytes('$i.png', [..._png, n, i]));
    }
    return ZipEncoder().encodeBytes(z);
  }

  Future<(_Services, Node?)> begin(
    WidgetTester t,
    List<Map<String, Object?>> looks, {
    bool comicHere = false,
  }) async {
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    BackgroundWork.instance.tasks.clear();
    late _Services s;
    final (app, _) = await startApp(t, make: (root) => s = _Services(root));
    await setupVault(t);
    s.page = _Page(looks);
    Node? n;
    if (comicHere) {
      await io(t, () async {
        n = await app.vault.createNode(
          NodeType.note,
          null,
          title: 'Kano',
          template: 'title',
        );
        n!.data['kind'] = 'Манга';
        setChapters(n!, [Chapter(id: 'c', att: 'a', number: '1')]);
        await app.vault.save(n!);
      });
    }
    await t.pumpAndSettle();
    unawaited(openWebPhotos(t.element(find.byType(Scaffold).first)));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('webAddress')), 'a.site/kano');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await t.pumpAndSettle();
    return (s, n);
  }

  Future<void> gather(WidgetTester t, Key till) async {
    await t.tap(find.byKey(const Key('webGather')));
    for (var i = 0; i < 90; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await pumpUntil(t, find.byKey(till));
    await t.pump(const Duration(milliseconds: 400));
  }

  testWidgets('files of a page come, and are laid out into a comic', (t) async {
    final (s, had) = await begin(t, [
      _look([
        _file('https://a.site/f/Kano%201.zip', size: '5 МБ'),
        _file('https://a.site/f/Kano%202.zip'),
        _file('https://a.site/f/Kano%203.cbz'),
        _file('https://a.site/f/Kano%203.pdf'),
      ], title: 'Kano'),
    ], comicHere: true);
    for (final (i, n) in ['1.zip', '2.zip', '3.cbz'].indexed) {
      s.there['https://a.site/f/Kano%20$n'] = comic(i);
    }
    s.breaks['https://a.site/f/Kano%202.zip'] = 1;
    await gather(t, const Key('webFilesList'));
    expect(find.text('Выбрано 2 из 4'), findsOneWidget);
    expect(find.textContaining('уже есть: «Kano»'), findsOneWidget);
    expect(find.textContaining('то же в другом виде'), findsOneWidget);
    await t.tap(find.byKey(const Key('webFilesTake')));
    await pumpUntil(t, find.text('РАЗЛОЖИТЬ'));
    expect(find.textContaining('Скачано: 2'), findsOneWidget);
    expect(
      {for (final f in PcLink.instance.incoming) f.path},
      {'С сайтов/Kano/Kano 2.zip', 'С сайтов/Kano/Kano 3.cbz'},
    );
    await t.tap(find.text('РАЗЛОЖИТЬ'));
    await pumpUntil(t, find.byKey(const Key('phoneGo')));
    await t.tap(find.byKey(const Key('phoneGo')));
    for (var i = 0; i < 60 && chaptersOf(had!).length < 3; i++) {
      await pumpIo(t, rounds: 10);
    }
    expect([for (final c in chaptersOf(had!)) c.number], ['1', '2', '3']);
    // None is left lying a second time.
    await pumpIo(t, rounds: 20);
    expect(PcLink.instance.incoming, isEmpty);
  });

  testWidgets('a part is marked; files of the pages it leads to', (t) async {
    final (s, _) = await begin(t, [
      _look([
        for (var i = 0; i < 6; i++) _link('https://a.site/book/$i', 'Кит $i'),
      ], title: 'Каталог'),
    ]);
    for (final i in [1, 2, 3]) {
      s.said['https://a.site/book/$i'] = i == 3
          ? '<h1>Кит 3</h1>'
          : '<h1>Кит $i</h1><a href="/f/$i$i$i$i.zip">Скачать</a>';
      s.there['https://a.site/f/$i$i$i$i.zip'] = comic(i);
    }
    await t.tap(find.byKey(const Key('webArea')));
    await t.pump();
    expect(find.textContaining('Коснитесь первого'), findsOneWidget);
    s.page.area = {
      'mode': 'range',
      'begun': true,
      'whole': true,
      'n': 3,
      'from': 'lhttps://a.site/book/1',
      'to': 'lhttps://a.site/book/3',
    };
    await t.pump(const Duration(milliseconds: 400));
    await t.pump();
    expect(find.textContaining('Выбрано: 3'), findsOneWidget);
    await gather(t, const Key('webFilesList'));
    expect(s.page.withLinks, isTrue);
    expect(s.page.acts, ['range', 'top']);
    expect(find.text('Выбрано 3 из 3'), findsOneWidget);
    await t.tap(find.byKey(const Key('webFilesTake')));
    await pumpUntil(t, find.text('ОТКРЫТЬ'));
    expect(
      {for (final f in PcLink.instance.incoming) f.name},
      {'Кит 1.zip', 'Кит 2.zip'},
    );
    await t.tap(find.text('ОТКРЫТЬ'));
    await t.pumpAndSettle();
    expect(find.text('Не дошло: 1'), findsOneWidget);
    expect(find.text('на странице не нашлось файла'), findsOneWidget);
    // Its page is opened to go through by hand.
    s.page = _Page([_look([])]);
    await t.tap(find.byKey(const Key('webMissed_0')));
    await t.pumpAndSettle();
    expect(s.page.opened, ['https://a.site/book/3']);
    s.there['https://a.site/go'] = comic(3);
    s.page.wish.value = const WebWish('https://a.site/Kit3.zip', file: true);
    await t.pumpAndSettle();
    expect(find.textContaining('отдаёт файл: Kit3.zip'), findsOneWidget);
    expect(find.text('СКАЧАТЬ'), findsOneWidget);
  });

  testWidgets('photos and files together: asked which', (t) async {
    final (_, _) = await begin(t, [
      _look([_photo(1), _file('https://a.site/f/Kano%201.zip')]),
    ]);
    await gather(t, const Key('webTakeFiles'));
    expect(find.text('Фото: 1'), findsOneWidget);
    expect(find.text('zip 1'), findsOneWidget);
    await t.tap(find.byKey(const Key('webTakeFiles')));
    await t.pumpAndSettle();
    expect(find.text('Kano 1.zip'), findsOneWidget);
  });
}
