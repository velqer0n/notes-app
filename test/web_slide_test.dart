import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/web_chapters.dart';
import 'package:notty/data/web_photos.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/services/web_page.dart';
import 'package:notty/ui/web/web_download.dart';
import 'package:notty/ui/web/web_pick_screen.dart';
import 'package:notty/ui/widgets/media_grid.dart';
import 'package:notty/ui/widgets/note_media.dart';

import 'fakes.dart';

class _Services extends FakeServices {
  _Services(super.root);
  final sites = <String, Uint8List>{};
  @override
  Future<WebAnswer> fetchWeb(
    String url, {
    String agent = '',
    String referer = '',
  }) async {
    final b = sites[url];
    return b == null ? WebAnswer(404, Uint8List(0)) : WebAnswer(200, b);
  }
}

Future<Uint8List> _plain(int i) async {
  final rec = ui.PictureRecorder(), r = Random(i);
  final c = Canvas(rec)..drawColor(Colors.white, BlendMode.src);
  for (var k = 0; k < 20; k++) {
    c.drawRect(
      Rect.fromLTWH(r.nextDouble() * 170, r.nextDouble() * 270, 50, 30),
      Paint()..color = Color(0xFF000000 | r.nextInt(0xFFFFFF)),
    );
  }
  final img = await rec.endRecording().toImage(200, 300);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer
      .asUint8List();
}

WebPhoto _photo(int i, {int w = 800, int h = 1150}) => WebPhoto(
  key: 'https://a.site/$i',
  url: 'https://a.site/$i.png',
  thumb: 'https://a.site/$i.png',
  width: w,
  height: h,
);

/// [pages] of a chapter, then [rest] the site advises below.
WebGathering _page(int pages, int rest, {int said = 0, bool under = true}) =>
    WebGathering()..take(
      PageLook(
        first: true,
        end: true,
        fresh: {
          for (var i = 1; i <= pages + rest; i++)
            i: i <= pages ? _photo(i) : _photo(i, w: 500, h: 700),
        },
        seq: [for (var i = 1; i <= pages + rest; i++) i],
        lists: {for (var i = 1; i <= pages + rest; i++) i: i <= pages ? 1 : 2},
        under: {
          if (under)
            for (var i = pages + 1; i <= pages + rest; i++) i,
        },
        said: said,
        tall: 1000,
        next: '',
        title: 'Кано',
      ),
    );

