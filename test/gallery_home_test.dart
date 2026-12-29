import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/drawer_items.dart';
import 'package:notty/ui/screens/app_drawer.dart';
import 'package:notty/ui/widgets/gallery_home.dart';
import 'package:notty/ui/widgets/media_grid.dart';

import 'fakes.dart';
import 'helpers.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

void main() {
  test('the gallery joins the menu of someone who set it up before', () {
    final ids = visibleDrawerItems(['home', 'favorites', 'trash'])
        .map((d) => d.id)
        .toList();
    expect(ids.indexOf('gallery'), ids.indexOf('favorites') + 1);
    // Hidden once, hidden for good.
    final hid = visibleDrawerItems(['home', 'favorites', '-gallery']);
    expect(hid.map((d) => d.id), isNot(contains('gallery')));
  });

  test('hidden from the gallery stays in its note and comes back', () async {
    final (_, v) = await newVault();
    final n = await v.createNode(NodeType.note, null, title: 'Тайтл');
    final dir = await tempDir();
    final f = File('${dir.path}/p.png')..writeAsBytesSync(_png);
    final a = await v.addFileAttachment(n, f, kind: AttachmentKind.image);
    expect(allMedia(v).map((it) => it.$2.id), [a.id]);
    v.media.hidden.add(a.id);
    expect(allMedia(v), isEmpty);
    expect(allMedia(v, hiddenOnly: true).single.$2.id, a.id);
    expect(v.get(n.id)!.attachments.single.id, a.id);
    v.media.hidden.remove(a.id);
    expect(allMedia(v), hasLength(1));
  });

  test('headings by day, month and year', () async {
    await initializeDateFormatting('ru');
    final now = DateTime(2026, 12, 27, 0, 30);
    String day(DateTime d) => DateSplit.day.title(d, now);
    expect(day(DateTime(2026, 12, 27)), 'Сегодня');
    // An hour ago, and yet yesterday.
    expect(day(DateTime(2026, 12, 26, 23, 50)), 'Вчера');
    expect(day(DateTime(2026, 12, 25, 1)), 'Позавчера');
    expect(day(DateTime(2026, 12, 24)), '24 декабря, чт');
    expect(day(DateTime(2025, 12, 24)), startsWith('24 декабря 2025'));
    expect(DateSplit.month.title(DateTime(2026, 12, 1), now), 'Декабрь 2026');
    expect(DateSplit.year.title(DateTime(2025, 3), now), '2025');
  });

  testWidgets('everything between two picked, and back', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final n = Node(id: 'n', type: NodeType.note);
    final items = [
      for (var i = 0; i < 12; i++)
        (
          n,
          Attachment(
            id: 'a$i',
            name: 'Файл $i',
            size: 1,
            kind: AttachmentKind.file,
          ),
        ),
    ];
    final sel = MediaSelection();
    unawaited(
      Navigator.push(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: MediaGrid(items: items, selection: sel),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(app.isUnlocked, isTrue);
    final button = find.byKey(const Key('pickBetween'));
    Future<void> tile(int i) async {
      await t.tap(find.byKey(Key('gridTile_a$i')));
      await t.pumpAndSettle();
    }

    await t.longPress(find.byKey(const Key('gridTile_a8')));
    await t.pumpAndSettle();
    expect(button, findsNothing);
    await tile(2);
    expect(find.text('Выбрать всё между · 5'), findsOneWidget);
    await t.tap(button);
    await t.pumpAndSettle();
    // From the first ticked to the second, upwards here.
    expect(sel.inOrder(items).map((it) => it.$2.id), [
      for (var i = 8; i >= 2; i--) 'a$i',
    ]);
    expect(button, findsNothing);
    await t.tap(find.text('ВЕРНУТЬ'));
    await t.pumpAndSettle();
    expect(sel.length, 2);
    // Neighbours have nothing between them.
    sel.clear();
    sel.toggle(items[4].$2);
    sel.toggle(items[5].$2);
    await t.pumpAndSettle();
    expect(button, findsNothing);
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('pick, add to an own album, trash and restore', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final n = (await tester.runAsync(() async {
      final n = await v.createNode(NodeType.note, null, title: 'Бой');
      final dir = await tempDir();
      for (final (i, name) in [
        'Серия 2 · 01:00',
        'Серия 1 · 00:10',
        'Серия 1 · 00:20',
      ].indexed) {
        final f = File('${dir.path}/$i.png')..writeAsBytesSync(_png);
        await v.addFileAttachment(n, f, kind: AttachmentKind.image, name: name);
      }
      return n;
    }))!;
    final ids = [for (final a in v.get(n.id)!.attachments) a.id];
    unawaited(
      Navigator.push(
        tester.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(builder: (_) => const GalleryHome()),
      ),
    );
    await pumpIo(tester);
    await tester.pumpAndSettle();
    for (final id in ids) {
      expect(find.byKey(Key('gridTile_$id')), findsOneWidget);
    }

    // By day until told otherwise.
    Finder heading(String s) => find.text(s, findRichText: true);
    expect(heading('Сегодня  3'), findsOneWidget);
    await tester.tap(find.byKey(const Key('galleryMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dateSplit_year')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(heading('${DateTime.now().year}  3'), findsOneWidget);
    expect(app.settings.views['dateSplit'], 'year');

    // By episode: headings in episode order.
    await tester.tap(find.byKey(const Key('galleryMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gallerySort_episode')));
    await tester.pumpAndSettle();
    final y1 = tester
        .getTopLeft(find.text('Серия 1  2', findRichText: true))
        .dy;
    final y2 = tester
        .getTopLeft(find.text('Серия 2  1', findRichText: true))
        .dy;
    expect(y1, lessThan(y2));

    // Hold one, tap another: two picked; into a new album.
    await tester.longPress(find.byKey(Key('gridTile_${ids[0]}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('gridTile_${ids[1]}')));
    await tester.pumpAndSettle();
    expect(find.text('Выбрано 2'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pickAlbum')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('albumNew')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Банкаи');
    await tester.pump();
    await tester.tap(find.byKey(const Key('promptOk')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final al = v.media.albums.single;
    expect(al.name, 'Банкаи');
    expect(al.items.map((r) => r.att), unorderedEquals([ids[0], ids[1]]));
    // A reference, not a copy: the note keeps its three.
    expect(v.get(n.id)!.attachments, hasLength(3));

    // To the trash and back to the same place.
    await tester.longPress(find.byKey(Key('gridTile_${ids[2]}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pickMore')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pickTrash')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(n.id)!.attachments, hasLength(2));
    expect(find.byKey(Key('gridTile_${ids[2]}')), findsNothing);

    await tester.tap(find.byKey(const Key('galleryTrash')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('gridTile_${ids[2]}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('trashRestore')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.media.trash, isEmpty);
    expect(v.get(n.id)!.attachments.map((a) => a.id), ids);

    // The album shows its two, in its own order.
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('galleryTabAlbums')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('albumCard_Банкаи')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byType(AlbumScreen), findsOneWidget);
    expect(find.byKey(Key('gridTile_${ids[0]}')), findsOneWidget);
    expect(find.byKey(Key('gridTile_${ids[2]}')), findsNothing);
  });

  testWidgets('folders as albums: Блич › Готей 13 › 11 отряд › Зараки', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    Future<T> io<T>(Future<T> Function() f) async =>
        (await tester.runAsync(f)) as T;
    final dir = await io(tempDir);
    var i = 0;
    Future<Node> note(String title, String parent, {int photos = 1}) async {
      final n = await io(
        () => v.createNode(NodeType.note, parent, title: title),
      );
      for (var k = 0; k < photos; k++) {
        final f = File('${dir.path}/${i++}.png')..writeAsBytesSync(_png);
        await io(() => v.addFileAttachment(n, f, kind: AttachmentKind.image));
      }
      return n;
    }

    Future<Node> folder(String title, String? parent) =>
        io(() => v.createNode(NodeType.folder, parent, title: title));
    final bleach = await folder('Блич', null);
    final gotei = await folder('Готей 13', bleach.id);
    final s11 = await folder('11 отряд', gotei.id);
    final s6 = await folder('6 отряд', gotei.id);
    await note('Зараки', s11.id);
    await note('Бьякуя', s6.id);
    await note('Ичиго', bleach.id, photos: 2);
    unawaited(
      Navigator.push(
        tester.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(builder: (_) => const GalleryHome()),
      ),
    );
    await pumpIo(tester);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.tap(find.byKey(const Key('galleryTabAlbums')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('albumCard_Блич')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('albumCard_Блич')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    // All of Блич, and what is inside: the folder first, then Ичиго.
    expect(find.textContaining('Всё в «Блич» · 4 · '), findsOneWidget);
    final inner = find.byKey(const Key('folderAlbumInner'));
    expect(
      tester
          .getTopLeft(
            find.descendant(of: inner, matching: find.text('Готей 13')),
          )
          .dx,
      lessThan(
        tester
            .getTopLeft(
              find.descendant(of: inner, matching: find.text('Ичиго')),
            )
            .dx,
      ),
    );

    // Too few to be shown apart; a third one, and they are.
    expect(find.text('Показать все'), findsNothing);
    await note('Айзен', bleach.id);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('innerAll')));
    await tester.pumpAndSettle();
    Finder card(String t) => find.byKey(Key('albumCard_$t'));
    double at(String t) =>
        tester.getTopLeft(card(t)).dy * 1000 + tester.getTopLeft(card(t)).dx;
    expect(at('Готей 13') < at('Ичиго') && at('Ичиго') < at('Айзен'), true);
    await tester.tap(find.byKey(const Key('allSetsSort')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('По названию'));
    await tester.pumpAndSettle();
    expect(at('Айзен') < at('Готей 13') && at('Готей 13') < at('Ичиго'), true);
    await tester.tap(find.text('Заметки · 2'));
    await tester.pumpAndSettle();
    expect(card('Готей 13'), findsNothing);
    await tester.enterText(find.byKey(const Key('allSetsFind')), 'ичи');
    await tester.pumpAndSettle();
    expect(card('Айзен'), findsNothing);
    expect(card('Ичиго'), findsOneWidget);
    await tester.tap(find.byType(BackButton).last);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('albumCard_Готей 13')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('Всё в «Готей 13» · 2 · '), findsOneWidget);
    await tester.tap(find.byKey(const Key('albumCard_11 отряд')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('albumCard_Зараки')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('folderAlbumInner')), findsNothing);
    expect(find.byType(MediaGrid), findsOneWidget);
    final path = find.byKey(const Key('folderAlbumPath'));
    expect(
      find.descendant(of: path, matching: find.text('11 отряд')),
      findsOneWidget,
    );

    // A step of the path goes back to that album.
    await tester.tap(find.descendant(of: path, matching: find.text('Блич')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('Всё в «Блич» · 5 · '), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(AlbumScreen), findsNothing);
  });

  testWidgets('picking: no tabs, no side menu; pinched to six it scrolls', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    // Pictures being read turn a wheel: nothing to wait the end of.
    Future<void> calm() async {
      await pumpIo(t, rounds: 4);
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 60));
      }
    }

    await t.runAsync(() async {
      final n = await v.createNode(NodeType.note, null, title: 'Бой');
      final dir = await tempDir();
      for (var i = 0; i < 90; i++) {
        final f = File('${dir.path}/$i.png')..writeAsBytesSync(_png);
        await v.addFileAttachment(
          n,
          f,
          kind: AttachmentKind.image,
          name: 'Кадр $i',
        );
      }
      await v.createNode(NodeType.folder, null, title: 'Папка');
    });
    unawaited(
      Navigator.of(t.element(find.byType(Scaffold).first)).push<void>(
        MaterialPageRoute(
          builder: (_) => const WithDrawer(child: GalleryHome()),
        ),
      ),
    );
    final grid = find.byType(MediaGrid);
    // The tab is remembered from the test before.
    final all = find.byKey(const Key('galleryTabAll'));
    await pumpUntil(t, all);
    await calm();
    await t.tap(all);
    await calm();
    await pumpUntil(t, grid);
    await calm();
    final tiles = find.descendant(
      of: grid,
      matching: find.byWidgetPredicate((w) => '${w.key}'.contains('gridTile_')),
    );
    double side() => t.getSize(tiles.first).width;
    final wide = t.getSize(grid).width;

    Future<void> pinch(double from, double to) async {
      final c = t.getCenter(grid);
      final a = await t.startGesture(c - Offset(from / 2, 0), pointer: 11);
      final b = await t.startGesture(c + Offset(from / 2, 0), pointer: 12);
      await t.pump();
      for (var i = 1; i <= 8; i++) {
        final d = from + (to - from) * i / 8;
        await a.moveTo(c - Offset(d / 2, 0));
        await b.moveTo(c + Offset(d / 2, 0));
        await t.pump(const Duration(milliseconds: 16));
      }
      await a.up();
      await b.up();
      await calm();
    }

    await pinch(300, 60);
    expect(side(), closeTo(wide / 6, 4));
    expect(app.settings.galleryColumns, 6);
    expect(find.byType(Drawer), findsNothing);
    // Pinched again to where it is: it still scrolls after that.
    await pinch(300, 60);
    final scroll = t.state<ScrollableState>(
      find.descendant(of: grid, matching: find.byType(Scrollable)).first,
    );
    await t.drag(grid, const Offset(0, -200));
    await calm();
    expect(scroll.position.pixels, greaterThan(50));

    // A short hold picks; from then on fingers sideways only pick.
    final first = Offset(wide / 12, t.getCenter(grid).dy);
    final g = await t.startGesture(first);
    await t.pump(const Duration(milliseconds: 320));
    await g.up();
    await calm();
    expect(find.text('Выбрано 1'), findsOneWidget);
    await t.flingFrom(first + const Offset(4, 110), Offset(wide * 0.6, 0), 900);
    await calm();
    expect(find.byType(Drawer), findsNothing);
    expect(find.text('Выбрано 1'), findsNothing);
    expect(find.textContaining('Выбрано'), findsOneWidget);
    await t.flingFrom(
      Offset(wide - 20, first.dy - 120),
      Offset(-wide * 0.6, 0),
      900,
    );
    await calm();
    expect(find.byKey(const Key('albumsList')), findsNothing);
    expect(tiles, findsWidgets);
    // Let go: the menu opens again.
    await t.tap(find.byIcon(Icons.close).first);
    await calm();
    await t.tap(find.byKey(const Key('galleryTabAlbums')));
    await calm();
    final card = find.byKey(const Key('albumCard_Мои кадры'));
    final was = t.getSize(card).width;
    final list = find.byKey(const Key('albumsList'));
    final c = t.getCenter(list);
    final a = await t.startGesture(c - const Offset(150, 0), pointer: 21);
    final b = await t.startGesture(c + const Offset(150, 0), pointer: 22);
    await t.pump();
    await a.moveTo(c - const Offset(40, 0));
    await b.moveTo(c + const Offset(40, 0));
    await t.pump();
    await a.up();
    await b.up();
    await calm();
    expect(t.getSize(card).width, lessThan(was * 0.7));
    expect(t.takeException(), isNull);
  });
}
