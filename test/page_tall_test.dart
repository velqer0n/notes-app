import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart' hide Image;
import 'package:notty/data/manga.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/ui/manga/manga_page.dart';
import 'package:notty/ui/manga/manga_reader.dart';

import 'fakes.dart';

void main() {
  testWidgets('a page of a big scan is shown whole when turned', (t) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    t.view.physicalSize = const Size(400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    late (int, int) tall, long;
    final n = await io(t, () async {
      final a = Archive();
      for (final (i, h) in [4500, 9000].indexed) {
        final b = img.encodeJpg(img.Image(width: 300, height: h), quality: 30);
        a.addFile(ArchiveFile('$i.jpg', b.length, b));
      }
      final root = await Directory.systemTemp.createTemp('notty_tall');
      File('${root.path}/Кит 1.zip').writeAsBytesSync(ZipEncoder().encode(a));
      final work = await Directory.systemTemp.createTemp('notty_tall');
      await takeIn(app.vault, (await scanFolder(root))!, null, work);
      final n = app.vault.allNotes().single;
      n.data['mangaMode'] = 'pages';
      await app.vault.save(n);
      final o = await OpenChapter.open(
        app.vault,
        services,
        chaptersOf(n).single,
      );
      Future<(int, int)> size(int page) async {
        final f = await (await o.codecOf(page)).getNextFrame();
        return (f.image.width, f.image.height);
      }

      tall = await size(0);
      long = await size(1);
      return n;
    });
    expect(tall, (300, 4500));
    expect(long.$1 / long.$2, closeTo(300 / 9000, 0.001));
    unawaited(
      readManga(t.element(find.byType(Scaffold).last), n, chaptersOf(n).single),
    );
    await pumpUntil(t, find.byType(PagePicture));
    final p = t.widget<PagePicture>(find.byType(PagePicture).first);
    expect(p.image.piece, -1);
    for (var i = 0; i < 6; i++) {
      await pumpIo(t, rounds: 10);
      await t.pump(const Duration(seconds: 3));
    }
  });
}