void main() {
  test('a chapter ends where the site says so', () {
    int pages(WebGathering g) => chapterOn(g).length;
    expect(pages(_page(64, 9)), 64);
    // No words below, but the site counts its pages.
    expect(pages(_page(12, 9, said: 12, under: false)), 12);
    // Nor that: a few of another list.
    expect(pages(_page(40, 6, under: false)), 40);
    // The user marked the part: all of it.
    expect(pages(_page(12, 3)..marked = true), 15);
  });

  test('the order is that of the page as it stands at last', () {
    final g = WebGathering();
    PageLook look(List<int> seq, Map<int, Object> fresh) => PageLook(
      first: g.length == 0,
      end: false,
      fresh: fresh,
      seq: seq,
      tall: 1,
      next: '',
      title: '',
    );
    g.take(look([1, 2], {1: _photo(3), 2: _photo(1)}));
    g.take(look([2, 3, 1], {3: _photo(2)}));
    expect([for (final p in g.photos) p.key.split('/').last], ['1', '2', '3']);
  });

  testWidgets('pages are ticked, a finger picks many, held shows one', (
    t,
  ) async {
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    late _Services s;
    await startApp(t, make: (root) => s = _Services(root));
    await setupVault(t);
    unawaited(
      Navigator.push(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(
          builder: (_) => WebPickScreen(
            found: _page(64, 8, said: 64),
            address: 'https://a.site/read/1',
            asker: WebAsker(s, '', ''),
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await pumpIo(t, rounds: 10);
    expect(find.text('Выбрано 64 из 72'), findsOneWidget);
    expect(
      find.text('Глава целиком: 64 из 64 · лишнее не отмечено: 8'),
      findsOneWidget,
    );
    expect(find.text('Не из главы: 8'), findsOneWidget);
    Offset at(int n) => t.getCenter(find.byKey(Key('webTile_$n')));
    // Sideways and two rows down: all between are off.
    final g = await t.startGesture(at(1));
    await g.moveTo(at(2));
    await t.pump();
    await g.moveTo(at(8));
    await t.pump();
    expect(find.text('Выбрано 56 из 72'), findsOneWidget);
    // Back a little: those left are as they were.
    await g.moveTo(at(3));
    await t.pump();
    expect(find.text('Выбрано 61 из 72'), findsOneWidget);
    await g.up();
    // Held, then slid: on again.
    final h = await t.startGesture(at(1));
    await t.pump(const Duration(milliseconds: 400));
    await h.moveTo(at(3));
    await t.pump();
    await h.up();
    expect(find.text('Выбрано 64 из 72'), findsOneWidget);
    // At the bottom edge it goes on by itself.
    final e = await t.startGesture(at(5));
    await t.pump(const Duration(milliseconds: 400));
    final box = t.getRect(find.byKey(const Key('webGrid')));
    await e.moveTo(Offset(box.center.dx, box.bottom - 60));
    await t.pump();
    await e.moveTo(Offset(box.center.dx, box.bottom - 5));
    for (var i = 0; i < 250; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    await e.up();
    await t.pump();
    expect(find.textContaining('Выбрано 4 из 72'), findsOneWidget);
    // Held and let go: the photo itself.
    await t.longPress(find.byKey(const Key('webTile_72')));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Фото с сайта'), findsOneWidget);
    Navigator.pop(t.element(find.byKey(const Key('webSkip'))));
    await t.pump(const Duration(seconds: 1));
    Navigator.pop(t.element(find.byKey(const Key('webGrid'))));
    await pumpIo(t, rounds: 10);
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('one photo put on the page twice: taken once or each time', (
    t,
  ) async {
    late _Services s;
    final (app, _) = await startApp(t, make: (root) => s = _Services(root));
    await setupVault(t);
    final v = app.vault;
    late Node n, m;
    late WorkTask one, all;
    final l = [for (var i = 1; i <= 4; i++) _photo(i)];
    await io(t, () async {
      for (var i = 1; i <= 4; i++) {
        s.sites['https://a.site/$i.png'] = await _plain(i == 3 ? 1 : i);
      }
      n = await v.createNode(NodeType.note, null, title: 'Море');
      m = await v.createNode(NodeType.note, null, title: 'Кит');
      one = downloadWebPhotos(v, WebAsker(s, '', ''), n, 'x', l, twins: false);
      all = downloadWebPhotos(v, WebAsker(s, '', ''), m, 'x', l);
    });
    for (var i = 0; i < 200 && (one.running || all.running); i++) {
      await pumpIo(t, rounds: 2);
    }
    expect(
      [for (final a in n.attachments) a.name],
      ['001.png', '002.png', '004.png'],
    );
    expect(one.retry, isEmpty);
    expect(one.result, 'Скачано: 3, повторов пропущено: 1');
    expect(m.attachments, hasLength(4));

    await io(t, () async {
      for (var i = 1; i <= 4; i++) {
        s.sites['https://a.site/$i.png'] = await _plain(
          9 + (i == 3 ? 1 : i) * 5,
        );
      }
    });
    // On the screen: of two the bigger one is ticked, a switch takes both.
    final g = WebGathering()
      ..take(
        PageLook(
          first: true,
          end: true,
          fresh: {
            for (var i = 1; i <= 4; i++)
              i: _photo(i, w: i == 3 ? 900 : 600, h: i == 3 ? 900 : 600),
          },
          seq: const [1, 2, 3, 4],
          tall: 1,
          next: '',
          title: 'Море',
        ),
      );
    unawaited(
      Navigator.push(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(
          builder: (_) => WebPickScreen(
            found: g,
            address: 'https://a.site/album',
            asker: WebAsker(s, '', ''),
          ),
        ),
      ),
    );
    await t.pump();
    await pumpUntil(t, find.byKey(const Key('webTwins')));
    for (var i = 0; i < 100; i++) {
      if (find.textContaining('Сверяю').evaluate().isEmpty) break;
      await pumpIo(t, rounds: 5);
    }
    expect(find.text('Выбрано 3 из 4'), findsOneWidget);
    await t.tap(find.byKey(const Key('webTwins')));
    await t.pump();
    expect(find.text('Выбрано 4 из 4'), findsOneWidget);
    await t.tap(find.byKey(const Key('webTwins')));
    await t.pump();
    // Three are square and small, one is big: a choice.
    expect(find.byKey(const Key('webSift_big')), findsNothing);
    Navigator.pop(t.element(find.byKey(const Key('webGrid'))));
    await pumpIo(t, rounds: 10);
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('only those that fit are ticked', (t) async {
    late _Services s;
    await startApp(t, make: (root) => s = _Services(root));
    await setupVault(t);
    final g = WebGathering()
      ..take(
        PageLook(
          first: true,
          end: true,
          fresh: {
            1: _photo(1, w: 900, h: 600),
            2: _photo(2, w: 600, h: 900),
            3: _photo(3, w: 200, h: 300),
            4: _photo(4, w: 800, h: 800),
          },
          seq: const [1, 2, 3, 4],
          tall: 1,
          next: '',
          title: 'Море',
        ),
      );
    unawaited(
      Navigator.push(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(
          builder: (_) => WebPickScreen(
            found: g,
            address: 'https://a.site/album',
            asker: WebAsker(s, '', ''),
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await pumpIo(t, rounds: 10);
    Future<void> tap(String k) async {
      await t.ensureVisible(find.byKey(Key('webSift_$k')));
      await t.tap(find.byKey(Key('webSift_$k')));
      await t.pump();
    }

    await tap('big');
    expect(find.text('Выбрано 3 из 4'), findsOneWidget);
    await tap('tall');
    expect(find.text('Выбрано 1 из 4'), findsOneWidget);
    // The other way round instead of none at all.
    await tap('wide');
    expect(find.text('Выбрано 1 из 4'), findsOneWidget);
    await tap('wide');
    await tap('big');
    expect(find.text('Выбрано 4 из 4'), findsOneWidget);
    expect(find.byKey(const Key('webSift_gif')), findsNothing);
    Navigator.pop(t.element(find.byKey(const Key('webGrid'))));
    await pumpIo(t, rounds: 10);
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('what came at the second try stands in its own place', (t) async {
    late _Services s;
    final (app, _) = await startApp(t, make: (root) => s = _Services(root));
    await setupVault(t);
    final v = app.vault;
    late Node n;
    late WorkTask task;
    await io(t, () async {
      for (final i in [1, 3, 4, 6]) {
        s.sites['https://a.site/$i.png'] = await _plain(i);
      }
      n = await v.createNode(NodeType.note, null, title: 'Море');
      task = downloadWebPhotos(v, WebAsker(s, '', ''), n, 'x', [
        for (var i = 1; i <= 6; i++) _photo(i),
      ]);
    });
    for (var i = 0; i < 200 && task.retry.length < 2; i++) {
      await pumpIo(t, rounds: 2);
    }
    final before = [for (final a in n.attachments) a.name];
    await io(t, () async {
      for (final i in [2, 5]) {
        s.sites['https://a.site/$i.png'] = await _plain(i);
      }
      for (final again in [...task.retry]) {
        await again();
      }
    });
    expect(before, ['001.png', '003.png', '004.png', '006.png']);
    expect(
      [for (final a in n.attachments) a.name],
      [for (var i = 1; i <= 6; i++) '00$i.png'],
    );
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('a slide upwards keeps the order; a file among photos is left', (
    t,
  ) async {
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node n;
    await io(t, () async {
      final dir = await app.services.tempDir();
      n = await v.createNode(NodeType.note, null, title: 'Море');
      for (var i = 1; i <= 8; i++) {
        final f = File('${dir.path}/$i.png');
        await f.writeAsBytes(await _plain(i));
        await v.addFileAttachment(n, f, kind: AttachmentKind.image);
      }
      final f = File('${dir.path}/x.txt');
      await f.writeAsString('x');
      await v.addFileAttachment(n, f, kind: AttachmentKind.file);
    });
    final sel = MediaSelection()
      ..set([n.attachments[5]], true)
      ..set([n.attachments[4]], true)
      ..set([n.attachments[3]], true);
    final items = [for (final a in n.attachments) (n, a)];
    sel.tidy([for (final a in n.attachments.sublist(3, 6)) a.id]);
    expect(
      [for (final it in sel.inOrder(items)) it.$2.name],
      ['4.png', '5.png', '6.png'],
    );
    unawaited(
      Navigator.push(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(
          builder: (_) => NoteMediaScreen(node: n, items: (x) => x.attachments),
        ),
      ),
    );
    await pumpIo(t, rounds: 10);
    await t.tap(find.byKey(const Key('mediaPick')));
    await pumpIo(t, rounds: 10);
    await t.tap(find.byKey(const Key('notePickAll')));
    await pumpIo(t, rounds: 10);
    expect(find.text('Выбрано 9'), findsOneWidget);
    await t.tap(find.byKey(const Key('noteRow_comic')));
    await pumpIo(t, rounds: 10);
    expect(find.text('Комикс из выбранных: 8'), findsOneWidget);
  });
}
