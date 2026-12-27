import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/core/crypto.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/move_in.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/data/vault_store.dart';
import 'package:notty/ui/media_add.dart';
import 'package:notty/ui/widgets/toasts.dart';

import 'fakes.dart';
import 'helpers.dart';

Uint8List _bytes(int n) =>
    Uint8List.fromList([for (var i = 0; i < n; i++) (i * 31 + i ~/ 997) & 255]);

const _mb = 1 << 20;

void main() {
  late VaultStore store;
  late Vault v;
  late File f;
  late Uint8List was;

  Future<MoveIn> start(int size) async {
    (store, v) = await newVault();
    f = File('${(await tempDir()).path}/film.mp4');
    was = _bytes(size);
    f.writeAsBytesSync(was);
    return MoveIn(
      v,
      MoveRecord(
        id: 'one',
        path: f.path,
        nodeId: 'n',
        name: 'film.mp4',
        size: size,
        kind: AttachmentKind.video,
      ),
    );
  }

  Future<Uint8List> kept() =>
      v.cipher.decryptFileToBytes(store.attachmentFile('one'));

  for (final size in [5, _mb, 8 * _mb, 9 * _mb + 77]) {
    test('moved by pieces whole: $size', () async {
      final m = await start(size);
      await m.run();
      expect(await kept(), was);
      expect(
        await v.cipher.decryptChunkAt(store.attachmentFile('one'), 0),
        was.sublist(0, size < _mb ? size : _mb),
      );
      expect(m.rec.cut.lengthSync(), 0);
      await m.done();
      expect(f.existsSync() || m.rec.cut.existsSync(), isFalse);
      expect(await MoveIn.pending(v), isEmpty);
    });
  }

  test('broken off, it goes on where it was; nothing is lost', () async {
    final m = await start(9 * _mb + 77);
    var asked = 0;
    await expectLater(
      m.run(onPart: (_, _) => ++asked < 2),
      throwsA(isA<FileStoppedException>()),
    );
    // The end is here already, the beginning still in the phone.
    expect(m.rec.cut.lengthSync(), 2 * _mb);
    expect(f.existsSync(), isFalse);

    // Another start of the app; the last piece had been written twice.
    v = await reopen(store);
    final again = (await MoveIn.pending(v)).single;
    expect(again.name, 'film.mp4');
    await MoveIn(v, again).run();
    expect(await kept(), was);
    // Broken off once more before the note was saved: it is all here.
    await MoveIn(v, (await MoveIn.pending(v)).single).run();
    await MoveIn(v, again).done();
    expect(await MoveIn.pending(v), isEmpty);
  });

  test('an original touched meanwhile is left alone', () async {
    final m = await start(9 * _mb + 77);
    f.writeAsBytesSync([1], mode: FileMode.append);
    await expectLater(m.run(), throwsA(isA<CorruptDataException>()));
    expect(f.lengthSync(), was.length + 1);
  });

  test('emptied folders go, others and the main ones stay', () async {
    final root = (await tempDir()).path;
    File file(String s) => File('$root/$s')
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
    file('Download/Комиксы/Б/3.jpg');
    final gone = [
      file('Download/Комиксы/А/1.jpg'),
      file('Download/Комиксы/Б/2.jpg'),
      file('DCIM/4.jpg'),
    ];
    for (final f in gone) {
      f.deleteSync();
    }
    final paths = [for (final f in gone) f.path];
    await dropEmptied(paths, '$root/Download/Комиксы', root);
    await dropEmptied(paths, '$root/DCIM', root);
    expect(Directory('$root/Download/Комиксы/А').existsSync(), isFalse);
    expect(File('$root/Download/Комиксы/Б/3.jpg').existsSync(), isTrue);
    expect(Directory('$root/DCIM').existsSync(), isTrue);
  });

  testWidgets('moved into a note, also when there is hardly any room', (
    t,
  ) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    addTearDown(MediaAdder.instance.reset);
    final v = app.vault;
    s.phoneOpen = true;
    File phone(String name, List<int> b) =>
        File('${s.phoneRoot.path}/Download/$name')
          ..createSync(recursive: true)
          ..writeAsBytesSync(b);
    final n = await io(
      t,
      () => v.createNode(NodeType.note, null, title: 'Поездка'),
    );
    Future<void> add(File f, {bool move = true}) async {
      await io(t, () => MediaAdder.instance.add(v, s, n, [f], move: move));
      await waitAdded(t);
    }

    // Copied: it may be deleted from the phone after.
    final a = phone('a.mp4', _bytes(3000));
    await add(a, move: false);
    expect(a.existsSync(), isTrue);
    final toast = Toasts.instance.items.last;
    expect(toast.action!.label, 'УДАЛИТЬ С ТЕЛЕФОНА');
    toast.action!.onPressed();
    for (var i = 0; i < 40 && a.existsSync(); i++) {
      await pumpIo(t, rounds: 5);
    }
    expect(a.existsSync(), isFalse);

    // Moved with room enough.
    final b = phone('b.mp4', _bytes(4000));
    await add(b);
    expect(b.existsSync(), isFalse);

    // No room for a copy: by pieces.
    s.free = 80 << 20;
    final c = phone('c.mp4', _bytes(2 * _mb + 5));
    await add(c);
    expect(MediaAdder.instance.jobs, isEmpty);
    expect(c.existsSync() || File('${c.path}.notty').existsSync(), isFalse);
    final got = v.get(n.id)!.attachments;
    expect(got.map((x) => x.name), ['a.mp4', 'b.mp4', 'c.mp4']);
    final bytes = await io(
      t,
      () => v.cipher.decryptFileToBytes(v.store.attachmentFile(got.last.id)),
    );
    expect(bytes, _bytes(2 * _mb + 5));
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('a move broken off goes on after the app is opened again', (
    t,
  ) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    addTearDown(MediaAdder.instance.reset);
    final v = app.vault;
    final size = 9 * _mb + 5;
    final f = File('${s.phoneRoot.path}/film.mp4')
      ..createSync(recursive: true)
      ..writeAsBytesSync(_bytes(size));
    final n = await io(
      t,
      () => v.createNode(NodeType.note, null, title: 'Поездка'),
    );
    await io(t, () async {
      final rec = MoveRecord(
        id: 'half',
        path: f.path,
        nodeId: n.id,
        name: 'film.mp4',
        size: size,
        kind: AttachmentKind.video,
      );
      var asked = 0;
      try {
        await MoveIn(v, rec).run(onPart: (_, _) => ++asked < 2);
      } on FileStoppedException {
        // As when the phone is switched off.
      }
    });
    await io(t, app.lock);
    await io(t, () => app.unlock('master'));
    await pumpIo(t);
    await waitAdded(t);
    final got = app.vault.get(n.id)!.attachments.single;
    expect((got.name, got.size), ('film.mp4', size));
    expect(File('${f.path}.notty').existsSync(), isFalse);
    await t.pump(const Duration(seconds: 30));
  });
}
