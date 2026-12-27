import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/core/crypto.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/story.dart';
import 'package:path/path.dart' as p;

import 'helpers.dart';

/// A phone that opens notes; [blind] are those it gives back as spoiled.
class _Phone implements FileCrypt {
  final asked = <int>[];
  final blind = <String>{};
  bool able = true;

  @override
  Future<List<Uint8List?>?> many(List<String> paths, List<int> key) async {
    asked.add(paths.length);
    if (!able) return null;
    final c = await Cipher.fromBytes(key);
    return [
      for (final f in paths)
        if (blind.contains(p.basename(f)))
          null
        else
          await c
              .decrypt(File(f).readAsBytesSync())
              .then<Uint8List?>((b) => b)
              .catchError((Object _) => null),
    ];
  }

  @override
  Future<int?> seal(
    File source,
    File target,
    List<int> key, {
    bool Function(int done, int all)? onPart,
  }) async => null;
  @override
  Future<bool> open(File source, File target, List<int> key) async => false;
  @override
  Future<Uint8List?> bytes(File source, List<int> key) async => null;
  @override
  Future<Uint8List?> chunk(File source, int index, List<int> key) async => null;
  @override
  Future<bool?> same(File plain, File sealed, List<int> key) async => null;
}

void main() {
  test('all notes are asked of the phone in a few goes', () async {
    final (store, v) = await newVault();
    for (var i = 0; i < 450; i++) {
      await v.createNode(NodeType.note, null, title: 'Заметка $i');
    }
    // A long one whose place was written apart (.top).
    final book = await v.createNode(
      NodeType.note,
      null,
      title: 'Книга',
      template: 'story',
    );
    book.sections = [
      for (var i = 0; i < 8; i++)
        Section(title: 'Глава $i')
          ..write([Block(text: 'Он шёл по дороге. ' * 2500)], DateTime(2026)),
    ];
    await v.save(book);
    book.data['status'] = 'читаю тест';
    await v.save(book, touch: false);
    expect(
      File(p.setExtension(store.nodeFile(book.id).path, '.top')).existsSync(),
      isTrue,
    );
    final spoiled = v.allNotes().firstWhere((n) => n.title == 'Заметка 7');
    final f = store.nodeFile(spoiled.id);
    final bytes = f.readAsBytesSync();
    bytes[20] ^= 1;
    f.writeAsBytesSync(bytes);
    final unseen = v.allNotes().firstWhere((n) => n.title == 'Заметка 8');

    final phone = _Phone()
      ..blind.add(p.basename(store.nodeFile(unseen.id).path));
    Cipher.files = phone;
    addTearDown(() => Cipher.files = null);
    Set<String> titles(Iterable<Node> l) => {for (final n in l) n.title};

    var again = await reopen(store);
    expect(phone.asked.length, lessThan(6));
    // What the phone could not open the app tried itself.
    expect(titles(again.allNotes()), hasLength(450));
    expect(titles(again.allNotes()), contains('Заметка 8'));
    expect(again.get(spoiled.id), isNull);
    expect(again.get(book.id)!.data['status'], 'читаю тест');
    expect(again.get(book.id)!.sections, hasLength(8));

    // A phone that cannot: all as before.
    phone.able = false;
    again = await reopen(store);
    expect(titles(again.allNotes()), hasLength(450));
    expect(again.get(book.id)!.data['status'], 'читаю тест');
  });
}
