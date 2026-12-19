import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/drawer_items.dart';
import 'package:notty/ui/widgets/gallery_home.dart';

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
}
