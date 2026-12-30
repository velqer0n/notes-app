import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:notty/app_state.dart';
import 'package:notty/data/ages.dart';
import 'package:notty/data/folder_pack.dart';
import 'package:notty/data/media_tags.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/trash_rules.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/pdf_export.dart';
import 'package:pdf/widgets.dart' as pw;

import 'fakes.dart';
import 'helpers.dart';

/// What must not be lost or shown whatever happens in between.
void main() {
  test('closed while a copy takes the place of the notebook', () async {
    final (store, v) = await newVault();
    await v.createNode(NodeType.note, null, title: 'Кит');
    await v.flush();
    final root = store.root.path;
    // Set aside, and the new one not put in yet.
    await store.root.rename('${root}_old');
    expect(await store.exists(), isFalse);
    await store.recover();
    expect((await reopen(store)).all.single.title, 'Кит');

    // Put in, but the files it needs not carried over yet.
    final old = Directory('${root}_old/files')..createSync(recursive: true);
    File('$root/meta.json').copySync('${root}_old/meta.json');
    File('${old.path}/a1.bin').writeAsBytesSync([1, 2]);
    File('${old.path}/a2.bin').writeAsBytesSync([3]);
    File('${root}_old/carry').writeAsStringSync('a1');
    await store.recover();
    expect(await store.attachmentFile('a1').readAsBytes(), [1, 2]);
    expect(await store.attachmentFile('a2').exists(), isFalse);
    expect(await Directory('${root}_old').exists(), isFalse);
    // Nothing to do: nothing is done.
    await store.recover();
    expect((await reopen(store)).all.single.title, 'Кит');
  });

  test('nothing is written over the notebook that came', () async {
    final (_, v) = await newVault();
    final n = await v.createNode(NodeType.note, null, title: 'Кит');
    await v.seal();
    final f = v.store.nodeFile(n.id);
    final was = await f.readAsBytes();
    n.title = 'Синий кит';
    await v.save(n);
    await v.flush();
    expect(await f.readAsBytes(), was);
    // It did not come: all is written after all.
    await v.unseal();
    expect((await reopen(v.store)).get(n.id)!.title, 'Синий кит');
  });

  test('a spoiled list of albums is kept aside', () async {
    final (store, v) = await newVault();
    await v.createAlbum('Море');
    await v.flush();
    await store.mediaFile.writeAsBytes(List.filled(90, 5));
    final again = await reopen(store);
    expect(again.media.albums, isEmpty);
    await again.createAlbum('Лес');
    await again.flush();
    expect(
      await File('${store.mediaFile.path}.bad').readAsBytes(),
      List.filled(90, 5),
    );
  });

  test('a copy of a folder is whole, and hidden like the original', () async {
    final (_, v) = await newVault();
    final f = await v.createFolder(null, 'Море');
    final n = await v.createNode(NodeType.note, f.id, title: 'Кит');
    await v.createNode(NodeType.note, f.id, title: 'Волна');
    await v.setAgeOfNotes([n.id], Age.adult);
    await v.saveSettings(
      v.settings.copyWith(
        views: {
          Vault.agesKey: ['ordinary'],
        },
      ),
    );
    final copy = await v.duplicate(f.id);
    final inside = v.all.where((x) => x.parentId == copy.id).toList();
    expect(inside.map((x) => x.title), unorderedEquals(['Кит', 'Волна']));
    expect(v.isAgeOut(inside.firstWhere((x) => x.title == 'Кит')), isTrue);
  });

  test('a changed picture is looked at anew, an own mark stays', () async {
    final (_, v) = await newVault();
    final n = await v.createNode(NodeType.note, null, title: 'Кит');
    final dir = await tempDir();
    final f = File('${dir.path}/a.jpg')..writeAsBytesSync([1, 2, 3]);
    final g = File('${dir.path}/b.jpg')..writeAsBytesSync([4, 5]);
    final a = await v.addFileAttachment(n, f, kind: AttachmentKind.image);
    v.media.ages[a.id] = const AgeMark(Age.adult, AgeBy.sure, full: true);
    final b = await v.replaceEdited(n, a, g, name: 'b.jpg');
    expect(v.media.ages[a.id], isNull);
    expect(v.newLooks, {a.id});
    // With the mosaic it is ordinary; back without it, it is not said so.
    v.media.ages[a.id] = const AgeMark(Age.ordinary, AgeBy.sure, full: true);
    await v.revertEdited(b);
    expect(v.media.ages[a.id], isNull);
    await v.setAge([a.id], Age.teen);
    await v.replaceEdited(n, n.attachments.single, g, name: 'c.jpg');
    expect(v.media.ages[a.id]!.age, Age.teen);
  });

  test('a reminder does not tell what is behind a password', () async {
    final s = FakeServices(await tempDir());
    final app = AppState(
      s,
      iterations: testIterations,
      autoBackupAllowed: false,
    );
    await app.init(root: await tempDir());
    await app.setup('master');
    final v = app.vault;
    final f = await v.createFolder(null, 'Тайна', password: 'xyzt');
    for (final (t, p) in [('Кит', f.id), ('Волна', null)]) {
      final n = await v.createNode(NodeType.note, p, title: t);
      n.reminder = Reminder(at: DateTime.now().add(const Duration(days: 1)));
      await v.save(n);
    }
    // The folder is open now, but the phone may lie on a table tomorrow.
    expect(v.unlockedFolders, isNotEmpty);
    expect(
      app.plannedNotifications().map((x) => x.title),
      unorderedEquals(['Напоминание', 'Волна']),
    );
    await Future.wait([app.lock(), app.lock()]);
    expect(app.isUnlocked, isFalse);
  });

  test('what is behind a password is told of nowhere', () async {
    final (_, v) = await newVault();
    final f = await v.createFolder(null, 'Тайна', password: 'xyzt');
    final title = await v.createNode(NodeType.note, f.id, title: 'Кит');
    title.tags = ['редкое'];
    await v.save(title);
    final a = await v.addFileAttachment(
      title,
      File('${(await tempDir()).path}/a.jpg')..writeAsBytesSync([1]),
      kind: AttachmentKind.image,
    );
    await v.trashAttachment(title, a.id);
    expect(knownTags(v), {'редкое'});
    expect(v.nameOf(title.id), 'Кит');
    expect(trashShown(v), hasLength(1));
    v.relockFolders();
    expect(knownTags(v), isEmpty);
    expect(v.inSight.map((n) => n.id), [f.id]);
    expect(v.nameOf(title.id), Vault.closedName);
    expect(v.nameOf('нет такой'), '');
    expect(trashShown(v), isEmpty);
    // The term goes on all the same.
    expect(trashOf(v, all: true), hasLength(1));
  });

  test('a pack says what is not in it, and is not made short', () async {
    final (_, v) = await newVault();
    final f = await v.createFolder(null, 'Море');
    final n = await v.createNode(NodeType.note, f.id, title: 'Кит');
    final dir = await tempDir();
    for (final (i, name) in ['a.jpg', 'b.jpg'].indexed) {
      await v.addFileAttachment(
        n,
        File('${dir.path}/$name')..writeAsBytesSync([1, i]),
        kind: AttachmentKind.image,
      );
    }
    await v.store.attachmentFile(n.attachments.first.id).delete();
    var lost = 0;
    Future<File> pack(Directory temp) => exportFolder(
      v,
      f,
      'пароль',
      File('${dir.path}/out.notty'),
      temp,
      iterations: testIterations,
      onLost: (n) => lost = n,
    );
    await pack(dir);
    expect(lost, 1);
    // The place it is made in is gone half-way: no pack, not a short one.
    final gone = Directory('${dir.path}/t')..createSync();
    final made = pack(gone);
    for (var i = 0; i < 400; i++) {
      final work = gone.listSync().firstOrNull;
      if (work != null) {
        gone.deleteSync(recursive: true);
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    await expectLater(made, throwsA(isA<FileSystemException>()));
  });

  test('a picture left out for its age is not in the PDF', () async {
    final (_, v) = await newVault();
    final n = await v.createNode(NodeType.note, null, title: 'Whale');
    final dir = await tempDir();
    final png = img.encodePng(img.Image(width: 8, height: 8));
    final a = await v.addFileAttachment(
      n,
      File('${dir.path}/a.png')..writeAsBytesSync(png),
      kind: AttachmentKind.image,
    );
    n.gallery = [a.id];
    await v.save(n);
    final font = pw.Font.helvetica();
    Future<bool> pictured() async {
      final f = await buildPdf(
        v,
        [('', n)],
        File('${dir.path}/a.pdf'),
        title: 'Whale',
        fonts: PdfFonts(font, font, font),
      );
      return latin1
          .decode(await f.readAsBytes())
          .contains(RegExp(r'/Subtype\s*/Image\b'));
    }

    await v.setAge([a.id], Age.adult);
    expect(await pictured(), isTrue);
    await v.saveSettings(
      v.settings.copyWith(
        views: {
          Vault.agesKey: ['ordinary'],
        },
      ),
    );
    expect(await pictured(), isFalse);
  });

  test('work that goes on after the lock spoils nothing', () async {
    final (store, v) = await newVault();
    final dir = await tempDir();
    final f = File('${dir.path}/a.txt')..writeAsStringSync('one');
    final n = await v.createNode(NodeType.note, null, title: 'Whale');
    final a = await v.addFileAttachment(n, f, kind: AttachmentKind.file);
    await v.flush();
    v.dispose();

    final now = await reopen(store);
    now.media.favorites.add(a.id);
    await now.saveMedia();
    await now.saveSettings(now.settings.copyWith(offline: true));

    // The old one knows nothing of that.
    await v.saveMedia();
    await v.saveSettings(v.settings.copyWith(offline: false));
    await v.purge(n.id);
    await v.flush();
    await expectLater(v.importFile(f), throwsA(isA<VaultClosedException>()));
    await expectLater(
      v.insertNodes([Node(id: 'x', type: NodeType.note)]),
      throwsA(isA<VaultClosedException>()),
    );

    final later = await reopen(store);
    expect(later.media.favorites, contains(a.id));
    expect(later.settings.offline, isTrue);
    expect(later.get(n.id)?.title, 'Whale');
    expect(await store.attachmentFile(a.id).exists(), isTrue);
  });
}
