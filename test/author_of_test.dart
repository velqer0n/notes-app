import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/author_of.dart';
import 'package:notty/data/common_data.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';
import 'helpers.dart';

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
      final line = find.text('Общие данные для всего внутри');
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

    Future<void> tapAt(String key) async {
      final f = find.byKey(Key(key));
      await t.scrollUntilVisible(
        f,
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('commonData')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await open();
    // The name of the folder is offered, not written by itself.
    expect(find.text('Заполните хотя бы одно поле'), findsOneWidget);
    await t.tap(find.byKey(const Key('common_author_kano')));
    await t.pumpAndSettle();
    expect(find.text('Комиксы и книги · 2'), findsOneWidget);
    expect(find.text('tori · 1, пусто у 2'), findsOneWidget);
    await t.enterText(find.byKey(const Key('common_langs')), 'Русский');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('commonSave')));
    await pumpUntil(t, find.text('Изменено: 3, своё осталось у 1'));
    expect(photos.str('author'), 'kano');
    expect(comic.str('author'), 'kano');
    // Another author stays until told; a studio and a list are not touched.
    expect(other.str('author'), 'tori');
    expect(other.data['langs'], ['Русский']);
    expect(photos.data.containsKey('langs'), isFalse);
    expect(anime.str('author'), '');
    expect(plain.str('author'), '');
    expect(authorHere(v, sub.id), 'kano');
    expect(v.search('kano').map((n) => n.id), contains(photos.id));
    // What comes in later gets it too, its own goes first.
    final late1 =
        Node(
            id: 'x',
            type: NodeType.note,
            parentId: sub.id,
            createdAt: v.clock(),
            updatedAt: v.clock(),
          )
          ..data.addAll({
            'template': 'title',
            'langs': ['Китайский'],
          });
    fillFromFolders(v, late1);
    expect(
      (late1.str('author'), late1.data['langs'].single),
      ('kano', 'Китайский'),
    );

    await t.tap(find.text('ОТМЕНИТЬ'));
    await pumpIo(t);
    expect(photos.data.containsKey('author'), isFalse);
    expect(comic.data.containsKey('langs'), isFalse);
    expect(authorHere(v, sub.id), '');
    await t.pump(const Duration(seconds: 12));
    await t.pumpAndSettle();

    await open();
    await t.tap(find.byKey(const Key('common_author_kano')));
    await tapAt('commonReplace');
    await tapAt('commonLater');
    await t.tap(find.byKey(const Key('commonSave')));
    await pumpUntil(t, find.text('Изменено: 3'));
    expect(other.str('author'), 'kano');
    expect(authorHere(v, folder.id), '');
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('several at once: lists grow, the rest only where empty', (
    t,
  ) async {
    await t.runAsync(() async {
      final (_, v) = await newVault();
      Future<Node> add(Map<String, dynamic> d, List<String> tags) async {
        final n = await v.createNode(NodeType.note, null, title: 'x');
        n.data.addAll({'template': 'title', 'kind': 'Манга', ...d});
        n.tags = tags;
        await v.save(n);
        return n;
      }

      final a = await add(
        {
          'genres': ['Драма'],
          'year': '2020',
        },
        ['море'],
      );
      final b = await add({}, []);
      final put = {
        'genres': ['драма', 'Школа'],
        'year': ['2021'],
        'tags': ['море', 'лето'],
      };
      final done = await giveCommon(v, [a, b], put);
      expect(a.data['genres'], ['Драма', 'Школа']);
      expect((a.str('year'), b.str('year'), done.kept), ('2020', '2021', 1));
      expect(a.tags, ['море', 'лето']);
      await takeCommonBack(v, done);
      expect(a.tags, ['море']);
      expect(b.data.containsKey('genres'), isFalse);
      await giveCommon(v, [a, b], put, replace: true);
      expect((a.str('year'), a.data['genres'].length), ('2021', 2));
    });
  });
}
