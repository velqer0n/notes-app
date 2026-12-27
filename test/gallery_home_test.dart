import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/drawer_items.dart';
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
    expect(find.textContaining('Всё в «Блич» · 4 · '), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(AlbumScreen), findsNothing);
  });
}
