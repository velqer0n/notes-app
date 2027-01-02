import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/extra_chapters.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/web_about.dart';
import 'package:notty/data/web_chapters.dart';
import 'package:notty/data/web_files.dart';
import 'package:notty/data/web_left.dart';
import 'package:notty/data/web_ready.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/data/web_photos.dart';
import 'package:notty/data/web_taught.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/services/web_page.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/ui/app_scope.dart';
import 'package:notty/ui/screens/folder_screen.dart';
import 'package:notty/ui/share_in.dart';
import 'package:notty/ui/web/web_news_screen.dart';
import 'package:notty/ui/web/web_photos_screen.dart';
import 'package:notty/ui/web/web_rest.dart';
import 'package:notty/ui/web/web_sites.dart';

import 'package:notty/data/web_watch.dart';
import 'package:notty/ui/web/web_watch.dart';
import 'package:notty/ui/widgets/work_bar.dart' show WorkScreen;

import 'fakes.dart';
import 'helpers.dart' show newVault;

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// A site of several pages, each with its own photos and links.
class _Page extends WebPage {
  final pages = <String, List<Map<String, Object?>>>{};
  final titles = <String, String>{};

  /// Where the next chapter is.
  final next = <String, String>{};
  final opened = <String>[];

  /// How many pages a site says a chapter has; the list a page carries.
  final said = <String, int>{};
  final listed = <String, List<String>>{};

  /// Other pages of a list of chapters, drawn in the place of the first.
  final more = <String, List<List<Map<String, Object?>>>>{};

  /// What a page says of its comic.
  final about = <String, Map<String, Object?>>{};

  /// The page of a comic its chapter leads to.
  var up = '';

  /// How many looks a page takes to come.
  final slow = <String, int>{};

  /// What was touched last; where the touched thing leads from a page.
  Map<String, Object?>? tap;
  final leads = <String, String>{};

  /// Given only to the browser.
  final own = <String, Uint8List>{};

  @override
  Widget view() => const ColoredBox(color: Colors.black);
  @override
  Future<void> open(String url) async {
    opened.add(url);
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
    final b = own[url];
    if (b == null) return false;
    await put(b, b.length);
    return true;
  }

  @override
  Future<Object?> run(String script) async {
    if (script.contains('/*watch taps*/')) return '1';
    if (script.contains('/*tapped*/')) {
      final t = tap;
      tap = null;
      return jsonEncode(t);
    }
    if (script.contains('/*taught*/')) {
      return jsonEncode(switch (leads[address.value]) {
        final u? => {'u': u},
        _ => null,
      });
    }
    if (script.contains('/*chapter list*/') && up.isNotEmpty) {
      return jsonEncode({'done': true, 'links': <Object>[], 'up': up});
    }
    if (script.contains('/*about*/')) {
      return jsonEncode(about[address.value] ?? const {});
    }
    if (script.contains('/*list turn*/')) {
      final l = more[address.value];
      if (l == null) return 'null';
      final m = RegExp(r'done = (\[.*?\]);').firstMatch(script)!;
      final done = jsonDecode(m[1]!) as List;
      if (done.isEmpty) return jsonEncode({'now': '1', 'to': '0'});
      if (done.length > l.length) return jsonEncode({'now': '', 'to': ''});
      pages[address.value] = l[done.length - 1];
      return jsonEncode({'now': '', 'to': '${done.length + 1}'});
    }
    var l = pages[address.value] ?? const [];
    // A page that is still coming: a part of it, and no number yet.
    final late =
        script.contains('var links = ') && (slow[address.value] ?? 0) > 0;
    if (late) {
      slow.update(address.value, (n) => n - 1);
      l = l.take(2).toList();
    }
    final title = titles[address.value] ?? 'Кано';
    if (script.contains("of('b').length")) {
      return jsonEncode({
        'p': l.where((x) => x['y'] == 'p').length,
        'f': 0,
        'b': 0,
        'links': [
          for (final x in l)
            if (x['y'] == 'l') x,
        ],
        'title': title,
        'ahead': {'u': ?next[address.value]},
      });
    }
    if (!script.contains('var links = ')) return 'null';
    return jsonEncode({
      'first': false,
      'fresh': {for (final (i, x) in l.indexed) '${i + 1}': x},
      'seq': [for (var i = 1; i <= l.length; i++) i],
      'tall': 1000,
      'end': true,
      'next': '',
      'said': late ? 0 : said[address.value] ?? 0,
      'listed': late
          ? [for (final x in l) '${x['u']}']
          : listed[address.value] ?? const [],
      'title': title,
      'ahead': {'u': ?next[address.value]},
    });
  }
}

class _Services extends FakeServices {
  _Services(super.root);
  var page = _Page();

  /// The same site in a browser opened anew.
  void again() => page = _Page()
    ..pages.addAll(page.pages)
    ..titles.addAll(page.titles);
  final sites = <String, Uint8List>{};
  @override
  WebPage? openWeb() => tabs.isEmpty ? page : tabs.removeAt(0);

  /// Pages for the tabs opened next.
  final tabs = <_Page>[];
  @override
  Future<WebAnswer> fetchWeb(
    String url, {
    String agent = '',
    String referer = '',
  }) async => switch (sites[url]) {
    final b? => WebAnswer(200, b),
    _ => WebAnswer(403, Uint8List(0)),
  };
}

Map<String, Object?> _photo(String u, {int w = 800}) => {
  'y': 'p',
  'k': u,
  'u': u,
  't': u,
  'w': w,
  'h': w * 3 ~/ 2,
};
Map<String, Object?> _link(String u, String label) => {
  'y': 'l',
  'k': u,
  'u': u,
  'x': label,
};

WebFile _l(String u, String label) => WebFile(url: u, label: label, page: true);

