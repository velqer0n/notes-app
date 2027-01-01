import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/page_looks.dart' show FoundPage;
import 'package:notty/data/page_who.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/data/phone_folder.dart' show putChapter, sealed;
import 'package:notty/data/vault.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';

/// A chapter with these pages, each named by a number.
Future<Chapter> _chapter(
  Vault v,
  Node n,
  Directory dir,
  String no,
  List<Uint8List> pages,
) async {
  final a = Archive();
  for (final (i, b) in pages.indexed) {
    a.addFile(ArchiveFile('${i + 1}.png', b.length, b));
  }
  final f = File('${dir.path}/$no.zip')
    ..writeAsBytesSync(ZipEncoder().encode(a));
  final c = Chapter(id: newId(), number: no);
  await putChapter(v, n, c, await v.importFile(f));
  return c;
}

void main() {
  testWidgets('a page marked in a comic is in the note of the character', (
    t,
  ) async {
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node comic, who, hidden;
    late List<(int, String)> keys;
    var before = 0;
    late List<Uint8List> pages;
    FoundPage? found;
    await io(t, () async {
      final dir = await services.tempDir();
      pages = [
        for (var i = 1; i < 5; i++)
          await (await writeImage(
            '${dir.path}/p$i.png',
            0x203040 * i,
            width: 40,
            height: 60,
          )).readAsBytes(),
      ];
      comic = await v.createNode(
        NodeType.note,
        null,
        title: 'Кано',
        template: 'title',
      );
      who = await v.createNode(
        NodeType.note,
        null,
        title: 'Тори',
        template: 'character',
      );
      who.text = 'Заметка';
      who.data['rating'] = 9;
      await v.save(who);
      final c = await _chapter(v, comic, dir, '1', pages);
      await _chapter(v, comic, dir, '2', [pages[1]]);
      final z = await PageZip.open(sealed(v, c.att));
      keys = [for (final (i, e) in z.pages().indexed) (i, pageKey(e))];
      await markPages(v, comic, c.id, [keys[2], keys[0]], {who.id: true});
    });
    late Node f;
    late Chapter h;
    await io(t, () async {
      final dir = await services.tempDir();
      // The same in a folder behind a password is told to nobody.
      f = await v.createNode(NodeType.folder, null, title: 'Тайное');
      hidden = await v.createNode(
        NodeType.note,
        f.id,
        title: 'Закрытый',
        template: 'title',
      );
      h = await _chapter(v, hidden, dir, '1', pages);
      await markPages(v, hidden, h.id, [keys[1]], {who.id: true});
      before = pagesWith(v, who.id).length;
    });
    f.data['lock'] = {'salt': 'a', 'hash': 'b'};
    v.unlockedFolders.add(f.id);
    expect(before, 3);
    expect(
      [for (final (n, x) in pagesWith(v, who.id)) (n.title, x.page)],
      [('Кано', 0), ('Кано', 2)],
    );
    await io(t, () async {
      // Its chapter is gone, the same page stands in another one.
      final x = PageWho('no', 0, keys[1].$2, {who.id});
      found = await openPageWho(v, comic, x);
    });
    expect((found!.chapter.number, found!.page), ('1', 1));

    unawaited(openNode(t.element(find.byType(Scaffold).first), who));
    await pumpIo(t);
    await t.pumpAndSettle();
    await t.tap(find.text('Фото 2'));
    await t.pumpAndSettle();
    await pumpUntil(t, find.text('Глава 1, стр. 3'));
    expect(find.text('На страницах комиксов: 2'), findsOneWidget);
    await pumpIo(t);
    await t.pumpAndSettle();
    await t.tap(find.text('Глава 1, стр. 3'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('foundRead')), findsOneWidget);

    await io(t, () async {
      await markPages(v, comic, 'x', [keys[0], keys[2]], {who.id: false});
    });
    expect(comic.data.containsKey('pageWho'), isFalse);
    expect(pagesWith(v, who.id), isEmpty);
  });
}
