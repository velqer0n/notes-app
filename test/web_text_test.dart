import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/book_reader.dart' show PagePart;
import 'package:notty/data/models.dart';
import 'package:notty/data/story.dart';
import 'package:notty/services/web_page.dart';
import 'package:notty/ui/web/web_photos_screen.dart';
import 'package:notty/ui/web/web_text.dart';

import 'fakes.dart';

const _base = 'https://tales.site/readfic/118';

class _Page extends WebPage {
  final _Page? of;
  _Page([this.of]);
  late final Map<String, String> pages = of?.pages ?? <String, String>{};
  late final Map<String, Uint8List> files = of?.files ?? <String, Uint8List>{};
  late bool shut = of?.shut ?? false;

  @override
  Widget view() => const ColoredBox(color: Colors.black);
  @override
  Future<void> open(String url) async {
    address.value = url;
    loaded.value = 10;
    loaded.value = 100;
  }

  @override
  Future<void> reload() async {}
  @override
  Future<bool> back() async => false;
  @override
  Future<String> agent() async => 'Browser';
  @override
  Future<void> forget() async {}
  @override
  Future<bool> take(
    String url,
    FutureOr<void> Function(Uint8List part, int all) put, {
    bool Function()? stopped,
  }) async {
    final b =
        files[url] ?? (pages[url] == null ? null : utf8.encode(pages[url]!));
    if (b == null) return false;
    await put(Uint8List.fromList(b), b.length);
    return true;
  }

  @override
  Future<Object?> run(String script) async {
    if (script.contains('/*page text*/')) {
      final h = pages[address.value] ?? '<body></body>';
      return script.contains('whole = true')
          ? jsonEncode({'size': h.length, 'shut': shut, 'html': h})
          : jsonEncode({'size': h.length});
    }
    if (script.contains("of('b').length")) {
      return jsonEncode({
        'p': 0,
        'f': 0,
        'b': 0,
        'links': const <Object>[],
        'title': 'Синий кит',
        'ahead': const <String, Object>{},
      });
    }
    return 'null';
  }
}

class _Services extends FakeServices {
  _Services(super.root);
  final page = _Page();
  @override
  WebPage? openWeb() => _Page(page);
  @override
  Future<WebAnswer> fetchWeb(
    String url, {
    String agent = '',
    String referer = '',
  }) async => WebAnswer(403, Uint8List(0));
}

String _part(int i, String name) =>
    '<h1>Синий кит</h1><h2>$name</h2><div class="part-comment-top"><b>Примечания:</b>'
    '<div>Спасибо $i!</div></div><div id="content" class="part_text">'
    '${[for (var k = 0; k < 6; k++) '<p>Часть $i, строка $k: кит плыл и думал о береге.</p>'].join()}'
    '${i == 2 ? '<img src="/art/kit.png">' : ''}'
    '<div><b>Промо</b><a href="/readfic/5"><img src="/c.jpg"></a></div></div>'
    '<div class="comments">Отзыв</div>';

String _list(int n) =>
    '<h1>Синий кит</h1><a itemprop="author" href="/a">Аист</a><ul>'
    '${[for (var i = 1; i <= n; i++) '<li><a href="/readfic/118/90$i"><h3>${_names[i - 1]}</h3></a></li>'].join()}</ul>';

const _names = ['Пролог', '2', 'Глава 3. Берег', 'Часть 4'];

PagePart _p(int i) => PagePart('$_base/90$i', '');

