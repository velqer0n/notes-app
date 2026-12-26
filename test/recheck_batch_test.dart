import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/app_state.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/ui/screens/trash_screen.dart';
import 'package:notty/ui/widgets/gallery_home.dart';
import 'package:notty/ui/widgets/now_playing.dart';
import 'package:notty/ui/widgets/video_view.dart';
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
}
