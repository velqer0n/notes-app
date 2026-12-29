import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/author_of.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';

void main() {
  testWidgets('all in a folder gets the author it is named after', (t) async {
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node folder, sub, photos, comic, other, anime, plain;
    await io(t, () async {
      final dir = await services.tempDir();
      Future<Node> add(Node to, String title, Map<String, dynamic> d) async {
        final n = await v.createNode(NodeType.note, to.id, title: title);
        n.data.addAll(d);
        await v.save(n);
        return n;
      }

      folder = await v.createNode(NodeType.folder, null, title: 'kano');
      sub = await v.createNode(NodeType.folder, folder.id, title: 'Ещё');
      photos = await add(folder, 'Рисунки', {});
      final f = await writeImage('${dir.path}/a.png', 0x203040);
      await v.addFileAttachment(photos, f, kind: AttachmentKind.image);
      comic = await add(sub, 'Кит', {'template': 'title', 'kind': 'Манга'});
      other = await add(folder, 'Пруд', {
        'template': 'title',
        'kind': 'Манга',
        'author': 'tori',
      });
      anime = await add(folder, 'Ветер', {
        'template': 'title',
        'kind': 'Аниме',
      });
      plain = await add(folder, 'Список', {});
    });
    await t.pumpAndSettle();

    Future<void> open() async {
      final done = showItemActions(
        t.element(find.byType(Scaffold).first),
        folder,
      );
      unawaited(done);
      await t.pumpAndSettle();
      final line = find.text('Автор всему внутри');
      if (line.evaluate().isEmpty) {
        await t.ensureVisible(find.text('Ещё').last);
        await t.tap(find.text('Ещё').last);
        await t.pumpAndSettle();
      }
      await t.ensureVisible(line);
      await t.pumpAndSettle();
      await t.tap(line);
      await t.pumpAndSettle();
    }

    await open();
    expect(
      t.widget<TextField>(find.byKey(const Key('authorName'))).controller!.text,
      'kano',
    );
    expect(
      find.text('Здесь комиксы и книги: 2, заметки с фото: 1'),
      findsOneWidget,
    );
    expect(find.textContaining('Пруд — tori'), findsOneWidget);
    await t.tap(find.byKey(const Key('authorSave')));
    await pumpUntil(t, find.text('Автор «kano»: 2'));
    expect(photos.str('author'), 'kano');
    expect(comic.str('author'), 'kano');
    // Another author stays until told; a studio and a list are not touched.
    expect(other.str('author'), 'tori');
    expect(anime.str('author'), '');
    expect(plain.str('author'), '');
    expect(authorHere(v, sub.id), 'kano');
    expect(v.search('kano').map((n) => n.id), contains(photos.id));

    await t.tap(find.text('ОТМЕНИТЬ'));
    await pumpIo(t);
    expect(photos.data.containsKey('author'), isFalse);
    expect(comic.data.containsKey('author'), isFalse);
    expect(authorHere(v, sub.id), '');
    await t.pump(const Duration(seconds: 12));
    await t.pumpAndSettle();

    await open();
    await t.tap(find.byKey(const Key('authorReplace')));
    await t.tap(find.byKey(const Key('authorLater')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('authorSave')));
    await pumpUntil(t, find.text('Автор «kano»: 3'));
    expect(other.str('author'), 'kano');
    expect(authorHere(v, folder.id), '');
    await t.pump(const Duration(seconds: 12));
  });
}
