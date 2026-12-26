// The new pack put over the old one, on a copy: what the user did in
// between must stay. Run where both packs are:
//   OLD_PACK=… NEW_PACK=… flutter test tool/bleach_import_test.dart
// With the same file as both, the whole pack is tried on a clean phone.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/folder_pack.dart';
import 'package:notty/data/media_library.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/relations.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/data/vault_store.dart';

void main() {
  test('the new pack over the old one', () async {
    final tmp = await Directory.systemTemp.createTemp('bleach_import_');
    addTearDown(() => tmp.delete(recursive: true));
    final store = VaultStore(Directory('${tmp.path}/vault'));
    final v = await Vault.open(
      store,
      await store.create('master', iterations: 1000),
    );
    void say(String s) {
      // ignore: avoid_print
      print('${DateTime.now().toString().substring(11, 19)} $s');
    }

    Future<PackReport> take(String env) async {
      late PackReport r;
      final f = File(Platform.environment[env]!);
      final info = await readPackInfo(f, tmp);
      say(
        '$env: ${info.notes} notes, ${info.files} files, '
        '${info.bytes ~/ 1000000} MB, largest ${info.largest ~/ 1000000} MB',
      );
      try {
        await importFolder(v, f, '1', null, tmp, report: (x) => r = x);
      } on PackNeedsWholeException catch (e) {
        fail('$env: ${e.missing} files are in neither pack');
      }
      say('$env: +${r.added} ~${r.updated} -${r.removed} kept ${r.kept}');
      return r;
    }

    final home = await v.createNode(NodeType.folder, null, title: 'Блич');
    final title = await v.createNode(
      NodeType.note,
      home.id,
      title: 'Блич',
      template: 'title',
    );
    title.data.addAll({'shiki': 'a269', 'rating': 9});
    await v.save(title);
    await take('OLD_PACK');

    Node by(String lid) => v.all.singleWhere(
      (n) => n.data['lid'] == 'bleach:$lid' && !n.isTrashed,
    );
    final people = [
      for (final n in v.all)
        if ('${n.data['lid']}'.startsWith('bleach:ch:') && !n.isTrashed) n,
    ];
    // Mine: ratings, a mark, a thought, a photo, one thrown out, a heart
    // and an album.
    final mine = File('${tmp.path}/my.jpg')..writeAsBytesSync([7, 7, 7]);
    final thrown = <String, String>{};
    final hearts = <String, String>{};
    final album = MediaAlbum(id: 'mine', name: 'Моё');
    v.media.albums.add(album);
    for (final (i, n) in people.indexed) {
      n.data['rating'] = 1 + i % 10;
      n.tags = [...n.tags, 'Вайфу'];
      n.sections = [...n.sections, Section(title: 'Мысли', text: 'моё $i')];
      await v.save(n);
      final my = await v.addFileAttachment(
        n,
        mine,
        kind: AttachmentKind.image,
        name: 'моё $i.jpg',
      );
      n.gallery = [...n.gallery, my.id];
      await v.save(n);
      final pics = [
        for (final a in n.attachments)
          if (a.kind == AttachmentKind.image && a.id != my.id) a,
      ];
      if (pics.length > 3) {
        final out = pics[pics.length ~/ 2];
        thrown['${n.data['lid']}'] = out.name;
        await v.removeAttachment(n, out.id);
        final love = pics.first;
        hearts[love.id] = love.name;
        v.media.favorites.add(love.id);
        album.items = [...album.items, MediaRef(n.id, love.id)];
      }
    }
    await v.saveMedia();
    final ids = {for (final n in people) '${n.data['lid']}': n.id};
    final loved = v.media.favorites.length;
    final inAlbum = album.items.length;
    say('mine: ${people.length} people, ${thrown.length} out, $loved hearts');

    await take('NEW_PACK');
    final bad = <String>[];
    for (final (i, e) in ids.entries.indexed) {
      final n = v.get(e.value);
      if (n == null || n.isTrashed) {
        bad.add('${e.key}: gone');
        continue;
      }
      if (n.rating != 1 + i % 10) bad.add('${e.key}: rating ${n.rating}');
      if (!n.tags.contains('Вайфу')) bad.add('${e.key}: mark');
      if (!n.sections.any((s) => s.text == 'моё $i')) {
        bad.add('${e.key}: thought');
      }
      if (!n.attachments.any((a) => a.name == 'моё $i.jpg')) {
        bad.add('${e.key}: own photo');
      }
      final out = thrown[e.key];
      if (out != null && n.attachments.any((a) => a.name == out)) {
        bad.add('${e.key}: $out is back');
      }
    }
    // Every file a note shows is there; hearts point at living files.
    final seen = <String, String>{};
    for (final n in v.all) {
      if (n.isTrashed) continue;
      final has = {for (final a in n.attachments) a.id};
      for (final id in n.gallery) {
        if (!has.contains(id)) bad.add('${n.title}: gallery $id');
      }
      for (final a in n.attachments) {
        if (a.hasBlob && !store.attachmentFile(a.id).existsSync()) {
          bad.add('${n.title}: no file ${a.name}');
        }
      }
      final lid = '${n.data['lid'] ?? ''}';
      if (lid.isNotEmpty) {
        final other = seen[lid];
        if (other != null) bad.add('$lid twice: $other, ${n.title}');
        seen[lid] = n.title;
      }
      for (final r in n.relations) {
        if (v.get(r.targetId) == null) bad.add('${n.title}: relation nowhere');
      }
    }
    final alive = {
      for (final n in v.all)
        if (!n.isTrashed)
          for (final a in n.attachments) a.id,
    };
    for (final id in v.media.favorites) {
      if (!alive.contains(id)) bad.add('heart lost: ${hearts[id] ?? id}');
    }
    if (v.media.album(album.id)!.items.length != inAlbum) {
      bad.add('album ${album.items.length}');
    }
    for (final r in v.media.album(album.id)!.items) {
      if (!alive.contains(r.att)) bad.add('album lost: ${hearts[r.att]}');
    }
    if (v.get(title.id)!.rating != 9) bad.add('title rating');
    expect(by('ch:orihime').gallery, isNotEmpty);
    var bytes = 0;
    for (final f in store.filesDir.listSync().whereType<File>()) {
      bytes += f.lengthSync();
    }
    say('on the phone: ${bytes ~/ 1000000} MB, ${v.all.length} notes');
    bad.forEach(say);
    expect(bad, isEmpty);
  }, timeout: const Timeout(Duration(hours: 6)));
}