void main() {
  test('how a site calls its chapters', () {
    String say(String label, {String title = '', String url = ''}) {
      final c = webChapter(label, title: title, url: url);
      return '${c.volume}|${c.number}|${c.name}';
    }

    expect(say('1 - 2 Имя, и ещё'), '1|2|Имя, и ещё');
    expect(say('2 - 4.5 Имя'), '2|4.5|Имя');
    expect(say('Том 3 Глава 12 - Имя'), '3|12|Имя');
    expect(say('Глава 7'), '|7|');
    // Not as the black emoji of the phone.
    expect(say('11 - 57 Имя ▪▪\u25AA\uFE0F'), '11|57|Имя ■■■');
    expect(say('12 Имя'), '|12|Имя');
    expect(say('Читать', url: 'https://a.site/kano/chapter-15/'), '|15|Читать');
    expect(say('', title: 'Кано 1 - 2'), contains('2'));
    expect(comicNameOf('Читать мангу Кано онлайн'), 'Кано');
    expect(comicNameOf('Кано: глава 2 — читать онлайн'), 'Кано');
  });

  test('an extra of a volume is not its first chapter', () {
    final l = [
      _l('https://a.site/r/1', '1 - 1 Имя'),
      _l('https://a.site/r/2', '1 - 2 Имя'),
      _l('https://a.site/r/3', '1 Экстра'),
    ];
    final c = webChapters(l)[l.last]!;
    expect((c.volume, c.number, c.name), ('1', '', 'Экстра'));
  });

  test('the extra of another volume is not here yet', () async {
    final v = (await newVault()).$2;
    final n = await v.createNode(NodeType.note, null, title: 'Кано');
    const one = 'https://a.site/r/3', two = 'https://a.site/r/9';
    const second = (volume: '2', number: '', name: 'Экстра');
    setChapters(n, [
      Chapter(id: 'x', volume: '1', number: '', name: 'Экстра', pages: 3),
    ]);
    expect(inComic(n, one, (volume: '1', number: '', name: 'Экстра')), isTrue);
    expect(inComic(n, two, second), isFalse);
    // Its volume was not written down then, but where it came from was.
    setChapters(n, [Chapter(id: 'x', number: '', name: 'Экстра', pages: 3)]);
    expect(inComic(n, two, second), isTrue);
    n.data['web'] = {
      'https://a.site/k': {
        'got': {one: 'x'},
      },
    };
    expect(inComic(n, two, second), isFalse);
    expect(inComic(n, one, second), isTrue);
    // Two of one name stand side by side.
    Chapter of(String vol) =>
        Chapter(id: vol, volume: vol, number: '', name: 'Экстра');
    expect(of('1').key, isNot(of('2').key));
    expect(of('2').label, 'Том 2 · Экстра');
    final back = parseChapterName(of('2').label)!;
    expect((back.volume, back.number, back.name), ('2', '', 'Экстра'));
    setChapters(n, [of('1'), of('2'), of(''), of('').renamed()]);
    expect(
      [for (final e in extraChapters(n)) '${e.short}|${e.name}'],
      [
        'Экс1|Том 1 · Экстра',
        'Экс2|Том 2 · Экстра',
        'Экс|Экстра',
        'Экс2|Экстра 2',
      ],
    );
  });

  test('which links are chapters', () {
    final chapters = [
      for (var i = 1; i < 6; i++) _l('https://a.site/read/7/90$i', 'Глава $i'),
    ];
    final others = [
      for (var i = 1; i < 30; i++) _l('https://a.site/user/$i', 'Человек $i'),
    ];
    expect(chapterLinks([...others, ...chapters]), chapters);
    // Pages of a list, years and people are none.
    expect(chapterLinks(others), isEmpty);
    expect(
      chapterLinks([
        for (var i = 1; i < 9; i++) _l('https://a.site/list/$i', '$i'),
      ]),
      isEmpty,
    );
  });

  test('pages of a chapter without adverts; its next page', () {
    WebPhoto p(String k, int w, {String? page}) => WebPhoto(
      key: k,
      url: 'https://a.site/$k',
      thumb: 'https://a.site/$k',
      page: page,
      width: w,
      height: 900,
    );
    final l = [
      p('ad', 120, page: 'https://b.site/'),
      for (var i = 0; i < 6; i++) p('$i', 800),
      p('small', 200),
      p('wide', 1600),
    ];
    expect(
      [for (final x in chapterPages(l)) x.key],
      [for (var i = 0; i < 6; i++) '$i', 'wide'],
    );
    const c = 'https://a.site/read/7';
    expect(samePart(c, '$c?page=2', {}), isTrue);
    expect(samePart(c, '$c/2', {}), isTrue);
    expect(
      samePart(c, 'https://a.site/read/8', {'https://a.site/read/8'}),
      isFalse,
    );
    expect(samePart(c, 'https://a.site/read/8', {}), isFalse);
    expect(samePart('$c/1', '$c/2', {}), isTrue);
  });

  Future<(_Services, Node)> begin(WidgetTester t) async {
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    BackgroundWork.instance.tasks.clear();
    late _Services s;
    final (app, _) = await startApp(t, make: (root) => s = _Services(root));
    await setupVault(t);
    late Node n;
    await io(t, () async {
      n = await app.vault.createNode(
        NodeType.note,
        null,
        title: 'Кано',
        template: 'title',
      );
      n.data['kind'] = 'Манга';
      setChapters(n, [
        Chapter(id: 'c', att: 'a', volume: '1', number: '1', name: 'Имя'),
      ]);
      await app.vault.save(n);
    });
    const list = 'https://a.site/kano';
    String at(int i) => 'https://a.site/read/7/90$i.html';
    s.page.pages[list] = [
      _photo('https://a.site/cover.png', w: 300),
      for (var i = 5; i > 0; i--) _link(at(i), '1 - $i Имя $i'),
      for (var i = 0; i < 9; i++) _link('https://a.site/user/$i', 'Кто $i'),
    ];
    for (var i = 1; i < 6; i++) {
      s.page.titles[at(i)] = 'Кано 1 - $i';
      s.page.pages[at(i)] = [
        for (var k = 0; k < 4; k++) _photo('https://a.site/p/$i/$k.png'),
        _link(at(i + 1), 'Дальше'),
      ];
      for (var k = 0; k < 4; k++) {
        // The third one is refused to all but the browser.
        (i == 3 ? s.page.own : s.sites)['https://a.site/p/$i/$k.png'] = _png;
      }
    }
    await t.pumpAndSettle();
    return (s, n);
  }

  Future<void> open(WidgetTester t, Node? n, String address) async {
    unawaited(openWebPhotos(t.element(find.byType(Scaffold).first), node: n));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('webAddress')), address);
    await t.testTextInput.receiveAction(TextInputAction.go);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump();
  }

  Future<void> till(WidgetTester t, bool Function() ok) async {
    for (var i = 0; i < 400 && !ok(); i++) {
      await t.pump(const Duration(milliseconds: 250));
      await pumpIo(t, rounds: 1);
    }
  }

  testWidgets('a list of chapters: each is gone into, they come by chapters', (
    t,
  ) async {
    final (s, n) = await begin(t);
    await open(t, n, 'a.site/kano');
    // It sees by itself what is new here.
    expect(find.text('Новые главы: 4'), findsOneWidget);
    await t.tap(find.byKey(const Key('webGather')));
    await till(
      t,
      () => find.byKey(const Key('webFilesList')).evaluate().isNotEmpty,
    );
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Выбрано 4 из 5'), findsOneWidget);
    expect(find.text('уже есть в комиксе'), findsOneWidget);
    await t.tap(find.byKey(const Key('webChaptersTake')));
    await t.pumpAndSettle();
    expect(find.text('Глав: 4. Куда?'), findsOneWidget);
    await t.tap(find.byKey(const Key('webSave')));
    await till(t, () => chaptersOf(n).length == 5);
    expect(
      [for (final c in chaptersOf(n)) c.number],
      ['1', '2', '3', '4', '5'],
    );
    expect([for (final c in chaptersOf(n).skip(1)) c.pages], [4, 4, 4, 4]);
    expect(chaptersOf(n)[1].name, 'Имя 2');
    await till(t, () => s.page.opened.last == 'https://a.site/kano');
    // From the first to the last, and back to the list.
    expect(s.page.opened.skip(1), [
      for (var i = 2; i < 6; i++) 'https://a.site/read/7/90$i.html',
      'https://a.site/kano',
    ]);
    // No photo is left in the note itself.
    expect(n.attachments.where((a) => a.kind == AttachmentKind.image), isEmpty);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('what was ticked is there again after the app was dropped', (
    t,
  ) async {
    final (s, n) = await begin(t);
    final v = t.element(find.byType(Scaffold).first).vault;
    Finder box(int i) => find.byKey(Key('webFile_$i'));
    await open(t, n, 'a.site/kano');
    await t.tap(find.byKey(const Key('webGather')));
    await till(
      t,
      () => find.byKey(const Key('webFilesList')).evaluate().isNotEmpty,
    );
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(box(2));
    await t.tap(box(0));
    await till(t, () => '${v.settings.webReady['off']}'.contains('903'));
    final kept = {...v.settings.webReady};
    // Left by the user: nothing to come back to.
    Navigator.pop(t.element(find.byKey(const Key('webFilesList'))));
    await t.pumpAndSettle();
    Navigator.pop(t.element(find.byKey(const Key('webGather'))));
    await t.pumpAndSettle();
    await till(t, () => v.settings.webReady.isEmpty);

    // Dropped by the phone: it stays as it was written.
    s.again();
    await io(t, () => v.keepWebReady(kept));
    final r = WebReady.left(v)!;
    expect((r.kind, r.node, r.files.length), (ReadyKind.chapters, n.id, 5));
    unawaited(resumeReady(t.element(find.byType(Scaffold).first), r));
    await till(
      t,
      () => find.byKey(const Key('webFilesList')).evaluate().isNotEmpty,
    );
    await t.pump(const Duration(milliseconds: 400));
    bool on(int i) => t.widget<CheckboxListTile>(box(i)).value!;
    expect(
      [for (var i = 0; i < 5; i++) on(i)],
      [true, true, false, true, true],
    );
    await t.pump(const Duration(seconds: 2));
    expect(WebReady.left(v)?.kind, ReadyKind.chapters);
    await t.tap(find.byKey(const Key('webChaptersTake')));
    await t.pumpAndSettle();
    expect(find.text('Глав: 4. Куда?'), findsOneWidget);
    expect(s.page.opened.last, 'https://a.site/kano');

    // Of a note that went behind a password nothing is said.
    await io(t, () => v.keepWebReady({...kept, 'd': 5}));
    expect(WebReady.left(v), isNull);
    await io(t, () => v.keepWebReady({...kept, 'n': 'gone'}));
    expect(WebReady.left(v), isNull);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('locked over a list: after the way in it is there', (t) async {
    final (s, n) = await begin(t);
    final app = t.element(find.byType(Scaffold).first).app;
    await open(t, n, 'a.site/kano');
    await t.tap(find.byKey(const Key('webGather')));
    final list = find.byKey(const Key('webFilesList'));
    await till(t, () => list.evaluate().isNotEmpty);
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('webFile_2')));
    await t.pump();
    unawaited(app.lock());
    await till(t, () => !app.isUnlocked && list.evaluate().isEmpty);
    await t.pump(const Duration(seconds: 1));
    s.again();
    unawaited(app.unlock('master'));
    await till(t, () => list.evaluate().isNotEmpty);
    await t.pump(const Duration(seconds: 1));
    bool on(int i) =>
        t.widget<CheckboxListTile>(find.byKey(Key('webFile_$i'))).value!;
    expect([on(1), on(2), on(3)], [true, false, true]);
    await t.pump(const Duration(minutes: 16));
  });

  testWidgets('behind other apps nothing is taken for the whole', (t) async {
    final (s, n) = await begin(t);
    void state(AppLifecycleState x) =>
        t.binding.handleAppLifecycleStateChanged(x);
    addTearDown(() => state(AppLifecycleState.resumed));
    const u = 'https://a.site/read/7/902.html';
    final all = s.page.pages[u]!;
    // Nothing is drawn there, and the site says nothing of the number.
    s.page.pages[u] = [all.last];
    await open(t, n, 'a.site/kano');
    await t.tap(find.byKey(const Key('webGather')));
    await till(
      t,
      () => find.byKey(const Key('webFilesList')).evaluate().isNotEmpty,
    );
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('webChaptersTake')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('webSave')));
    for (final x in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      state(x);
    }
    for (var i = 0; i < 120; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
    expect(s.page.opened.last, u);
    expect(chaptersOf(n).length, 1);
    s.page.pages[u] = all;
    for (final x in const [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      state(x);
    }
    await till(t, () => chaptersOf(n).length == 5);
    expect([for (final c in chaptersOf(n).skip(1)) c.pages], [4, 4, 4, 4]);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('ticked photos are there again too', (t) async {
    final (s, n) = await begin(t);
    final v = t.element(find.byType(Scaffold).first).vault;
    const u = 'https://a.site/read/7/902.html';
    expect(s.page.pages[u], isNotNull);
    await io(
      t,
      () => v.keepWebReady(
        WebReady(
          address: u,
          node: n.id,
          kind: ReadyKind.photos,
          marks: {'https://a.site/p/2/1.png': false},
        ).toJson(),
      ),
    );
    unawaited(
      resumeReady(t.element(find.byType(Scaffold).first), WebReady.left(v)!),
    );
    await till(t, () => find.byKey(const Key('webGrid')).evaluate().isNotEmpty);
    await t.pump(const Duration(seconds: 2));
    await till(t, () => find.textContaining('3 из 4').evaluate().isNotEmpty);
    expect(WebReady.left(v)?.kind, ReadyKind.photos);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('a short chapter says so and is filled up later', (t) async {
    final (s, n) = await begin(t);
    String at(int i) => 'https://a.site/read/7/90$i.html';
    // The site says ten and shows four; another carries its whole list.
    s.page.said[at(2)] = 10;
    s.page.listed[at(4)] = [
      for (var k = 0; k < 7; k++) 'https://a.site/p/4/$k.png?s=$k',
    ];
    for (var k = 4; k < 7; k++) {
      s.sites['https://a.site/p/4/$k.png?s=$k'] = _png;
    }
    Future<void> take() async {
      await till(
        t,
        () => find.byKey(const Key('webFilesList')).evaluate().isNotEmpty,
      );
      await t.pump(const Duration(milliseconds: 400));
      await t.tap(find.byKey(const Key('webChaptersTake')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('webSave')));
    }

    await open(t, n, 'a.site/kano');
    await t.tap(find.byKey(const Key('webGather')));
    await take();
    await till(t, () => chaptersOf(n).length == 5);
    await till(t, () => s.page.opened.last == 'https://a.site/kano');
    Chapter of(String no) => chaptersOf(n).firstWhere((c) => c.number == no);
    expect((of('2').pages, of('2').lack), (4, 6));
    expect((of('3').pages, of('3').lack), (4, 0));
    expect((of('4').pages, of('4').lack), (7, 0));
    final links = [for (var i = 2; i < 6; i++) _l(at(i), '1 - $i Имя $i')];
    expect([for (final f in newChapters(n, links)) f.url], [at(2)]);

    // Now it shows all ten: the same chapter gets them.
    final id = of('2').id;
    s.page.pages[at(2)] = [
      for (var k = 0; k < 10; k++) _photo('https://a.site/p/2/$k.png'),
    ];
    for (var k = 4; k < 10; k++) {
      s.sites['https://a.site/p/2/$k.png'] = _png;
    }
    await t.pump(const Duration(seconds: 30));
    await t.tap(find.byKey(const Key('webGather')));
    await take();
    await till(t, () => of('2').pages == 10 && of('2').lack == 0);
    expect((of('2').id, of('2').pages, of('2').lack), (id, 10, 0));
    expect(chaptersOf(n), hasLength(5));
    expect(newChapters(n, links), isEmpty);

    // Taken short by an older version, which did not know it: ticked by hand.
    s.page.pages[at(5)] = [
      for (var k = 0; k < 9; k++) _photo('https://a.site/p/5/$k.png'),
    ];
    for (var k = 4; k < 9; k++) {
      s.sites['https://a.site/p/5/$k.png'] = _png;
    }
    final five = of('5').id;
    await t.pump(const Duration(seconds: 30));
    await t.tap(find.byKey(const Key('webGather')));
    await till(
      t,
      () => find.byKey(const Key('webFilesList')).evaluate().isNotEmpty,
    );
    await t.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('уже есть, 10 стр.'), findsOneWidget);
    await t.tap(find.textContaining('Имя 5'));
    await t.pump();
    await take();
    await till(t, () => of('5').pages == 9);
    expect((of('5').id, of('5').pages), (five, 9));
    expect(chaptersOf(n), hasLength(5));

    // Not known to be whole: looked through once, and nothing that is here
    // is downloaded again.
    await t.pump(const Duration(seconds: 30));
    await io(t, () async {
      for (final x in (n.data['web'] as Map).values) {
        (x as Map).remove('whole');
      }
    });
    s.sites.clear();
    s.page.own.clear();
    await t.tap(find.byKey(const Key('webGather')));
    await till(
      t,
      () => find.byKey(const Key('webFilesList')).evaluate().isNotEmpty,
    );
    expect(find.textContaining('проверю, все ли'), findsNWidgets(4));
    await take();
    await till(t, () => surelyWhole(n).length == 4);
    await till(t, () => BackgroundWork.instance.tasks.every((x) => !x.running));
    expect(BackgroundWork.instance.tasks.last.failed, isFalse);
    expect(
      [for (final c in chaptersOf(n).skip(1)) (c.pages, c.lack)],
      [(10, 0), (4, 0), (7, 0), (9, 0)],
    );
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('by another address it is still the same chapter', (t) async {
    final (s, n) = await begin(t);
    String at(int i) => 'https://a.site/read/7/90$i.html';
    final v = t.element(find.byType(Scaffold).first).vault;
    // Each page is a file of its own, so they are told apart.
    Uint8List pic(int k) => Uint8List.fromList([..._png, k]);
    Future<Chapter> had(String no, List<int> pages) async {
      late Chapter c;
      await io(t, () async {
        final f = File('${v.store.root.path}/made_$no.zip');
        final z = Archive();
        for (final k in pages) {
          z.addFile(ArchiveFile('$k.png', pic(k).length, pic(k)));
        }
        await f.writeAsBytes(ZipEncoder().encode(z));
        final a = await v.addFileAttachment(
          n,
          f,
          name: 'x.cbz',
          kind: AttachmentKind.file,
        );
        c = Chapter(
          id: newId(),
          att: a.id,
          number: no,
          volume: '1',
          pages: pages.length,
        );
      });
      return c;
    }

    final two = await had('2', [0, 1, 2]);
    await io(t, () async {
      setChapters(n, [...chaptersOf(n), two]);
      // It came by the address the site leads to from the list.
      n.data['web'] = {
        'https://a.site/other': {
          'got': {'https://a.site/reader/7/999': two.id},
        },
      };
      await v.save(n);
    });
    s.page.pages[at(2)] = [
      for (var k = 0; k < 6; k++) _photo('https://a.site/p/2/$k.png'),
    ];
    for (var k = 0; k < 6; k++) {
      s.sites['https://a.site/p/2/$k.png'] = pic(k);
    }
    await open(t, n, 'a.site/kano');
    await t.tap(find.byKey(const Key('webGather')));
    await till(
      t,
      () => find.byKey(const Key('webFilesList')).evaluate().isNotEmpty,
    );
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.textContaining('Имя 2'));
    await t.pump();
    await t.tap(find.byKey(const Key('webChaptersTake')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('webSave')));
    await till(t, () => chaptersOf(n).length == 5);
    await till(t, () => s.page.opened.last == 'https://a.site/kano');
    final l = [
      for (final c in chaptersOf(n))
        if (c.number == '2') (c.id, c.pages),
    ];
    expect(l, [(two.id, 6)]);
    expect(surelyWhole(n), contains(two.id));
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('made small: the app is used meanwhile, it goes on', (t) async {
    final (s, n) = await begin(t);
    await open(t, n, 'a.site/kano');
    await t.tap(find.byKey(const Key('webGather')));
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.byKey(const Key('webFold')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('webMini')), findsOneWidget);
    expect(find.byKey(const Key('webAddress')), findsNothing);
    expect(find.byType(FolderScreen), findsOneWidget);
    // Nothing is pushed upon the user: it calls and waits.
    await till(t, () => find.text('Готово, нажмите').evaluate().isNotEmpty);
    expect(find.byKey(const Key('webFilesList')), findsNothing);
    await t.tap(find.byKey(const Key('webMini')));
    await till(
      t,
      () => find.byKey(const Key('webFilesList')).evaluate().isNotEmpty,
    );
    expect(find.byKey(const Key('webMini')), findsNothing);
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('webChaptersTake')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('webSave')));
    await till(t, () => find.byKey(const Key('webFold')).evaluate().isNotEmpty);
    await t.tap(find.byKey(const Key('webFold')));
    await t.pump();
    expect(find.byKey(const Key('webMini')), findsOneWidget);
    await till(t, () => chaptersOf(n).length == 5);
    // Done: it goes away by itself.
    await till(t, () => find.byKey(const Key('webMini')).evaluate().isEmpty);
    expect([for (final c in chaptersOf(n).skip(1)) c.pages], [4, 4, 4, 4]);
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('closed while it gathers: it goes on in the corner', (t) async {
    final (_, n) = await begin(t);
    await open(t, n, 'a.site/kano');
    await t.tap(find.byKey(const Key('webGather')));
    await till(
      t,
      () => find.byKey(const Key('webFilesList')).evaluate().isNotEmpty,
    );
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('webChaptersTake')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('webSave')));
    await till(t, () => find.byKey(const Key('webFold')).evaluate().isNotEmpty);
    await t.tap(find.byKey(const Key('webClose')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('webMini')), findsOneWidget);
    await till(t, () => chaptersOf(n).length == 5);
    expect([for (final c in chaptersOf(n).skip(1)) c.pages], [4, 4, 4, 4]);
    await till(t, () => find.byKey(const Key('webMini')).evaluate().isEmpty);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('pages that come late are waited for, then all the next', (
    t,
  ) async {
    final (s, n) = await begin(t);
    String at(int i) => 'https://a.site/read/7/90$i.html';
    for (var i = 1; i < 5; i++) {
      s.page.next[at(i)] = at(i + 1);
    }
    for (var i = 2; i < 6; i++) {
      s.page.said[at(i)] = 4;
      s.page.slow[at(i)] = 3;
    }
    await open(t, n, 'a.site/read/7/902.html');
    await t.tap(find.byKey(const Key('webGather')));
    await till(t, () => find.byKey(const Key('webGrid')).evaluate().isNotEmpty);
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('webDownload')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('webMore_999')));
    await t.tap(find.byKey(const Key('webMore_999')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('webSave')));
    await t.tap(find.byKey(const Key('webSave')));
    await till(t, () => find.byKey(const Key('webFold')).evaluate().isNotEmpty);
    // The back button of the phone is no «enough».
    await t.binding.handlePopRoute();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('webMini')), findsOneWidget);
    await till(t, () => chaptersOf(n).length == 5);
    expect([for (final c in chaptersOf(n).skip(1)) c.pages], [4, 4, 4, 4]);
    expect([for (final c in chaptersOf(n)) c.lack], everyElement(0));
    await t.pump(const Duration(seconds: 30));
  });

  test('the list a page carries adds what was not seen, in its order', () {
    WebPhoto p(String u) => WebPhoto(key: u, url: u, thumb: u);
    const d = 'https://a.site/p/';
    final l = withListed(
      [p('${d}1.png'), p('${d}3.png'), p('https://a.site/end.png')],
      ['${d}1.png?a', '${d}2.png?a', '${d}3.png?a', '${d}4.png?a'],
    );
    expect(
      [for (final x in l) x.url],
      [
        '${d}1.png',
        '${d}2.png?a',
        '${d}3.png',
        '${d}4.png?a',
        'https://a.site/end.png',
      ],
    );
  });

  testWidgets('an open chapter becomes a chapter and not photos', (t) async {
    final (_, n) = await begin(t);
    await open(t, n, 'a.site/read/7/902.html');
    expect(find.text('Глава 2'), findsOneWidget);
    await t.tap(find.byKey(const Key('webGather')));
    await till(t, () => find.byKey(const Key('webGrid')).evaluate().isNotEmpty);
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('webDownload')));
    await t.pumpAndSettle();
    expect(find.text('Кано'), findsWidgets);
    expect(
      t.widget<TextField>(find.byKey(const Key('webNumber'))).controller!.text,
      '2',
    );
    await t.tap(find.byKey(const Key('webSave')));
    await till(t, () => chaptersOf(n).length == 2);
    expect(chaptersOf(n).last.number, '2');
    expect(chaptersOf(n).last.pages, 4);
    // The browser is still there for the next one.
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('webAddress')), findsOneWidget);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('from a chapter on by itself, to the last one', (t) async {
    final (s, n) = await begin(t);
    String at(int i) => 'https://a.site/read/7/90$i.html';
    for (var i = 1; i < 5; i++) {
      s.page.next[at(i)] = at(i + 1);
    }
    // The site leads from the last one to the comic.
    s.page.next[at(5)] = 'https://a.site/end';
    // The name of this page says no number.
    s.page.titles[at(4)] = 'Кано';
    await open(t, n, 'a.site/read/7/902.html');
    await t.tap(find.byKey(const Key('webGather')));
    await till(t, () => find.byKey(const Key('webGrid')).evaluate().isNotEmpty);
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('webDownload')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('webMore_999')));
    await t.tap(find.byKey(const Key('webMore_999')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('webSave')));
    await t.tap(find.byKey(const Key('webSave')));
    await till(t, () => s.page.opened.last == 'https://a.site/end');
    await till(t, () => chaptersOf(n).length == 5);
    expect(
      [for (final c in chaptersOf(n)) c.number],
      ['1', '2', '3', '4', '5'],
    );
    expect(s.page.opened.skip(1), [
      for (var i = 3; i < 6; i++) at(i),
      'https://a.site/end',
    ]);
    await till(t, () => !n.data.containsKey('webLeft'));
    expect(n.data.containsKey('webLeft'), isFalse);
    expect(find.byKey(const Key('webGather')), findsOneWidget);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('broken off by closing the app: the rest is offered', (t) async {
    final (s, n) = await begin(t);
    final v = t.element(find.byType(Scaffold).first).vault;
    late Node m, hidden;
    await io(t, () async {
      // One chapter with known pages, one nobody looked into.
      await keepLeft(
        v,
        n,
        WebLeft(
          address: 'https://a.site/kano',
          agent: 'B',
          chapters: [
            (
              url: 'https://a.site/read/7/902.html',
              label: 'x',
              name: (volume: '1', number: '2', name: ''),
              photos: [
                for (var k = 0; k < 4; k++)
                  WebPhoto(
                    key: 'https://a.site/p/2/$k.png',
                    url: 'https://a.site/p/2/$k.png',
                    thumb: '',
                  ),
              ],
              openPages: false,
            ),
          ],
          links: [_l('https://a.site/read/7/903.html', '1 - 3 Имя 3')],
        ),
      );
      // Two photos of four are here.
      m = await v.createNode(NodeType.note, null, title: 'Море');
      for (final k in [0, 2]) {
        await v.attachAll(m, [
          Attachment(
            id: 'p$k',
            kind: AttachmentKind.image,
            name: '00${k + 1}.png',
            size: 1,
          ),
        ]);
      }
      m.data['web'] = {
        'x': {
          'got': {
            'https://a.site/p/4/0.png': 'p0',
            'https://a.site/p/4/2.png': 'p2',
          },
        },
      };
      final album = WebLeft(
        address: 'x',
        agent: 'B',
        photos: [
          for (var k = 0; k < 4; k++)
            WebPhoto(
              key: 'https://a.site/p/4/$k.png',
              url: 'https://a.site/p/4/$k.png',
              thumb: '',
            ),
        ],
      );
      await keepLeft(v, m, album);
      final f = await v.createNode(NodeType.folder, null, title: 'Папка');
      hidden = await v.createNode(NodeType.note, f.id, title: 'Тайна');
      await keepLeft(v, hidden, album);
      f.data['lock'] = {'salt': 'a', 'hash': 'b'};
    });
    unawaited(offerRest(t.element(find.byType(Scaffold).first)));
    await t.pumpAndSettle();
    expect(find.text('«Кано» — осталось глав: 2'), findsOneWidget);
    expect(find.text('«Море» — осталось фото: 2'), findsOneWidget);
    expect(find.textContaining('Тайна'), findsNothing);
    await t.tap(find.byKey(const Key('restYes')));
    await till(
      t,
      () =>
          chaptersOf(n).length == 3 &&
          m.attachments.length == 4 &&
          !n.data.containsKey('webLeft') &&
          !m.data.containsKey('webLeft'),
    );
    expect([for (final c in chaptersOf(n)) c.number], ['1', '2', '3']);
    // In their places and not after the others.
    expect(
      [for (final a in m.attachments) a.name],
      ['001.png', '002.png', '003.png', '004.png'],
    );
    expect(m.data.containsKey('webLeft'), isFalse);
    expect(n.data.containsKey('webLeft'), isFalse);
    expect(hidden.data.containsKey('webLeft'), isTrue);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('the comic chapters of this site went into', (t) async {
    final (_, n) = await begin(t);
    final v = t.element(find.byType(Scaffold).first).vault;
    n.data['web'] = {
      'https://a.site/reader/11490/232': {'got': {}},
    };
    expect(comicFrom(v, 'https://a.site/reader/11490/233')?.id, n.id);
    expect(comicFrom(v, 'https://a.site/reader/777/233'), isNull);
    expect(comicFrom(v, 'https://b.site/reader/11490/233'), isNull);
    // Nothing tells one comic from another there.
    n.data['web'] = {
      'https://a.site/read/232': {'got': {}},
      'https://a.site/manga/kano-chapter-5': {'got': {}},
    };
    expect(comicFrom(v, 'https://a.site/read/233'), isNull);
    expect(comicFrom(v, 'https://a.site/manga/kano-chapter-6')?.id, n.id);
    expect(comicFrom(v, 'https://a.site/manga/tori-chapter-6'), isNull);
    // What the page calls itself.
    WebChapterName name(List<String> l) =>
        openChapter('Кано', PageAhead(names: l));
    expect(name(['Глава 3', 'Кано']).number, '3');
    expect(name(['Кано', 'Кано том 2 глава 5 — читать']).number, '5');
    expect(name(['Кано 2024']).number, '');
  });

  test('how one chapter leads to the next by the address', () {
    const a = 'https://a.site/g/7/232';
    expect(stepBetween(a, 'https://a.site/g/7/233'), 1);
    expect(stepBetween(a, 'https://a.site/g/8/233'), isNull);
    expect(stepBetween(a, 'https://a.site/g/7/240'), isNull);
    expect(stepBetween(a, 'https://a.site/x/7/233'), isNull);
    expect(stepped(a, 1), 'https://a.site/g/7/233');
    expect(stepped('https://a.site/c-099/p1', 2), 'https://a.site/c-100/p1');
    final l = [
      _l('https://a.site/news/1', 'x'),
      for (var i = 5; i > 0; i--) ...[
        _l('https://a.site/read/7/$i', ''),
        _l('https://a.site/read/7/$i', 'Глава $i'),
      ],
    ];
    String of(int a, int b) => chaptersFrom(
      l,
      'https://a.site/read/7/$a',
      'https://a.site/read/7/$b',
    ).map((f) => f.url.split('/').last).join();
    expect(of(2, 3), '2345');
    expect(of(3, 2), '321');
    expect(of(5, 9), '');
  });

  Future<void> take(WidgetTester t, _Services s, {String? more}) async {
    await t.tap(find.byKey(const Key('webGather')));
    await till(t, () => find.byKey(const Key('webGrid')).evaluate().isNotEmpty);
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('webDownload')));
    await t.pumpAndSettle();
    if (more != null) {
      await t.ensureVisible(find.byKey(Key(more)));
      await t.tap(find.byKey(Key(more)));
      await t.pumpAndSettle();
      if (more == 'webTeach') return;
    }
    await t.ensureVisible(find.byKey(const Key('webSave')));
    await t.tap(find.byKey(const Key('webSave')));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
  }

  testWidgets('shown the first and the second: the rest by itself', (t) async {
    final (s, n) = await begin(t);
    String at(int i) => 'https://a.site/read/7/90$i.html';
    for (var i = 1; i < 5; i++) {
      s.page.leads[at(i)] = at(i + 1);
    }
    await open(t, n, 'a.site/read/7/902.html');
    await take(t, s, more: 'webTeach');
    expect(find.textContaining('Первая — эта (глава 2)'), findsOneWidget);
    expect(find.byKey(const Key('webTeachYes')), findsNothing);
    // The site says nothing of it: seen by what is touched.
    s.page.tap = {'from': at(2), 'n': 'A', 't': '▶'};
    s.page.address.value = at(3);
    await t.pump();
    await t.tap(find.byKey(const Key('webTeachYes')));
    await till(t, () => find.byKey(const Key('webGrid')).evaluate().isNotEmpty);
    await t.pump(const Duration(milliseconds: 400));
    expect(s.page.opened.last, at(2));
    await t.tap(find.byKey(const Key('webDownload')));
    await t.pumpAndSettle();
    // All are meant already.
    expect(
      t.widget<ChoiceChip>(find.byKey(const Key('webMore_999'))).selected,
      isTrue,
    );
    await t.ensureVisible(find.byKey(const Key('webSave')));
    await t.tap(find.byKey(const Key('webSave')));
    await till(t, () => chaptersOf(n).length == 5);
    expect(
      [for (final c in chaptersOf(n)) c.number],
      ['1', '2', '3', '4', '5'],
    );
    final v = t.element(find.byType(Scaffold).first).vault;
    expect(v.settings.webNext.keys, ['a.site']);
    expect(AppSettings.fromJson(v.settings.toJson()).webNext['a.site'], {
      'n': 'A',
      't': '▶',
    });
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('two taken one by one: it has seen how they go', (t) async {
    final (s, n) = await begin(t);
    String at(int i) => 'https://a.site/read/7/90$i.html';
    await open(t, n, 'a.site/read/7/902.html');
    await take(t, s);
    await till(t, () => chaptersOf(n).length == 2);
    // Through the list of the comic, as people go.
    s.page.address.value = 'https://a.site/kano';
    s.page.loaded.value = 10;
    s.page.loaded.value = 100;
    await t.pump(const Duration(seconds: 2));
    s.page.address.value = at(3);
    s.page.loaded.value = 10;
    s.page.loaded.value = 100;
    await t.pump(const Duration(seconds: 2));
    await take(t, s, more: 'webMore_999');
    await till(t, () => chaptersOf(n).length == 5);
    expect(
      [for (final c in chaptersOf(n)) c.number],
      ['1', '2', '3', '4', '5'],
    );
    await till(t, () => !n.data.containsKey('webLeft'));
    expect(s.page.opened.last, at(5));
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('the link of a comic is all that is given', (t) async {
    final (s, n) = await begin(t);
    unawaited(
      receiveShared(
        t.element(find.byType(Scaffold).first),
        const SharedData(text: 'https://a.site/kano'),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('shareWhole')));
    await till(t, () => find.byKey(const Key('webSave')).evaluate().isNotEmpty);
    await t.pump(const Duration(seconds: 1));
    await t.ensureVisible(find.byKey(const Key('webSave')));
    await t.tap(find.byKey(const Key('webSave')));
    await till(t, () => chaptersOf(n).length == 5);
    await till(t, () => !n.data.containsKey('webLeft'));
    expect(
      [for (final c in chaptersOf(n)) '${c.volume}-${c.number} ${c.name}'],
      ['1-1 Имя', for (var i = 2; i < 6; i++) '1-$i Имя $i'],
    );
    // The one that is there already is not gone into.
    expect(s.page.opened, [
      'https://a.site/kano',
      for (var i = 2; i < 6; i++) 'https://a.site/read/7/90$i.html',
      // Back to where it began.
      'https://a.site/kano',
    ]);
    await t.pump(const Duration(seconds: 30));
  });

  for (final chapter in [false, true]) {
    testWidgets(
      'a list of several pages is taken whole, by ${chapter ? 'its chapter' : 'its page'}',
      (t) async {
        final (s, n) = await begin(t);
        const list = 'https://a.site/kano';
        String at(int i) => 'https://a.site/read/7/90$i.html';
        // Two at a time, the last first.
        List<Map<String, Object?>> some(List<int> l) => [
          for (final i in l) _link(at(i), '1 - $i Имя $i'),
        ];
        s.page.pages[list] = some([5, 4]);
        s.page.more[list] = [
          some([3, 2]),
          some([1]),
        ];
        s.page.up = list;
        unawaited(
          receiveShared(
            t.element(find.byType(Scaffold).first),
            SharedData(text: chapter ? at(4) : list),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('shareWhole')));
        await till(
          t,
          () => find.byKey(const Key('webSave')).evaluate().isNotEmpty,
        );
        await t.pump(const Duration(seconds: 1));
        // One of the five is here already.
        expect(find.text('Глав: 4. Куда?'), findsOneWidget);
        await t.ensureVisible(find.byKey(const Key('webSave')));
        await t.tap(find.byKey(const Key('webSave')));
        await till(t, () => chaptersOf(n).length == 5);
        await till(t, () => !n.data.containsKey('webLeft'));
        expect(
          [for (final c in chaptersOf(n)) c.number],
          ['1', '2', '3', '4', '5'],
        );
        await t.pump(const Duration(seconds: 30));
      },
    );
  }

  testWidgets('tabs: one downloads while another is looked at', (t) async {
    final (s, n) = await begin(t);
    final other = _Page()
      ..pages.addAll(s.page.pages)
      ..titles['https://a.site/tori'] = 'Тори'
      ..pages['https://a.site/tori'] = [
        for (var i = 1; i < 3; i++)
          _link('https://a.site/read/7/90$i.html', '1 - $i Имя $i'),
      ];
    await open(t, n, 'a.site/kano');
    Future<void> tabs() async {
      await t.tap(find.byKey(const Key('webTabs')));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
    }

    s.tabs.add(other);
    await tabs();
    expect(find.byKey(const Key('webTab_1')), findsNothing);
    await t.tap(find.byKey(const Key('webTabNew')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('webAddress')), 'a.site/tori');
    await t.testTextInput.receiveAction(TextInputAction.go);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(other.address.value, 'https://a.site/tori');
    expect(s.page.address.value, 'https://a.site/kano');

    // The second begins and goes to the corner by itself.
    await t.tap(find.byKey(const Key('webMore')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('webWhole')));
    await till(t, () => find.byKey(const Key('webSave')).evaluate().isNotEmpty);
    await t.pump(const Duration(seconds: 1));
    await t.ensureVisible(find.byKey(const Key('webSave')));
    await t.tap(find.byKey(const Key('webSave')));
    await t.pump(const Duration(milliseconds: 300));
    await pumpIo(t);
    await till(t, () => find.byKey(const Key('webFold')).evaluate().isNotEmpty);
    await tabs();
    expect(find.byKey(const Key('webTab_1')), findsOneWidget);
    await t.tap(find.byKey(const Key('webTab_1')));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 250));
    }
    // The first is open again, the second is seen at work.
    expect(
      t.widget<TextField>(find.byKey(const Key('webAddress'))).controller!.text,
      'https://a.site/kano',
    );
    expect(find.byKey(const Key('webMini')), findsOneWidget);
    Node? made() => n.id.isEmpty
        ? null
        : t
              .element(find.byType(Scaffold).first)
              .vault
              .all
              .where((x) => x.id != n.id && chaptersOf(x).length == 2)
              .firstOrNull;
    await till(t, () => made() != null);
    await till(t, () => find.byKey(const Key('webMini')).evaluate().isEmpty);
    expect(made()!.displayTitle, 'Тори');
    // It is over and gone.
    await t.tap(find.byKey(const Key('webTabs')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('webTab_1')), findsNothing);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('tabs left behind are called back or dropped', (t) async {
    final (s, n) = await begin(t);
    await open(t, n, 'a.site/kano');
    final first = s.page;
    for (var i = 0; i < 2; i++) {
      s.tabs.add(_Page()..pages.addAll(first.pages));
      await t.tap(find.byKey(const Key('webTabs')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('webTabNew')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('webAddress')), 'a.site/$i');
      await t.testTextInput.receiveAction(TextInputAction.go);
      await t.pump(const Duration(seconds: 1));
      await t.pump();
    }
    expect(find.byKey(const Key('webTabsBack')), findsNothing);
    await t.tap(find.byKey(const Key('webClose')));
    await t.pumpAndSettle();
    expect(find.text('Вкладок: 2'), findsOneWidget);
    await t.tap(find.byKey(const Key('webTabsBack')));
    await t.pumpAndSettle();
    expect(
      t.widget<TextField>(find.byKey(const Key('webAddress'))).controller!.text,
      'https://a.site/0',
    );
    await t.tap(find.byKey(const Key('webClose')));
    await t.pumpAndSettle();
    expect(find.text('Вкладок: 1'), findsOneWidget);
    expect(first.gone, isFalse);
    await t.tap(find.byKey(const Key('webTabsDrop')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('webTabsBack')), findsNothing);
    expect(first.gone, isTrue);
    await t.pump(const Duration(seconds: 30));
  });

  group('what the site says of a comic', () {
    const list = 'https://a.site/kano';
    const said = {
      'author': ['Тори'],
      'genres': ['драма', 'Комедия'],
      'year': ['12.03.2019'],
      'release': ['продолжается'],
      'about': 'Длинный рассказ о том, что там было и чем кончилось.',
      'cover': 'https://a.site/c.png',
    };
    Future<(_Services, Node)> sheet(WidgetTester t) async {
      final (s, n) = await begin(t);
      s.page.about[list] = said;
      s.sites['https://a.site/c.png'] = _png;
      n.data['year'] = '2001';
      await open(t, n, 'a.site/kano');
      return (s, n);
    }

    testWidgets('with the chapters; what is there stays', (t) async {
      final (_, n) = await sheet(t);
      await t.tap(find.byKey(const Key('webMore')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('webWhole')));
      await till(
        t,
        () => find.byKey(const Key('webSave')).evaluate().isNotEmpty,
      );
      await t.pump(const Duration(seconds: 1));
      expect(find.byKey(const Key('webAbout_genres')), findsOneWidget);
      expect(
        t
            .widget<CheckboxListTile>(find.byKey(const Key('webAbout_year')))
            .value,
        isFalse,
      );
      await t.ensureVisible(find.byKey(const Key('webSave')));
      await t.tap(find.byKey(const Key('webSave')));
      await till(t, () => chaptersOf(n).length == 5);
      await till(t, () => !n.data.containsKey('webLeft'));
      expect(n.data['genres'], ['Драма', 'Комедия']);
      expect(n.data['author'], 'Тори');
      expect(n.data['year'], '2001');
      expect(n.data['release'], 'Продолжается');
      expect(n.text, contains('чем кончилось'));
      expect(n.data['photoId'], n.gallery.last);
      await t.pump(const Duration(seconds: 30));
    });

    testWidgets('alone, without a chapter', (t) async {
      final (s, n) = await sheet(t);
      await t.tap(find.byKey(const Key('webMore')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('webAbout')));
      await till(
        t,
        () => find.byKey(const Key('webSave')).evaluate().isNotEmpty,
      );
      await t.pump(const Duration(seconds: 1));
      await t.tap(find.byKey(const Key('webAbout_genres')));
      await t.pump();
      await t.ensureVisible(find.byKey(const Key('webSave')));
      await t.tap(find.byKey(const Key('webSave')));
      await till(t, () => n.data['photoId'] != null);
      expect(n.data['author'], 'Тори');
      expect(n.data.containsKey('genres'), isFalse);
      expect(chaptersOf(n), hasLength(1));
      expect(s.page.opened, [list]);
      await t.pump(const Duration(seconds: 30));
    });

    testWidgets('from the note: in place of the old text, tags left out', (
      t,
    ) async {
      final (s, n) = await begin(t);
      s.page.about[list] = {
        ...said,
        'kind': ['манхва'],
        'publisher': ['Kano Press'],
        'tags': ['магия', 'квест', 'система'],
        'title': 'Читать мангу Кит и море онлайн',
      };
      n.text = 'Прежнее описание.';
      n.title = '';
      n.data['web'] = {
        list: {'got': <String, Object>{}},
      };
      unawaited(aboutFromSite(t.element(find.byType(Scaffold).first), n));
      await till(
        t,
        () => find.byKey(const Key('webAboutTake')).evaluate().isNotEmpty,
      );
      await t.pump(const Duration(seconds: 1));
      await t.tap(find.byKey(const Key('webAboutTake')));
      await till(
        t,
        () => find.byKey(const Key('webSave')).evaluate().isNotEmpty,
      );
      await t.pump(const Duration(seconds: 1));
      bool on(String k) => t
          .widget<CheckboxListTile>(
            find.byKey(Key('webAbout_$k'), skipOffstage: false),
          )
          .value!;
      expect(on('tags'), isFalse);
      expect(on('about'), isFalse);
      // A note without a name gets the one of the page.
      expect(on('title'), isTrue);
      expect(find.byKey(const Key('webInstead')), findsNothing);
      for (final k in ['webAbout_about', 'webInstead', 'webSave']) {
        await t.ensureVisible(find.byKey(Key(k)));
        await t.pump(const Duration(seconds: 1));
        await t.tap(find.byKey(Key(k)));
        await t.pump();
      }
      await till(t, () => n.data['publisher'] != null);
      expect(n.data['publisher'], 'Kano Press');
      expect(n.text, said['about']);
      expect(n.tags, isEmpty);
      expect(n.title, 'Кит и море');
      await t.pump(const Duration(seconds: 30));
    });
  });

  testWidgets('chosen sites: a star, one touch, a name of its own', (t) async {
    final (s, n) = await begin(t);
    await open(t, n, 'a.site/kano');
    Map<String, dynamic> views() =>
        t.element(find.byType(WebPhotosScreen)).vault.settings.views;
    Future<void> soon() async {
      await t.pump();
      await t.pump(const Duration(seconds: 1));
    }

    await t.tap(find.byKey(const Key('webStar')));
    await soon();
    await t.tap(find.byKey(const Key('siteHome')));
    await soon();
    expect(keptSites(views()).single, (url: 'https://a.site/', name: 'a.site'));
    // The page itself beside the site.
    await t.tap(find.byKey(const Key('webStar')));
    await soon();
    expect(find.byKey(const Key('siteHome')), findsNothing);
    await t.tap(find.byKey(const Key('sitePage')));
    await soon();
    expect(keptSites(views()), hasLength(2));
    expect(find.byIcon(Icons.star), findsOneWidget);
    await t.tap(find.byKey(const Key('webStar')));
    await soon();
    expect(keptSites(views()), hasLength(1));

    await t.tap(find.byKey(const Key('webMore')));
    await soon();
    await t.tap(find.byKey(const Key('webSitesMenu')));
    await soon();
    await t.longPress(find.byKey(const Key('site_0')));
    await soon();
    await t.tap(find.byKey(const Key('site_name')));
    await soon();
    await t.enterText(find.byType(TextField).last, 'Аист');
    await t.tap(find.text('СОХРАНИТЬ'));
    await soon();
    expect(find.text('Аист'), findsOneWidget);
    final had = s.page.opened.length;
    await t.tap(find.byKey(const Key('site_0')));
    await soon();
    expect(s.page.opened.skip(had), ['https://a.site/']);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('a link shared from a browser is opened here', (t) async {
    final (s, _) = await begin(t);
    unawaited(
      receiveShared(
        t.element(find.byType(Scaffold).first),
        const SharedData(text: 'Кано https://a.site/read/7/902.html'),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('shareWeb')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(s.page.opened, ['https://a.site/read/7/902.html']);
    expect(find.text('Глава 2'), findsOneWidget);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('a page that shows nothing: it waits and says why', (t) async {
    final (s, n) = await begin(t);
    final had = s.page.pages.remove('https://a.site/read/7/902.html')!;
    await open(t, n, 'a.site/kano');
    await t.tap(find.byKey(const Key('webGather')));
    await till(
      t,
      () => find.byKey(const Key('webFilesList')).evaluate().isNotEmpty,
    );
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('webChaptersTake')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('webSave')));
    await till(
      t,
      () => find.byKey(const Key('webStuck')).evaluate().isNotEmpty,
    );
    s.page.pages['https://a.site/read/7/902.html'] = had;
    await t.tap(find.byKey(const Key('webAgain')));
    await till(t, () => chaptersOf(n).length == 5);
    expect(chaptersOf(n), hasLength(5));
    await t.pump(const Duration(seconds: 30));
  });

  test('from a chapter to its comic', () {
    final l = [
      _l('https://a.site/', 'Главная'),
      _l('https://a.site/kano/', 'Кано'),
      _l('https://a.site/read/7/901.html', '1'),
    ];
    expect(
      listAbove('https://a.site/kano/chapter-5/', l),
      'https://a.site/kano/',
    );
    expect(listAbove('https://a.site/other/chapter-5/', l), isNull);
  });

  testWidgets('«Новые главы» goes round the comics by itself', (t) async {
    final (s, n) = await begin(t);
    final v = t.element(find.byType(Scaffold).first).vault;
    await io(t, () async {
      // Taken from an open chapter: its comic is found from there.
      n.data['web'] = {
        'https://a.site/kano/5': {'got': {}},
      };
      await v.save(n);
    });
    s.page.pages['https://a.site/kano/5'] = [
      _link('https://a.site/kano', 'Кано'),
    ];
    unawaited(openNewChapters(t.element(find.byType(Scaffold).first)));
    await till(t, () => find.text('+4').evaluate().isNotEmpty);
    expect(s.page.opened, ['https://a.site/kano/5', 'https://a.site/kano']);
    expect(find.text('Главы 2, 3, 4, 5'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byKey(Key('news_${n.id}')));
    await till(
      t,
      () => find.byKey(const Key('webFilesList')).evaluate().isNotEmpty,
    );
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Выбрано 4 из 5'), findsOneWidget);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('a folder is looked at when its time comes', (t) async {
    final (s, n) = await begin(t);
    final c = t.element(find.byType(Scaffold).first);
    final v = c.vault, app = c.app;
    final nav = Navigator.of(c).widget.key! as GlobalKey<NavigatorState>;
    late Node f;
    await io(t, () async {
      f = await v.createNode(NodeType.folder, null, title: 'Кит');
      await v.move([n.id], f.id);
      n.data['web'] = {
        'https://a.site/kano': {'got': <String, String>{}},
      };
      await v.save(n);
    });
    expect(canWatch(v, f), isTrue);
    // Set by hand: on Wednesdays, one time only.
    unawaited(editWatch(c, f));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('watchDay_3')));
    await t.pump();
    await t.tap(find.byKey(const Key('watchSave')));
    await pumpIo(t);
    await t.pumpAndSettle();
    final w = WebWatch.of(f)!;
    expect(w.words, 'ср в 19:00 и 22:00');
    expect(s.scheduled.any((x) => x.title == 'Новые главы'), isTrue);
    expect(s.scheduled.any((x) => x.body.contains('Ки')), isFalse);

    final look = WebWatcher.instance;
    addTearDown(() {
      look
        ..stop()
        ..clock = DateTime.now;
    });
    final day = w.next(DateTime.now()).first;
    look
      ..clock = (() => day.subtract(const Duration(minutes: 1)))
      ..start(app, () => nav);
    await t.pump(const Duration(seconds: 5));
    expect(s.page.opened, isEmpty);
    look.clock = () => day.add(const Duration(minutes: 1));
    // It comes round every minute.
    await t.pump(const Duration(minutes: 1));
    bool said() =>
        BackgroundWork.instance.tasks.any((x) => x.result == 'Кано: 4');
    await till(t, said);
    expect(said(), isTrue);
    expect(s.page.opened, ['https://a.site/kano']);
    expect(s.page.gone, isTrue);
    expect(WebWatch.of(f)!.due(look.clock()), isFalse);
    // Not once more the next minute.
    await t.pump(const Duration(minutes: 2));
    expect(s.page.opened, hasLength(1));
    // What it saw is shown without asking the site again.
    look.stop();
    s.again();
    unawaited(openNewChapters(c));
    await t.pumpAndSettle();
    expect(find.text('+4'), findsOneWidget);
    expect(find.byKey(Key('watch_${f.id}')), findsOneWidget);
    expect(s.page.opened, isEmpty);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('the list of what is being loaded', (t) async {
    final (s, n) = await begin(t);
    final c = t.element(find.byType(Scaffold).first);
    final w = BackgroundWork.instance;
    for (final x in ['Главы: Кано', 'Главы: Тори', 'Фото с сайта: Море']) {
      final k = w.start(s, x, web: true);
      unawaited(w.webTurn(k));
      if (!k.waiting) {
        w.update(k, line: '5 из 77 · ещё примерно 1,30 ГБ', progress: 5 / 77);
      }
    }
    for (final x in ['Главы: Аист', 'Файлы с сайта']) {
      w.finish(w.start(s, x, web: true), result: 'не дошло: 2', failed: true);
      w.tasks.last.retry.addAll([() async => true, () async => true]);
    }
    await io(t, () async {
      await keepLeft(
        c.vault,
        n,
        WebLeft(
          address: 'https://a.site/kano',
          agent: '',
          links: [_l('https://a.site/r/3', '3')],
        ),
      );
    });
    unawaited(
      Navigator.push(c, MaterialPageRoute(builder: (_) => const WorkScreen())),
    );
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Качается с сайтов: 3'), findsOneWidget);
    expect(find.text('Осталось глав: 1'), findsOneWidget);
    await t.tap(find.byKey(const Key('siteNow_2')));
    await t.pump();
    expect(w.webQueue.first.title, 'Фото с сайта: Море');
    await t.scrollUntilVisible(
      find.byKey(const Key('workRetryAll')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await t.tap(find.byKey(const Key('workRetryAll')));
    await t.pump(const Duration(seconds: 1));
    expect(w.tasks.where((x) => x.result == 'Всё дошло'), hasLength(2));
    for (final x in [...w.webQueue]) {
      w.finish(x);
    }
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('a full phone: it stops, says so, and the rest waits', (t) async {
    final (s, n) = await begin(t);
    final v = t.element(find.byType(Scaffold).first).vault;
    s.free = 100 << 20;
    await open(t, n, 'a.site/kano');
    await t.tap(find.byKey(const Key('webGather')));
    await till(
      t,
      () => find.byKey(const Key('webFilesList')).evaluate().isNotEmpty,
    );
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('webChaptersTake')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('webSave')));
    bool ended() => BackgroundWork.instance.tasks.any(
      (x) => !x.running && x.title.startsWith('Главы') && x.failed,
    );
    await till(t, ended);
    expect(ended(), isTrue);
    expect(chaptersOf(n), hasLength(1));
    final said = BackgroundWork.instance.tasks.map((x) => x.result).join();
    expect(said, contains('Кончилось место'));
    expect([for (final x in waitingForRest(v)) x.id], [n.id]);
    await t.pump(const Duration(seconds: 30));
  });
}
