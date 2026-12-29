import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/media_library.dart';
import 'package:notty/data/media_tags.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/widgets/gallery_home.dart';
import 'package:notty/ui/widgets/photo_gallery.dart';
import 'package:notty/ui/widgets/similar_media.dart';
import 'package:notty/ui/widgets/sounds_tab.dart';

import 'fakes.dart';
import 'helpers.dart';

Finder key(String k) => find.byKey(Key(k));

Future<void> settle(WidgetTester t) async {
  await pumpIo(t);
  await t.pumpAndSettle();
}

/// What one kind of thing could do and another could not.
void main() {
  testWidgets('a folder: tags, a reminder and what it is about', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node f, n;
    await io(t, () async {
      f = await v.createNode(NodeType.folder, null, title: 'Осень');
      n = await v.createNode(NodeType.note, f.id, title: 'Кит');
      n.tags = ['море'];
      await v.save(n);
    });
    await settle(t);
    final root = t.element(find.byType(Scaffold).first);
    Future<void> act(Node x, String what) async {
      unawaited(showItemActions(root, x));
      await t.pumpAndSettle();
      if (key('action_$what').evaluate().isEmpty) {
        await t.ensureVisible(find.text('Ещё'));
        await t.tap(find.text('Ещё'));
        await t.pumpAndSettle();
      }
      await t.ensureVisible(key('action_$what'));
      await t.pumpAndSettle();
      await t.tap(key('action_$what'));
      await t.pumpAndSettle();
    }

    await act(f, 'about');
    await t.enterText(find.byType(TextField).last, 'Что смотрю осенью');
    await t.pump();
    await t.tap(find.text('СОХРАНИТЬ').last);
    await settle(t);
    expect(f.text, 'Что смотрю осенью');

    // The tag of a note is offered to a folder.
    await act(f, 'tags');
    await t.tap(find.text('море').last);
    await t.pumpAndSettle();
    await t.tap(find.text('ГОТОВО').last);
    await settle(t);
    expect(f.tags, ['море']);

    await act(n, 'rating');
    await t.tap(key('rate_8'));
    await settle(t);
    expect(n.rating, 8);
    await act(n, 'rating');
    await t.tap(key('rate_0'));
    await settle(t);
    expect(n.rating, 0);

    f.reminder = Reminder(
      at: v.clock().add(const Duration(days: 2)),
      text: 'Глянь',
    );
    await io(t, () => v.save(f));
    expect(v.upcomingReminders().single.$1.id, f.id);
    unawaited(openNode(root, f));
    await settle(t);
    expect(key('folderAbout'), findsOneWidget);
    expect(find.text('Что смотрю осенью'), findsOneWidget);
    expect(find.text('#море'), findsOneWidget);
    expect(find.textContaining('Глянь'), findsOneWidget);
    // Found by its words and its tag.
    expect(f.searchText.toLowerCase(), contains('осенью'));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a photo held in a note does what an open one does', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node n;
    await io(t, () async {
      final d = await tempDir();
      n = await v.createNode(NodeType.note, null, title: 'Кит');
      final p = await writeImage('${d.path}/a.bmp', 0x336699);
      await v.addFileAttachment(n, File(p.path), kind: AttachmentKind.image);
    });
    await settle(t);
    final id = n.attachments.single.id;
    final root = t.element(find.byType(Scaffold).first);
    unawaited(photoMenu(root, n, id, [id], () {}));
    await t.pumpAndSettle();
    for (final k in ['share', 'album', 'who', 'translate', 'info']) {
      expect(key('photo_$k'), findsOneWidget, reason: k);
    }
    await t.ensureVisible(key('photo_favorite'));
    await t.pumpAndSettle();
    await t.tap(key('photo_favorite'));
    await settle(t);
    expect(v.media.favorites, {id});
    unawaited(photoMenu(root, n, id, [id], () {}));
    await t.pumpAndSettle();
    expect(find.text('Убрать из избранного'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('an album stands first, goes out whole', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late MediaAlbum one, two;
    late Node n;
    await io(t, () async {
      final d = await tempDir();
      n = await v.createNode(NodeType.note, null, title: 'Кит');
      for (final (i, c) in [0x336699, 0x993311].indexed) {
        final p = await writeImage('${d.path}/$i.bmp', c);
        await v.addFileAttachment(n, File(p.path), kind: AttachmentKind.image);
      }
      one = await v.createAlbum('Первый');
      two = await v.createAlbum('Второй');
      for (final al in [one, two]) {
        await v.addToAlbum(al, [
          for (final a in n.attachments) MediaRef(n.id, a.id),
        ]);
      }
    });
    expect(MediaAlbum.fromJson(two.toJson()).pinned, isFalse);
    final root = t.element(find.byType(Scaffold).first);
    unawaited(
      Navigator.push(
        root,
        MaterialPageRoute<void>(
          builder: (_) => AlbumScreen(title: two.name, album: two),
        ),
      ),
    );
    await settle(t);
    Future<void> pick(String k) async {
      await t.tap(key('albumMenu'));
      await t.pumpAndSettle();
      await t.ensureVisible(key(k));
      await t.pumpAndSettle();
      await t.tap(key(k));
      await settle(t);
    }

    await pick('albumPin');
    expect(two.pinned, isTrue);
    expect(MediaAlbum.fromJson(two.toJson()).pinned, isTrue);
    // Two pictures of other colours are no copies; it looks here only.
    await pick('album_same');
    expect(find.byType(SimilarScreen), findsOneWidget);
    expect(find.textContaining('«Второй»'), findsWidgets);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a playlist behind a password', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late MediaAlbum al;
    await io(t, () async {
      final d = await tempDir();
      final n = await v.createNode(NodeType.note, null, title: 'Кит');
      final f = await File('${d.path}/a.mp3').writeAsBytes(List.filled(50, 7));
      await v.addFileAttachment(n, f, kind: AttachmentKind.audio);
      al = await v.createAlbum('Тихое', kind: 'playlist');
      await v.addToAlbum(al, [MediaRef(n.id, n.attachments.single.id)]);
    });
    unawaited(v.setAlbumPassword(al, 'abcd'));
    for (var i = 0; i < 40 && !al.isLocked; i++) {
      await pumpIo(t);
    }
    await pumpIo(t);
    expect(al.isLocked, isTrue);
    v.unlockedAlbums.clear();
    final root = t.element(find.byType(Scaffold).first);
    unawaited(
      Navigator.push(
        root,
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: SoundsTab(query: '')),
        ),
      ),
    );
    await settle(t);
    expect(find.text('под паролем'), findsOneWidget);
    expect(find.text('Все звуки · 0'), findsOneWidget);
    await t.tap(key('playlistCard_Тихое'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'abcd');
    await t.pump();
    await t.tap(find.text('ОТКРЫТЬ'));
    await pumpUntil(t, find.byType(PlaylistScreen));
    await t.pumpAndSettle();
    await t.tap(key('playlistMenu'));
    await t.pumpAndSettle();
    await t.tap(key('playlistLock'));
    await settle(t);
    expect(al.isLocked, isFalse);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('tags of single photos: many at once, found and filtered', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node n, m;
    await io(t, () async {
      final d = await tempDir();
      n = await v.createNode(NodeType.note, null, title: 'Кит');
      n.tags = ['море'];
      await v.save(n);
      for (final (i, c) in [0x336699, 0x993311, 0x229922].indexed) {
        final p = await writeImage('${d.path}/$i.bmp', c);
        await v.addFileAttachment(n, File(p.path), kind: AttachmentKind.image);
      }
      final [a, b, c] = n.attachments;
      await tagFiles(v, {a.id, b.id}, add: ['закат']);
      await tagFiles(v, {b.id, c.id}, add: ['лодка']);
      await tagFiles(v, {c.id}, add: ['зря']);
      await tagFiles(v, {c.id}, drop: ['зря']);
      // It stays with the file in another note as well.
      m = await v.createNode(NodeType.note, null, title: 'Другая');
      await v.shareAttachmentTo(m, a);
      await tagFiles(v, {a.id}, add: ['утро']);
    });
    expect(m.attachments.single.tags, ['закат', 'утро']);
    final [a, b, c] = n.attachments;
    expect(knownTags(v), {'море', 'закат', 'лодка', 'утро'});
    expect(commonTags([a, b]), ['закат']);
    expect(Attachment.fromJson(b.toJson()).tags, ['закат', 'лодка']);
    expect(n.searchText, contains('лодка'));
    expect(mediaMatches((n, c), '#лод'), isTrue);
    expect(mediaMatches((n, c), 'закат'), isFalse);
    expect(mediaMatches((n, c), '#'), isFalse);

    final root = t.element(find.byType(Scaffold).first);
    unawaited(
      Navigator.push(
        root,
        MaterialPageRoute<void>(
          builder: (_) => const AlbumScreen(title: '#закат', tag: 'закат'),
        ),
      ),
    );
    await settle(t);
    expect(key('gridTile_${a.id}'), findsOneWidget);
    expect(key('gridTile_${b.id}'), findsOneWidget);
    expect(key('gridTile_${c.id}'), findsNothing);
    await t.tap(key('albumTag_лодка'));
    await settle(t);
    expect(key('gridTile_${a.id}'), findsNothing);
    expect(key('gridTile_${b.id}'), findsOneWidget);
    // One tag for what is picked.
    unawaited(editFileTags(root, [b, c]));
    await t.pumpAndSettle();
    expect(find.text('Теги на выбранные: 2'), findsOneWidget);
    await t.tap(find.text('море').last);
    await t.pumpAndSettle();
    await t.tap(find.text('ГОТОВО').last);
    await settle(t);
    expect(b.tags, ['закат', 'лодка', 'море']);
    expect(c.tags, ['лодка', 'море']);
    await t.pumpWidget(const SizedBox());
  });
}
