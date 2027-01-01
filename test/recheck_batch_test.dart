import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/ages.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/app_state.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/data/story.dart';
import 'package:notty/ui/screens/trash_screen.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/story/story_add.dart';
import 'package:notty/ui/widgets/attachments_view.dart' show openOther;
import 'package:notty/ui/widgets/media_grid.dart';
import 'package:notty/ui/widgets/gallery_home.dart';
import 'package:notty/ui/widgets/now_playing.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/ui/widgets/video_view.dart';
import 'package:notty/ui/widgets/work_bar.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'fakes.dart';
import 'helpers.dart' show tempDir, testIterations;

void main() {
  test('photos stay as they are, whatever the old default wrote down', () {
    expect(
      AppSettings.fromJson({'compressImages': true}).compressImages,
      false,
    );
    final on = const AppSettings().copyWith(compressImages: true);
    expect(AppSettings.fromJson(on.toJson()).compressImages, true);
  });

  testWidgets('an album of a character bears his name, not of a battle with '
      'the same photo', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    await io(t, () async {
      final hero = await v.createNode(
        NodeType.note,
        null,
        title: 'Ичиго',
        template: 'character',
      );
      final f = File('${v.store.root.path}/a.png');
      await writeImage(f.path, 0xff0000);
      final a = await v.addFileAttachment(hero, f, kind: AttachmentKind.image);
      final fight = await v.createNode(
        NodeType.note,
        null,
        title: '21 · Ичиго против Аскина',
        template: 'event',
      );
      await v.shareAttachmentTo(fight, a);
    });
    unawaited(
      Navigator.of(t.element(find.byType(Scaffold).first))
          .push(MaterialPageRoute<void>(builder: (_) => const GalleryHome())),
    );
    await pumpIo(t);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('galleryTabAlbums')));
    await pumpIo(t);
    await t.pumpAndSettle();
    await t.dragUntilVisible(
      find.text('Персонажи · 1'),
      find.byKey(const Key('albumsList')),
      const Offset(0, -200),
    );
    await t.pumpAndSettle();
    expect(find.text('Ичиго'), findsWidgets);
  });

  testWidgets('a preview is made once, kept, and made anew for another frame', (
    t,
  ) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    await io(t, () async {
      final n = await v.createNode(NodeType.note, null, title: 'В');
      final f = File('${v.store.root.path}/v.mp4');
      await f.writeAsBytes([...'VID1'.codeUnits, ...List.filled(400000, 0)]);
      final a = await v.addFileAttachment(n, f, kind: AttachmentKind.video);
      final one = await VideoStills.of(v, s, a);
      expectSync(one, isNotNull);
      expectSync(one!.length, greaterThan(Duration.zero));
      expectSync(s.framesTaken, hasLength(1));
      // After a lock the picture comes from the vault, no video unpacked.
      VideoStills.forget();
      expectSync((await VideoStills.of(v, s, a))!.jpg, one.jpg);
      expectSync(s.framesTaken, hasLength(1));
      a.still = 3000;
      await VideoStills.of(v, s, a);
      expectSync(s.framesTaken, hasLength(2));
      // Nothing unpacked is left lying about.
      expectSync((await s.tempDir()).listSync(), isEmpty);
      // It goes with its video.
      expectSync(v.store.stillFile(a.id).existsSync(), isTrue);
      await v.removeAttachment(n, a.id);
      await v.flush();
      expectSync(v.store.stillFile(a.id).existsSync(), isFalse);
    });
  });

  testWidgets('a preview of a big video needs only its beginning', (t) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    await io(t, () async {
      final n = await v.createNode(NodeType.note, null, title: 'В');
      // Else its tile on the home screen takes a frame as well.
      n.data['cover'] = 'none';
      List<int> atom(String type, int size) => [
        ...(ByteData(4)..setUint32(0, size)).buffer.asUint8List(),
        ...type.codeUnits,
      ];
      Future<Attachment> video(String name, List<String> order) async {
        final b = Uint8List(20 << 20);
        var at = 0;
        for (final x in order) {
          final size = x == 'mdat' ? 19 << 20 : 1000;
          b.setAll(at, atom(x, size));
          at += size;
        }
        final f = File('${v.store.root.path}/$name')..writeAsBytesSync(b);
        return v.addFileAttachment(n, f, kind: AttachmentKind.video);
      }

      final quick = await video('q.mp4', ['ftyp', 'moov', 'mdat']);
      final slow = await video('s.mp4', ['ftyp', 'mdat', 'moov']);
      final seen = <int>[];
      s.onFrame = (path) {
        seen.add(File(path).lengthSync());
        return true;
      };
      expectSync(await VideoStills.of(v, s, quick), isNotNull);
      expectSync(await VideoStills.of(v, s, slow), isNotNull);
      expectSync(seen, [8 << 20, 20 << 20]);
      // The beginning was not enough: the whole is taken.
      VideoStills.forget();
      quick.still = 500;
      seen.clear();
      s.onFrame = (path) {
        seen.add(File(path).lengthSync());
        return seen.length > 1;
      };
      expectSync(await VideoStills.of(v, s, quick), isNotNull);
      expectSync(seen, [8 << 20, 20 << 20]);
      expectSync((await s.tempDir()).listSync(), isEmpty);
    });
  });

  testWidgets('what the last run left unpacked goes at the start', (t) async {
    await t.runAsync(() async {
      final root = await tempDir();
      final s = FakeServices(root);
      final tmp = await s.tempDir();
      File('${tmp.path}/big.mp4').writeAsStringSync('x');
      Directory('${tmp.path}_voiced').createSync();
      Directory('${root.path}/mine').createSync();
      final app = AppState(s, iterations: testIterations);
      await app.init();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(File('${tmp.path}/big.mp4').existsSync(), isFalse);
      expect(Directory('${tmp.path}_voiced').existsSync(), isFalse);
      expect(Directory('${root.path}/mine').existsSync(), isTrue);
    });
  });

  testWidgets('a finger goes across the picture faster than the player: it '
      'stops where the finger did', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Attachment a;
    late Node n;
    await io(t, () async {
      n = await v.createNode(NodeType.note, null, title: 'В');
      final f = File('${v.store.root.path}/v.mp4');
      await f.writeAsBytes([...'VID1'.codeUnits, ...List.filled(400000, 0)]);
      a = await v.addFileAttachment(n, f, kind: AttachmentKind.video);
    });
    final fake = FakeVideo();
    VideoPlayerPlatform.instance = fake;
    unawaited(
      Navigator.of(t.element(find.byType(Scaffold).first)).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoViewer(node: n, videos: [a], initial: 0),
        ),
      ),
    );
    await pumpUntil(t, find.byKey(const Key('videoSeek')));
    await pumpIo(t);
    final before = fake.seeks.length;
    await t.timedDragFrom(
      t.getCenter(find.byKey(const Key('videoPages'))),
      const Offset(120, 0),
      const Duration(milliseconds: 300),
    );
    await pumpIo(t);
    expect(fake.seeks.length, greaterThan(before));
    expect(fake.seeks.last, greaterThan(Duration.zero));
  });

  testWidgets('over a bar at the bottom there is no second gap', (t) async {
    double? under;
    Widget at(bool bar, {double keys = 0}) => MediaQuery(
      data: MediaQueryData(
        padding: const EdgeInsets.only(bottom: 40),
        viewPadding: const EdgeInsets.only(bottom: 40),
        viewInsets: EdgeInsets.only(bottom: keys),
      ),
      child: Builder(
        builder: (c) => aboveBar(
          c,
          bar: bar,
          child: Builder(
            builder: (c) {
              under = MediaQuery.paddingOf(c).bottom;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    await t.pumpWidget(at(false));
    expect(under, 40);
    await t.pumpWidget(at(true));
    expect(under, 0);
  });

  testWidgets('over the bar of a load too, and it hides from the keyboard', (
    t,
  ) async {
    BackgroundWork.instance.reset();
    addTearDown(BackgroundWork.instance.reset);
    double? under;
    Widget at(double keys) => MaterialApp(
      builder: (c, _) => MediaQuery(
        data: MediaQueryData(
          padding: const EdgeInsets.only(bottom: 40),
          viewInsets: EdgeInsets.only(bottom: keys),
        ),
        child: WorkBar(
          navigator: () => null,
          child: Builder(
            builder: (c) {
              under = MediaQuery.paddingOf(c).bottom;
              return const SizedBox();
            },
          ),
        ),
      ),
      home: const SizedBox(),
    );
    await t.pumpWidget(at(0));
    expect(under, 40);
    final root = (await t.runAsync(tempDir))!;
    final w = BackgroundWork.instance;
    final task = w.start(FakeServices(root), 'Загрузка');
    await t.pump();
    expect(find.byKey(const Key('workBar')), findsOneWidget);
    expect(under, 0);
    await t.pumpWidget(at(300));
    expect(find.byKey(const Key('workBar')), findsNothing);
    w.finish(task, result: 'Готово');
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('an album shows only photos or only videos', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late List<MediaItem> items;
    await io(t, () async {
      final n = await v.createNode(NodeType.note, null, title: 'В');
      final p = File('${v.store.root.path}/a.png');
      await writeImage(p.path, 0xff0000);
      final f = File('${v.store.root.path}/v.mp4');
      await f.writeAsBytes([...'VID1'.codeUnits, ...List.filled(4000, 0)]);
      items = [
        (n, await v.addFileAttachment(n, p, kind: AttachmentKind.image)),
        (n, await v.addFileAttachment(n, f, kind: AttachmentKind.video)),
      ];
    });
    unawaited(
      Navigator.of(t.element(find.byType(Scaffold).first)).push(
        MaterialPageRoute<void>(
          builder: (_) => AlbumScreen(title: 'А', items: items),
        ),
      ),
    );
    await pumpIo(t);
    await t.pumpAndSettle();
    List<MediaItem> shown() =>
        t.widget<MediaGrid>(find.byType(MediaGrid)).items;
    expect(shown(), hasLength(2));
    await t.tap(find.byKey(const Key('albumKind_video')));
    await t.pumpAndSettle();
    expect(shown().single.$2.kind, AttachmentKind.video);
    await t.tap(find.byKey(const Key('albumKind_image')));
    await t.pumpAndSettle();
    expect(shown().single.$2.kind, AttachmentKind.image);
    await t.tap(find.byKey(const Key('albumKind_all')));
    await t.pumpAndSettle();
    expect(shown(), hasLength(2));
  });

  testWidgets('a book lying in a note as a file becomes a story, the file '
      'stays and can be given back', (t) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node n;
    late Attachment a;
    const text = 'Стоял на краю деревни дом.\n\nНикто в нём не жил.';
    await io(t, () async {
      n = await v.createNode(NodeType.note, null, title: 'Файлы');
      final f = File('${v.store.root.path}/Дом.txt');
      await f.writeAsString(text);
      a = await v.addFileAttachment(n, f, kind: AttachmentKind.file);
    });
    unawaited(openOther(t.element(find.byType(Scaffold).first), a, node: n));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('bookStory')));
    await pumpUntil(t, find.byKey(const Key('keepOk')));
    await t.tap(find.byKey(const Key('keepOk')));
    for (var i = 0; i < 40 && !v.allNotes().any(isStory); i++) {
      await pumpIo(t, rounds: 5);
    }
    await pumpIo(t);
    final story = v.allNotes().singleWhere(isStory);
    expect(n.attachments.single.id, a.id);
    final raw = originalsOf(story).single;
    expect(raw.name, 'Дом.txt');
    final out = File('${v.store.root.path}/back.txt');
    await io(t, () => v.exportAttachment(raw.id, out));
    expect(out.readAsStringSync(), text);
    expect(s, isNotNull);
  });

  testWidgets('several books held in a note become one story of volumes', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node n;
    await io(t, () async {
      n = await v.createNode(NodeType.note, null, title: 'Файлы');
      for (final i in [10, 2, 1]) {
        final f = File('${v.store.root.path}/Клинок. Том $i.txt');
        await f.writeAsString('Глава 1\n\nНачало $i.\n\nГлава 2\n\nКонец $i.');
        await v.addFileAttachment(n, f, kind: AttachmentKind.file);
      }
    });
    unawaited(openNode(t.element(find.byType(Scaffold).first), n));
    await pumpIo(t);
    await t.pumpAndSettle();
    // The three dots: holding a file picks it.
    await t.tap(find.byIcon(Icons.more_vert).hitTestable().at(1));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('bookStories')), findsOneWidget);
    await t.tap(find.byKey(const Key('attPick')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('notePickAll')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('notePickMore')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('notePick_books')));
    await pumpUntil(t, find.byKey(const Key('booksOne')));
    await t.tap(find.byKey(const Key('booksOne')));
    await pumpUntil(t, find.byKey(const Key('keepOk')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('keepOk')));
    for (var i = 0; i < 40 && !v.allNotes().any(isStory); i++) {
      await pumpIo(t, rounds: 5);
    }
    // The files themselves go in after the text.
    final story = v.allNotes().singleWhere(isStory);
    for (var i = 0; i < 40 && originalsOf(story).length < 3; i++) {
      await pumpIo(t, rounds: 5);
    }
    await pumpIo(t);
    expect(story.title, 'Клинок');
    expect(volumesOf(story).map((x) => x.name), [
      'Клинок. Том 1',
      'Клинок. Том 2',
      'Клинок. Том 10',
    ]);
    expect(storyParts(story), hasLength(6));
    expect(storyParts(story).last.text, 'Конец 10.');
    expect(originalsOf(story), hasLength(3));
  });

  testWidgets('a locked folder in the trash asks its password for a peek', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    await t.runAsync(() async {
      final f = await v.createFolder(null, 'Тайное');
      final n = await v.createNode(NodeType.note, f.id, title: 'Внутри');
      n.text = 'слова заметки';
      await v.save(n);
      await v.setFolderPassword(f.id, '123');
      v.relockFolders();
      await v.trash(f.id);
    });
    unawaited(
      Navigator.of(t.element(find.byType(Scaffold).first))
          .push(MaterialPageRoute<void>(builder: (_) => const TrashScreen())),
    );
    await pumpIo(t);
    await t.pumpAndSettle();
    await t.tap(find.text('Тайное'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('trashPeek')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(find.text('Внутри'), findsNothing);
    await t.enterText(find.byType(TextField).last, '123');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await pumpUntil(t, find.text('Внутри'));
    await t.pumpAndSettle();
    await t.tap(find.text('Внутри'));
    await t.pumpAndSettle();
    expect(find.textContaining('слова заметки'), findsOneWidget);
  });

  testWidgets('one note goes for good only after the question, too', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node f, n;
    await io(t, () async {
      f = await v.createFolder(null, 'Старое');
      n = await v.createNode(NodeType.note, f.id, title: 'Внутри');
      final file = File('${(await tempDir()).path}/shown.txt')
        ..writeAsStringSync('x');
      await v.addFileAttachment(n, file, kind: AttachmentKind.file);
      final film = await v.addFileAttachment(
        n,
        file,
        name: 'not to be seen.mp4',
        kind: AttachmentKind.video,
      );
      final calm = await v.addFileAttachment(
        n,
        file,
        name: 'calm.mp4',
        kind: AttachmentKind.video,
      );
      await v.setAge([film.id], Age.adult);
      await v.setAge([calm.id], Age.ordinary);
      await v.trash(f.id);
      await v.saveSettings(
        v.settings.copyWith(
          views: {
            'askPurge': true,
            Vault.agesKey: ['ordinary'],
          },
        ),
      );
    });
    unawaited(
      Navigator.of(t.element(find.byType(Scaffold).first))
          .push(MaterialPageRoute<void>(builder: (_) => const TrashScreen())),
    );
    await pumpIo(t);
    await t.pumpAndSettle();
    // A look inside does not tell of what is left out for its age.
    await t.tap(find.text('Старое'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('trashPeek')));
    await t.pumpAndSettle();
    expect(find.text('Вложений: 2'), findsOneWidget);
    await t.tap(find.text('Внутри'));
    await t.pumpAndSettle();
    expect(find.text('shown.txt'), findsOneWidget);
    expect(find.text('calm.mp4'), findsOneWidget);
    expect(find.text('not to be seen.mp4'), findsNothing);
    Navigator.of(t.element(find.byType(Scaffold).last))
      ..pop()
      ..pop();
    await t.pumpAndSettle();

    await t.tap(find.text('Старое'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('trashDelete')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(find.text('Пароль от Notty'), findsOneWidget);
    expect(v.get(n.id), isNotNull);
  });
}
