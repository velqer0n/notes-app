import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/backup_check.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/story.dart';
import 'package:notty/data/templates.dart' show storyRead, storyReading;
import 'package:notty/data/vault.dart';
import 'package:notty/data/vault_store.dart';
import 'package:path/path.dart' as p;

import 'helpers.dart';

/// A book far longer than an ordinary note.
Future<Node> book(Vault v, {int parts = 40}) async {
  final n = await v.createNode(
    NodeType.note,
    null,
    title: 'Книга',
    template: 'story',
  );
  final text = 'Он шёл по дороге и думал о своём. ' * 300;
  n.sections = [
    for (var i = 0; i < parts; i++)
      Section(title: 'Глава $i')
        ..write([Block(text: '$i $text')], DateTime(2026)),
  ];
  await v.save(n);
  return n;
}

void main() {
  late VaultStore store;
  late Vault v;
  late Node n;
  File bin() => store.nodeFile(n.id);
  File top() => File(p.setExtension(bin().path, '.top'));

  setUp(() async {
    (store, v) = await newVault();
    n = await book(v);
  });

  test('the place in a long book does not write the book again', () async {
    final before = bin().readAsBytesSync();
    setPlace(n, Place(n.sections[7].id, 0));
    n.data['status'] = storyReading;
    await v.save(n, touch: false);
    expect(bin().readAsBytesSync(), before);
    expect(top().lengthSync(), lessThan(5000));

    final again = (await reopen(store)).get(n.id)!;
    expect(placeOf(again)!.part, n.sections[7].id);
    expect(again.data['status'], storyReading);
    expect(again.sections, hasLength(40));
    expect(again.sections[3].text, n.sections[3].text);
  });

  test(
    'a small change after opening is small too, the trash as well',
    () async {
      final w = await reopen(store);
      final before = bin().readAsBytesSync();
      await w.trash(n.id);
      expect(bin().readAsBytesSync(), before);
      expect((await reopen(store)).get(n.id)!.isTrashed, isTrue);
      await w.purge(n.id);
      expect(bin().existsSync(), isFalse);
      expect(top().existsSync(), isFalse);
    },
  );

  test('changed parts are written, and an old .top does not win', () async {
    n.data['status'] = storyReading;
    await v.save(n);
    final stale = top().readAsBytesSync();
    n.sections = n.sections..[0].title = 'Пролог';
    n.data['status'] = storyRead;
    await v.save(n);
    expect(top().existsSync(), isFalse);
    // As if the app was closed between the two files.
    top().writeAsBytesSync(stale);
    final again = (await reopen(store)).get(n.id)!;
    expect(again.sections.first.title, 'Пролог');
    expect(again.data['status'], storyRead);
  });

  test('a short note again leaves nothing beside it', () async {
    n.data['status'] = storyReading;
    await v.save(n);
    n.sections = [Section(title: 'Одна', text: 'Коротко')];
    await v.save(n);
    expect(top().existsSync(), isFalse);
    expect((await reopen(store)).get(n.id)!.sections.single.title, 'Одна');
  });

  test(
    'many saves in a row become one; a deleted book is not written',
    () async {
      final all = <Future<void>>[];
      for (var i = 0; i < 30; i++) {
        n.sections = n.sections..[0].title = 'Раз $i';
        all.add(v.save(n));
      }
      await Future.wait(all);
      expect((await reopen(store)).get(n.id)!.sections.first.title, 'Раз 29');

      n.sections = n.sections..[0].title = 'Ещё';
      final late = v.save(n);
      await v.purge(n.id);
      await late;
      await v.flush();
      expect(bin().existsSync(), isFalse);
    },
  );

  test('a copy holds the small changes too', () async {
    n.data['status'] = storyReading;
    await v.save(n);
    final zip = File('${store.root.path}_copy.zip');
    await store.exportBackup(zip);
    final r = await checkBackup(zip, password: 'master');
    expect((r.notes, r.badNotes), (v.all.length, 0));
    final other = VaultStore(Directory('${store.root.path}_other'));
    await other.importBackup(zip, 'master');
    expect((await reopen(other)).get(n.id)!.data['status'], storyReading);
  });

  test('versions of a long book: three, and they open', () async {
    for (var i = 0; i < 5; i++) {
      n.sections = n.sections..[0].title = 'Раз $i';
      await v.snapshot(n.clone(), minGap: Duration.zero);
    }
    await v.snapshot(n.clone(), minGap: Duration.zero);
    final list = await v.versions(n.id);
    expect(list, hasLength(3));
    expect(list.first.asNode(n).sections.first.title, 'Раз 4');
  });
}
