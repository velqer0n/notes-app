import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/web_photos.dart';
import 'package:notty/data/web_ways.dart';
import 'package:notty/services/web_page.dart';
import 'package:notty/ui/web/web_download.dart';
import 'package:notty/ui/web/web_photos_screen.dart';

import 'fakes.dart';

/// A made-up drawing by [seed]; [eye] — the detail that changes, [pose] —
/// how many of its shapes stand elsewhere, [hue] — its colours, [page] — of
/// a comic drawn with a few paints, [bars] — as a phone's screenshot has it.
Future<Uint8List> _drawing(
  int seed, {
  Color? eye,
  int pose = 0,
  double hue = 200,
  bool bars = false,
  bool page = false,
  double scale = 1,
}) async {
  final r = Random(seed), other = Random(seed + 1000);
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..scale(scale);
  if (bars) {
    c
      ..drawColor(Colors.black, BlendMode.src)
      ..translate(0, 700);
  }
  c
    ..clipRect(const Rect.fromLTWH(0, 0, 900, 600))
    ..drawColor(HSVColor.fromAHSV(1, hue, 0.3, 0.8).toColor(), BlendMode.src);
  for (var i = 0; i < 40; i++) {
    final x = r.nextDouble() * 900, y = r.nextDouble() * 600;
    final w = 40 + r.nextDouble() * 160, h = 30 + r.nextDouble() * 120;
    final col = HSVColor.fromAHSV(
      1,
      page ? hue + i % 4 * 12 : (hue + r.nextDouble() * 60) % 360,
      page ? 0.6 : 0.3 + r.nextDouble() * 0.6,
      page ? 0.4 + i % 4 * 0.15 : 0.3 + r.nextDouble() * 0.7,
    ).toColor();
    final at = i >= 40 - pose
        ? Offset(other.nextDouble() * 900, other.nextDouble() * 600)
        : Offset(x, y);
    c.drawRect(at & Size(w, h), Paint()..color = col);
  }
  if (eye != null) {
    c.drawRect(const Rect.fromLTWH(500, 300, 24, 20), Paint()..color = eye);
  }
  final img = await rec.endRecording().toImage(
    (900 * scale).round(),
    ((bars ? 2000 : 600) * scale).round(),
  );
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

class _Page extends WebPage {
  final List<Map<String, Object?>> looks;
  final opened = <String>[];
  var forgot = false;
  var _at = 0;
  _Page(this.looks);

  @override
  Widget view() => const ColoredBox(color: Colors.black);
  @override
  Future<void> open(String url) async {
    opened.add(url);
    address.value = url;
    loaded.value = 100;
  }

  @override
  Future<void> reload() async {}
  @override
  Future<bool> back() async => false;
  @override
  Future<Object?> run(String script) async {
    // Only asked to get ready, or about a part that is marked.
    if (!script.contains('var links = ')) return 'null';
    // As Android gives it: a string inside of JSON.
    return jsonEncode(jsonEncode(looks[_at < looks.length - 1 ? _at++ : _at]));
  }

  @override
  Future<String> agent() async => 'Browser';
  @override
  Future<void> forget() async => forgot = true;
}

class _Services extends FakeServices {
  _Services(super.root);
  late _Page page;
  final sites = <String, Uint8List>{};
  final asked = <String>[];
  var refuse = false;
  final from = <String>{};

  @override
  WebPage? openWeb() => page;
  @override
  Future<WebAnswer> fetchWeb(
    String url, {
    String agent = '',
    String referer = '',
  }) async {
    asked.add(url);
    if (refuse) return WebAnswer(403, Uint8List(0));
    from.add('$agent $referer');
    final b = sites[url];
    return b == null ? WebAnswer(404, Uint8List(0)) : WebAnswer(200, b);
  }
}

Map<String, Object?> _photo(int i, {String? page}) => {
  'k': 'https://a.site/photo$i',
  'u': 'https://a.site/$i.png',
  't': 'https://a.site/$i.png',
  'p': page ?? 'https://a.site/photo$i',
  'w': 900,
  'h': 900,
};

Map<String, Object?> _look(
  List<int> seq,
  Map<int, Map<String, Object?>> fresh, {
  bool first = false,
  bool end = false,
}) => {
  'first': first,
  'fresh': {for (final e in fresh.entries) '${e.key}': e.value},
  'seq': seq,
  'tall': 1000,
  'end': end,
  'next': '',
  'title': 'Море | ВКонтакте',
};

void main() {
  test('an address out of what was pasted', () {
    expect(
      addressIn('вот: https://vk.com/album-1_2?rev=1, смотри'),
      'https://vk.com/album-1_2?rev=1',
    );
    expect(addressIn('vk.com/album-1_2'), 'https://vk.com/album-1_2');
    expect(addressIn('просто слова'), isNull);
    expect(addressIn('слово'), isNull);
    expect(addressIn('javascript:alert(1)'), isNull);
    expect(addressIn('file:///data/a.png'), isNull);
  });

  test('a bigger copy of the same picture', () {
    const vk =
        'https://sun9-8.vkuserphoto.ru/s/v1/ig2/a.jpg?quality=95'
        '&as=32x18,1920x1080&from=bu&u=x-y';
    expect(biggerOf('$vk&cs=360x0'), [vk, '$vk&cs=360x0']);
    expect(smallerOf('$vk&cs=1080x0'), '$vk&cs=360x0');
    expect(
      biggerOf('https://pbs.twimg.com/media/A?format=jpg&name=small').first,
      'https://pbs.twimg.com/media/A?format=jpg&name=orig',
    );
    expect(
      biggerOf(
        'https://thumb.wikimedia.org/wikipedia/commons/thumb/f/f2/A.jpg/'
        '250px-A.jpg?x=1',
      ).first,
      'https://upload.wikimedia.org/wikipedia/commons/f/f2/A.jpg',
    );
    expect(
      biggerOf('https://b.org/wp-content/uploads/2024/01/a-300x200.jpg').first,
      'https://b.org/wp-content/uploads/2024/01/a.jpg',
    );
    expect(biggerOf('https://b.org/a-300x200.jpg'), [
      'https://b.org/a-300x200.jpg',
    ]);
  });

  test('a page for a phone; a name that says something', () {
    expect(
      phoneAddress('https://vk.com/album-1_2?rev=1'),
      'https://m.vk.com/album-1_2?rev=1',
    );
    for (final u in ['https://m.vk.com/a', 'https://vk.com.site/a']) {
      expect(phoneAddress(u), u);
    }
    final g = WebGathering();
    PageLook look(String t, {bool photo = false}) => PageLook.of(
      jsonEncode({
        ..._look([if (photo) 1], {if (photo) 1: _photo(1)}),
        'title': t,
      }),
    )!;
    g.take(look('VK'));
    expect(g.title, '');
    g.take(look('Вход'));
    g.take(look('Море | VK', photo: true));
    expect(g.title, 'Море');
    g.take(look('Другое'));
    expect(g.title, 'Море');
    // Photos are there before the page is called as it should be.
    final slow = WebGathering()..take(look('Photos', photo: true));
    expect(slow.title, '');
    slow.take(look('Море | VK'));
    expect(slow.title, 'Море');
    expect(tidyPageTitle('Фото Моря'), 'Фото Моря');
  });

  test('photos keep the order of the page, also those that came late', () {
    final g = WebGathering();
    PageLook look(Map<String, Object?> m) => PageLook.of(jsonEncode(m))!;
    g.take(look(_look([1, 2], {1: _photo(1), 2: _photo(4)}, first: true)));
    // Two between them, one after; the first is out of the page already.
    g.take(
      look(_look([3, 4, 2, 5], {3: _photo(2), 4: _photo(3), 5: _photo(5)})),
    );
    expect(g.photos.map((p) => p.url), [
      for (var i = 1; i < 6; i++) 'https://a.site/$i.png',
    ]);
    // The next page counts from one again.
    g.take(look(_look([1], {1: _photo(6)}, first: true)));
    expect(g.photos.last.key, 'https://a.site/photo6');
    expect(g.length, 6);
    expect(g.title, 'Море');
    // A portrait among photos with pages of their own.
    final odd = WebPhoto.fromJson(_photo(9, page: '-'))!;
    expect(besideAlbum([...g.photos, odd]), {odd.key});
    expect(besideAlbum([odd]), isEmpty);
  });

  test('the photo of a page of its own', () {
    expect(
      photoOnPage(
        '<meta property="og:image" content="/big.jpg"><img src="a.png">',
        'https://a.site/p/1',
      ),
      'https://a.site/big.jpg',
    );
    expect(
      photoOnPage(
        '<a href="full/1.jpg"><img src="s.jpg"></a>',
        'https://a.site/p/1',
      ),
      'https://a.site/p/full/1.jpg',
    );
    expect(photoOnPage('<p>нет</p>', 'https://a.site/'), isNull);
  });

  test('each address gets only its own cookies', () async {
    final was = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = was);
    final a = await HttpServer.bind('127.0.0.1', 0);
    final b = await HttpServer.bind('127.0.0.1', 0);
    final got = <String, String?>{};
    a.listen((r) {
      got['a'] = r.headers.value('cookie');
      r.response
        ..statusCode = 302
        ..headers.set('location', 'http://127.0.0.1:${b.port}/x.png')
        ..close();
    });
    b.listen((r) {
      got['b'] = r.headers.value('cookie');
      got['who'] = r.headers.value('user-agent');
      r.response
        ..add([1, 2, 3])
        ..close();
    });
    final said = await fetchAsBrowser(
      'http://127.0.0.1:${a.port}/',
      agent: 'Browser',
      cookies: (u) async => u.port == a.port ? 'sign=in' : '',
    );
    expect(said.bytes, [1, 2, 3]);
    expect(got, {'a': 'sign=in', 'b': null, 'who': 'Browser'});
    await a.close();
    await b.close();
  });

  testWidgets('a page is gathered, what is here is told, the rest comes', (
    t,
  ) async {
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    late _Services s;
    final (app, _) = await startApp(t, make: (root) => s = _Services(root));
    await setupVault(t);
    final v = app.vault;
    late Node n;
    await io(t, () async {
      final dir = await s.tempDir();
      for (var i = 1; i <= 6; i++) {
        s.sites['https://a.site/$i.png'] = await _drawing(i);
      }
      // The second one is in a note already.
      final f = File('${dir.path}/own.png');
      await f.writeAsBytes(s.sites['https://a.site/2.png']!);
      n = await v.createNode(NodeType.note, null, title: 'Автор');
      await v.addFileAttachment(n, f, kind: AttachmentKind.image);
    });
    s.page = _Page([
      _look([1, 2, 3], {1: _photo(1), 2: _photo(2), 3: _photo(3)}, first: true),
      _look([3, 4, 5], {4: _photo(4), 5: _photo(5)}, end: true),
      _look([4, 5], {}, end: true),
    ]);
    Future<void> gather(String go) async {
      unawaited(openWebPhotos(t.element(find.byType(Scaffold).first), node: n));
      await t.pumpAndSettle();
      if (go.isEmpty) {
        await t.tap(find.byKey(const Key('webBefore_0')));
      } else {
        await t.enterText(find.byKey(const Key('webAddress')), go);
        await t.testTextInput.receiveAction(TextInputAction.go);
      }
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('webGather')));
      for (var i = 0; i < 90; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      await pumpUntil(t, find.byKey(const Key('webGrid')));
      for (var i = 0; i < 100; i++) {
        if (find.textContaining('Сверяю').evaluate().isEmpty) break;
        await pumpIo(t, rounds: 10);
      }
    }

    await gather('a.site/album');
    expect(s.page.opened, ['https://a.site/album']);
    expect(find.text('Выбрано 4 из 5'), findsOneWidget);
    expect(find.text('Уже есть у вас: 1'), findsOneWidget);
    await t.tap(find.byKey(const Key('webDownload')));
    await pumpUntil(t, find.textContaining('Скачано: 4'));
    expect(n.attachments, hasLength(5));
    expect(
      [for (final a in n.attachments.skip(1)) a.name],
      ['002.png', '003.png', '004.png', '005.png'],
    );
    await io(t, () async {
      for (final (i, x) in [1, 3, 4, 5].indexed) {
        expectSync(
          await v.readAttachment(n.attachments[i + 1].id),
          s.sites['https://a.site/$x.png'],
        );
      }
    });
    expect(s.from, {'Browser https://a.site/album'});

    // Again: only the new one is ticked.
    s.page = _Page([
      _look([1, 2], {1: _photo(6), 2: _photo(1)}, first: true, end: true),
      _look([1, 2], {}, end: true),
    ]);
    await gather('');
    expect(find.text('Выбрано 1 из 2'), findsOneWidget);
    expect(find.text('Уже качали: 1'), findsOneWidget);
    Navigator.pop(t.element(find.byKey(const Key('webGrid'))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('webMore')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('webForget')));
    await t.pumpAndSettle();
    expect(s.page.forgot, isTrue);
    Navigator.pop(t.element(find.byKey(const Key('webMore'))));
    await t.pumpAndSettle();

    // «Проверить новое»: opened and gathered by itself.
    expect(sitesOf(n), ['https://a.site/album']);
    s.page = _Page([
      _look([1, 2], {1: _photo(6), 2: _photo(1)}, first: true, end: true),
      _look([1, 2], {}, end: true),
    ]);
    unawaited(checkSite(t.element(find.byType(Scaffold).first), n));
    for (var i = 0; i < 90; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await pumpUntil(t, find.text('Выбрано 1 из 2'));
    expect(s.page.opened, ['https://a.site/album']);
    await t.pump(const Duration(seconds: 12));
  });

  test('an advert is asked about, signing in and links are not', () {
    const at = 'https://m.pics.site.ru/album/1';
    expect(mayLead(at, 'https://cdn.site.ru/x'), isTrue);
    expect(mayLead(at, 'https://casino.top/win'), isFalse);
    expect(mayLead(at, 'https://id.vk.com/auth'), isTrue);
    expect(mayLead('https://id.vk.com/auth', at, been: {'site.ru'}), isTrue);
    expect(mayLead(at, 'https://b.org/1', link: 'https://b.org/1'), isTrue);
    // The link touched leads elsewhere than what opens.
    expect(mayLead(at, 'https://casino.top/', link: '$at#2'), isFalse);
    // Asked for by the user, on its way still.
    expect(mayLead(at, 'https://b.org/1', settled: false), isTrue);
    expect(siteOf('a.b.co.uk'), 'b.co.uk');
    expect(siteOf('127.0.0.1'), '127.0.0.1');

    expect(WebWish.appIn('https://a.b/'), isNull);
    expect(WebWish.appIn('about:blank'), isNull);
    final w = WebWish.appIn(
      'intent://x#Intent;scheme=vk;package=com.app;'
      'S.browser_fallback_url=https%3A%2F%2Fa.site%2Fget;end',
    )!;
    expect((w.app, w.instead), (true, 'https://a.site/get'));
  });

  test('a page is named to a site as browsers do', () {
    const page = 'https://a.site/album/7?x=1#p';
    expect(
      refererFor(page, Uri.parse('https://a.site/1.jpg')),
      'https://a.site/album/7?x=1',
    );
    expect(
      refererFor(page, Uri.parse('https://b.site/1.jpg')),
      'https://a.site/',
    );
    expect(refererFor(page, Uri.parse('http://b.site/1.jpg')), '');
    expect(refererFor('', Uri.parse('http://b.site/1.jpg')), '');
  });

  testWidgets('a site asks to lead elsewhere; the lock does not close it', (
    t,
  ) async {
    late _Services s;
    final (app, _) = await startApp(t, make: (root) => s = _Services(root));
    await setupVault(t);
    final page = s.page = _Page([]);
    unawaited(openWebPhotos(t.element(find.byType(Scaffold).first)));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('webAddress')), 'https://a.site/');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await t.pumpAndSettle();

    page.wish.value = const WebWish('https://casino.top/win');
    await t.pumpAndSettle();
    expect(find.textContaining('casino.top'), findsOneWidget);
    await t.tap(find.byKey(const Key('webWishStay')));
    await t.pumpAndSettle();
    expect(page.opened, ['https://a.site/']);
    expect(find.byKey(const Key('webWish')), findsNothing);

    page.wish.value = const WebWish('https://b.site/2');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('webWishOpen')));
    await t.pumpAndSettle();
    expect(page.opened.last, 'https://b.site/2');

    // Away for the code: locked, and back at the same page.
    await relock(t, app);
    expect(find.byKey(const Key('webGather')), findsOneWidget);
    expect(page.opened.length, 2);
    await t.tap(find.byKey(const Key('webClose')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('webGather')), findsNothing);
  });

  testWidgets('a site that gives nothing: said so, no empty files', (t) async {
    late _Services s;
    final (app, _) = await startApp(t, make: (root) => s = _Services(root));
    await setupVault(t);
    s.refuse = true;
    late Node n;
    await io(t, () async {
      n = await app.vault.createNode(NodeType.note, null, title: 'Автор');
    });
    downloadWebPhotos(
      app.vault,
      WebAsker(s, 'Browser', 'https://a.site/album'),
      n,
      'https://a.site/album',
      [for (var i = 1; i < 30; i++) WebPhoto.fromJson(_photo(i))!],
    );
    await pumpUntil(t, find.textContaining('Сайт не отдаёт эти картинки'));
    expect(n.attachments, isEmpty);
    expect(s.asked.length, lessThan(12));
  });
}

void expectSync(List<int> a, List<int>? b) {
  if (b == null || a.length != b.length) throw StateError('другой файл');
}
