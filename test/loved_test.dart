import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/loved.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/widgets/gallery_home.dart';
import 'package:notty/ui/widgets/media_grid.dart';
import 'package:notty/ui/widgets/note_media.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  test('«выбрать все»: without the loved, then with them, then none', () {
    final on = <int>{};
    ({bool clear, List<int> left, List<int> pick}) tap() {
      final r = pickNext([1, 2, 3], on.contains, (x) => x == 2);
      if (r.clear) on.clear();
      on.addAll(r.pick);
      return r;
    }

    expect(tap().left, [2]);
    expect(on, {1, 3});
    tap();
    expect(on, {1, 2, 3});
    tap();
    expect(on, isEmpty);
    // Nothing but the loved: they are what is meant.
    expect(pickNext([2], on.contains, (_) => true).pick, [2]);
  });

  test('what lies behind a password is counted, not named', () async {
    final (_, v) = await newVault();
    final box = await v.createNode(NodeType.folder, null, title: 'Лето');
    final n = await v.createNode(NodeType.note, box.id, title: 'Тайна');
    await v.toggleStar(n.id);
    expect(lovedIn(v, [box]).single.name, 'Тайна');
    await v.setFolderPassword(box.id, '1234');
    v.relockFolders();
    expect(lovedIn(v, [box]).single.name, isNull);
  });

  testWidgets('a folder with a favourite inside asks, showing it', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    late Node box, plain, inner;
    late Attachment heart;
    await io(tester, () async {
      box = await v.createNode(NodeType.folder, null, title: 'Лето');
      final deep = await v.createNode(NodeType.folder, box.id, title: 'Море');
      inner = await v.createNode(NodeType.note, deep.id, title: 'Пляж');
      plain = await v.createNode(NodeType.note, null, title: 'Список');
      final f = File('${(await tempDir()).path}/a.pdf')..writeAsStringSync('x');
      heart = await v.addFileAttachment(
        inner,
        f,
        kind: AttachmentKind.file,
        name: 'Закат.pdf',
      );
      await v.toggleFavorite(heart.id);
    });
    await tester.pumpAndSettle();
    expect(lovedHolders(v), containsAll([box.id, inner.id]));
    expect(lovedHolders(v), isNot(contains(plain.id)));

    BuildContext ctx() => tester.element(find.byType(Scaffold).last);
    unawaited(deleteItems(ctx(), [box.id]));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lovedAsk')), findsOneWidget);
    expect(find.text('Закат.pdf'), findsOneWidget);
    await tester.tap(find.text('ОТМЕНА'));
    await tester.pumpAndSettle();
    expect(box.isTrashed, isFalse);

    // Nothing loved in it: a note goes without a question, as before.
    await io(tester, () async => unawaited(deleteItems(ctx(), [plain.id])));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(plain.isTrashed, isTrue);

    // The file by itself; and «выбрать все» leaves it out, saying so.
    unawaited(deleteAttachments(ctx(), inner, [heart]));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lovedAsk')), findsOneWidget);
    await tester.tap(find.text('ОТМЕНА'));
    await tester.pumpAndSettle();
    expect(inner.attachments, hasLength(1));
    final sel = MediaSelection();
    final other = Attachment(
      id: 'o',
      kind: AttachmentKind.file,
      name: 'b',
      createdAt: DateTime(2026),
    );
    pickAllBut(v, sel, [(inner, heart), (inner, other)]);
    expect((sel.has(heart), sel.has(other)), (false, true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Избранное не отмечено: 1'), findsOneWidget);
    await tester.tap(find.text('ОТМЕТИТЬ'));
    expect(sel.has(heart), isTrue);

    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('«Избранное»: photos and videos apart, sounds by themselves', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      final n = await v.createNode(NodeType.note, null, title: 'Море');
      final d = await tempDir();
      for (final (i, (k, name)) in [
        (AttachmentKind.image, 'a.jpg'),
        (AttachmentKind.video, 'b.mp4'),
        (AttachmentKind.video, 'c.mp4'),
        (AttachmentKind.audio, 'd.mp3'),
      ].indexed) {
        final f = File('${d.path}/$name')..writeAsBytesSync([1, 2, i]);
        final a = await v.addFileAttachment(n, f, kind: k, name: name);
        await v.toggleFavorite(a.id);
      }
    });
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(lovedMedia(v).map((it) => it.$2.name), ['c.mp4', 'b.mp4', 'a.jpg']);
    Future<void> turn() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> show() async {
      unawaited(
        Navigator.push<void>(
          tester.element(find.byType(Scaffold).last),
          MaterialPageRoute(
            builder: (_) => const AlbumScreen(title: 'Избранное', loved: true),
          ),
        ),
      );
      await pumpIo(tester);
      await turn();
    }

    await show();
    expect(find.text('Все · 3'), findsOneWidget);
    expect(find.text('Звуки · 1'), findsOneWidget);
    expect(find.text('Видео · 2'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('albumKind_video')));
    await turn();
    await tester.tap(find.byKey(const Key('albumKind_video')));
    await turn();
    await tester.tap(find.byKey(const Key('lovedSort')));
    await turn();
    await tester.tap(find.byKey(const Key('lovedSort_size')));
    await turn();
    // Opened again it is as it was left.
    Navigator.pop(tester.element(find.byType(Scaffold).last));
    await turn();
    await show();
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const Key('albumKind_video')))
          .selected,
      isTrue,
    );
    expect(app.settings.views['lovedSort'], 'size');
    await tester.ensureVisible(find.byKey(const Key('lovedSounds')));
    await turn();
    await tester.tap(find.byKey(const Key('lovedSounds')));
    await pumpIo(tester);
    await turn();
    expect(find.text('d'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('any ready album is put in order, and back to front', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    late List<MediaItem> list;
    await io(tester, () async {
      final n = await v.createNode(NodeType.note, null, title: 'Блич');
      final dir = await tempDir();
      for (final (name, size) in [
        ('б.mp4', 10),
        ('а.mp4', 30),
        ('в.mp4', 20),
      ]) {
        final f = File('${dir.path}/$name')
          ..writeAsBytesSync(List.filled(size, size));
        await v.addFileAttachment(n, f, kind: AttachmentKind.video, name: name);
      }
      list = [for (final a in n.attachments) (n, a)];
    });
    await pumpIo(tester);
    unawaited(
      Navigator.of(tester.element(find.byType(Scaffold).first)).push(
        MaterialPageRoute<void>(
          builder: (_) => AlbumScreen(title: 'Видео', items: list),
        ),
      ),
    );
    Future<void> turn() async {
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    await turn();
    List<String> names() => [
      for (final (_, a)
          in tester.widget<MediaGrid>(find.byType(MediaGrid)).items)
        a.name.substring(0, 1),
    ];
    Future<void> pick(String how) async {
      await tester.tap(find.byKey(const Key('lovedSort')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('lovedSort_$how')));
      await turn();
    }

    expect(names(), ['б', 'а', 'в']);
    // No picture can be taken of these: the name says what it is.
    expect(find.text('а'), findsOneWidget);
    await pick('size');
    expect(names(), ['а', 'в', 'б']);
    await pick('back');
    expect(names(), ['б', 'в', 'а']);
    await pick('name');
    expect(names(), ['в', 'б', 'а']);
    expect(app.settings.views['sortVideo'], 'name');

    // Found by name, and all of the found picked at once.
    await tester.tap(find.byKey(const Key('albumFind')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('albumSearch')), 'А.mp');
    await turn();
    expect(names(), ['а']);
    Future<void> menu(String what) async {
      await tester.tap(find.byKey(const Key('albumMenu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(what)));
      await turn();
    }

    await menu('albumPickAll');
    expect(find.text('Выбрано 1'), findsOneWidget);
    // Back: first the picked, then the search, then the album.
    await tester.binding.handlePopRoute();
    await turn();
    expect(find.text('Выбрано 1'), findsNothing);
    expect(names(), ['а']);
    await tester.binding.handlePopRoute();
    await turn();
    expect(names(), hasLength(3));
    await menu('albumPickAll');
    expect(find.text('Выбрано 3'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await turn();
    await menu('albumAsList');
    expect(tester.widget<MediaGrid>(find.byType(MediaGrid)).list, isTrue);
  });
}