void main() {
  late _Services s;
  Future<dynamic> begin(WidgetTester t) async {
    final (app, x) = await startApp(t, make: _Services.new);
    s = x as _Services;
    await setupVault(t);
    for (var i = 1; i <= 4; i++) {
      s.page.pages['$_base/90$i'] = _part(i, _names[i - 1]);
    }
    await io(t, () async {
      final f = await writeImage(
        '${s.root.path}/kit.png',
        0x2040a0,
        width: 400,
        height: 300,
      );
      // Big enough to be a drawing.
      s.page.files['https://tales.site/art/kit.png'] = Uint8List.fromList([
        ...File(f.path).readAsBytesSync(),
        ...List.filled(3000, 0),
      ]);
    });
    return app.vault;
  }

  Future<void> go(WidgetTester t, {Node? node, String at = _base}) async {
    unawaited(
      openWebPhotos(
        t.element(find.byType(Scaffold).first),
        node: node,
        look: at,
        text: true,
      ),
    );
    await pumpUntil(t, find.byKey(const Key('textTake')));
  }

  testWidgets('a work with parts becomes a story; new ones join it', (t) async {
    final v = await begin(t);
    s.page.pages[_base] = _list(3);
    await go(t);
    debugPrint('S0');
    expect(find.text('Часть 2'), findsOneWidget);
    expect(find.text('Взять 3 части'), findsOneWidget);
    // The third is left for later.
    await t.tap(find.byKey(const Key('textPart_2')));
    await t.pump();
    await t.tap(find.byKey(const Key('textTake')));
    await pumpUntil(t, find.byKey(const Key('keepOk')));
    await pumpIo(t, rounds: 10);
    debugPrint('S1');
    await t.tap(find.byKey(const Key('keepOk')));
    Node? n;
    for (var i = 0; i < 200 && (n == null || storySite(n).isEmpty); i++) {
      await pumpIo(t, rounds: 2);
      n = storyOfSite(v, _base);
    }
    expect(n!.title, 'Синий кит');
    expect(n.str('author'), 'Аист');
    expect([for (final x in storyParts(n)) x.title], ['Пролог', 'Часть 2']);
    final second = storyItems(storyParts(n)[1], 1);
    expect(second.where((x) => x.kind == ItemKind.image), hasLength(1));
    expect(second.where((x) => x.kind == ItemKind.text).map((x) => x.text), [
      for (var k = 0; k < 6; k++)
        'Часть 2, строка $k: кит плыл и думал о береге.',
    ]);
    await t.pump(const Duration(seconds: 10));

    // A week later there are four.
    s.page.pages[_base] = _list(4);
    Navigator.of(t.element(find.byType(Scaffold).first))
        .popUntil((r) => r.isFirst);
    await pumpIo(t, rounds: 20);
    await go(t, node: n);
    expect(find.text('есть'), findsNWidgets(2));
    await t.tap(find.byKey(const Key('textTake')));
    for (var i = 0; i < 200 && v.get(n.id)!.sections.length < 4; i++) {
      await pumpIo(t, rounds: 2);
    }
    expect(
      [for (final x in storyParts(v.get(n.id)!)) x.title],
      [
        'Пролог', 'Часть 2', 'Глава 3. Берег', 'Часть 4', //
      ],
    );
    await t.pump(const Duration(seconds: 10));
  });

  test('a part left out before stands in its place', () {
    final n = Node(id: 'n', type: NodeType.note);
    n.sections = [Section(title: 'Пролог'), Section(title: 'Часть 3')];
    n.sections = n.sections;
    final l = n.sections;
    l[0].more['from'] = '$_base/901';
    l[1].more['from'] = '$_base/903';
    final fresh = Section(title: 'Часть 2');
    n.sections = [...l, fresh];
    settleParts(n, {l[0].id, l[1].id}, [('Часть 2', '$_base/902')], [
      for (var i = 1; i < 4; i++) _p(i),
    ]);
    expect(
      [for (final x in n.sections) x.title],
      ['Пролог', 'Часть 2', 'Часть 3'],
    );
  });

  testWidgets('a site that forbids copying gives nothing', (t) async {
    await begin(t);
    s.page
      ..pages[_base] = _part(1, 'Пролог')
      ..shut = true;
    unawaited(
      openWebPhotos(
        t.element(find.byType(Scaffold).first),
        look: _base,
        text: true,
      ),
    );
    await pumpUntil(t, find.textContaining('не разрешает копировать'));
    expect(find.byKey(const Key('textTake')), findsNothing);
    await t.pump(const Duration(seconds: 10));
  });
}
