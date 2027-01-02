import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/folder_pack.dart';
import 'package:notty/data/media_library.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/pack_update.dart';
import 'package:notty/data/relations.dart';
import 'package:notty/data/vault.dart';

import '../tool/lore/pack_fix.dart';
import 'helpers.dart';

/// A lore pack like the Bleach one: anchor title, a character the user
/// already has, a new technique in a subfolder.
Future<File> _pack(Directory tmp, {String extra = ''}) async {
  final (_, v) = await newVault();
  final root = await v.createNode(NodeType.folder, null, title: 'Блич');
  final t = await v.createNode(
    NodeType.note,
    root.id,
    title: 'Блич',
    template: 'title',
  );
  t.data.addAll({'anchor': true, 'shiki': 'a269'});
  await v.save(t);
  final squad = await v.createNode(
    NodeType.folder,
    root.id,
    title: '6-й отряд',
  );
  final renji = await v.createNode(
    NodeType.note,
    squad.id,
    title: 'Ренджи Абарай',
    template: 'character',
  );
  renji.data.addAll({
    'lid': 'ch:renji',
    'sourceId': t.id,
    'aliases': ['Абарай Ренджи'],
    'text': 'Лейтенант 6-го отряда.',
  });
  renji.sections = [Section(title: 'Силы', text: 'Шикай: Забимару$extra')];
  await v.save(renji);
  final zab = await v.createNode(
    NodeType.note,
    squad.id,
    title: 'Забимару',
    template: 'technique',
  );
  zab.data.addAll({'lid': 'tq:zabimaru', 'sourceId': t.id});
  await v.save(zab);
  await v.addRelation(renji, 'technique', zab);
  final out = File('${tmp.path}/lore_${extra.length}.notty');
  await exportFolder(v, root, '1', out, tmp, iterations: 1000);
  return out;
}

List<Node> _named(Vault v, String title) => [
  for (final n in v.all)
    if (n.title == title && !n.isTrashed) n,
];

void main() {
  test(
    'a lore pack adds to the title the user has, twice without doubles',
    () async {
      final tmp = await tempDir();
      final pack = await _pack(tmp);
      final (_, v) = await newVault();
      final home = await v.createNode(NodeType.folder, null, title: 'Блич');
      final mine = await v.createNode(
        NodeType.note,
        home.id,
        title: 'Блич',
        template: 'title',
      );
      mine.data.addAll({'shiki': 'a269', 'rating': 9});
      await v.save(mine);
      final renji = await v.createNode(
        NodeType.note,
        home.id,
        title: 'Абарай Ренджи',
        template: 'character',
      );
      renji.data.addAll({'sourceId': mine.id, 'text': 'Мой любимый.'});
      await v.save(renji);

      var report = (0, 0);
      final root = await importFolder(
        v,
        pack,
        '1',
        null,
        tmp,
        report: (r) => report = (r.added, r.updated),
      );
      expect(root.id, home.id);
      expect(_named(v, 'Блич').where((n) => n.isFolder), hasLength(1));
      expect(_named(v, 'Блич').where((n) => !n.isFolder), hasLength(1));
      // My character: my text kept, the pack's section and link added.
      expect(renji.text, 'Мой любимый.');
      expect(
        renji.sections.firstWhere((s) => s.title == 'Силы').text,
        'Шикай: Забимару',
      );
      final zab = _named(v, 'Забимару').single;
      expect(renji.relations.single.targetId, zab.id);
      expect(zab.data['sourceId'], mine.id);
      expect(v.get(zab.parentId!)!.title, '6-й отряд');
      expect(v.get(zab.parentId!)!.parentId, home.id);
      expect(report, (2, 1)); // new: squad, technique; filled: Renji

      // The next pack updates: no second squad, technique or Renji.
      await importFolder(v, await _pack(tmp, extra: '!'), '1', null, tmp);
      expect(_named(v, '6-й отряд'), hasLength(1));
      expect(_named(v, 'Забимару'), hasLength(1));
      expect(_named(v, 'Ренджи Абарай'), isEmpty);
      expect(renji.relations, hasLength(1));
    },
  );

  test('without the title it comes in as its own folder', () async {
    final tmp = await tempDir();
    final pack = await _pack(tmp);
    final (_, v) = await newVault();
    final root = await importFolder(v, pack, '1', null, tmp);
    expect(root.isFolder, isTrue);
    expect(_named(v, 'Блич'), hasLength(2));
    expect(_named(v, 'Ренджи Абарай'), hasLength(1));
  });

  test(
    'a newer pack replaces its notes unless the user changed them',
    () async {
      final tmp = await tempDir();
      final (_, v) = await newVault();
      final home = await v.createNode(NodeType.folder, null, title: 'Блич');
      final mine = await v.createNode(
        NodeType.note,
        home.id,
        title: 'Блич',
        template: 'title',
      );
      mine.data['shiki'] = 'a269';
      await v.save(mine);
      await importFolder(v, await _pack(tmp), '1', null, tmp);
      Node renji() => _named(v, 'Ренджи Абарай').single;
      String powers() =>
          renji().sections.firstWhere((s) => s.title == 'Силы').text;
      expect(powers(), 'Шикай: Забимару');

      await importFolder(v, await _pack(tmp, extra: '!'), '1', null, tmp);
      expect(powers(), 'Шикай: Забимару!');
      expect(renji().relations, hasLength(1));

      final r = renji();
      r.data['text'] = 'Моя правка.';
      await v.save(r);
      await importFolder(v, await _pack(tmp, extra: '!!'), '1', null, tmp);
      expect(renji().text, 'Моя правка.');
      // Only the text was changed: the section goes on with the pack.
      expect(powers(), 'Шикай: Забимару!!');
    },
  );

  test('a character the user has: the pack\'s new photos and clips are added '
      'after the user\'s own, not twice', () async {
    final tmp = await tempDir();
    Future<File> pack() async {
      final (_, v) = await newVault();
      final root = await v.createNode(NodeType.folder, null, title: 'Блич');
      final t = await v.createNode(
        NodeType.note,
        root.id,
        title: 'Блич',
        template: 'title',
      );
      t.data.addAll({'anchor': true, 'shiki': 'a269'});
      await v.save(t);
      final o = await v.createNode(
        NodeType.note,
        root.id,
        title: 'Орихиме Иноуэ',
        template: 'character',
      );
      o.data.addAll({'lid': 'ch:orihime', 'sourceId': t.id});
      final ids = <String>[];
      for (final (i, name) in ['e01_1018.jpg', 'e01_1151.jpg'].indexed) {
        final f = File('${tmp.path}/$name')..writeAsBytesSync([i, 1, 2]);
        final a = await v.addFileAttachment(o, f, kind: AttachmentKind.image);
        a.name = name;
        ids.add(a.id);
      }
      final clip = File('${tmp.path}/hleb.mp4')..writeAsBytesSync([9, 9]);
      final c = await v.addFileAttachment(o, clip, kind: AttachmentKind.video);
      c.name = 'hleb.mp4';
      o.gallery = ids;
      await v.save(o);
      final out = File('${tmp.path}/o.notty');
      await exportFolder(v, root, '1', out, tmp, iterations: 1000);
      return out;
    }

    final (_, v) = await newVault();
    final home = await v.createNode(NodeType.folder, null, title: 'Блич');
    final mine = await v.createNode(
      NodeType.note,
      home.id,
      title: 'Блич',
      template: 'title',
    );
    mine.data['shiki'] = 'a269';
    await v.save(mine);
    final o = await v.createNode(
      NodeType.note,
      home.id,
      title: 'Орихиме Иноуэ',
      template: 'character',
    );
    o.data['sourceId'] = mine.id;
    final own = File('${tmp.path}/own.jpg')..writeAsBytesSync([5, 5]);
    final a = await v.addFileAttachment(o, own, kind: AttachmentKind.image);
    o.gallery = [a.id];
    await v.save(o);

    final p = await pack();
    await importFolder(v, p, '1', null, tmp);
    expect(o.gallery.first, a.id);
    expect(o.gallery, hasLength(3));
    expect(
      o.attachments.where((x) => x.kind == AttachmentKind.video),
      hasLength(1),
    );
    for (final x in o.attachments) {
      expect(await v.readAttachment(x.id), isNotEmpty);
    }
    final files = v.store.filesDir.listSync().length;

    // The same pack again: nothing doubled, no stray files kept.
    await importFolder(v, p, '1', null, tmp);
    expect(o.attachments, hasLength(4));
    expect(o.gallery, hasLength(3));
    expect(v.store.filesDir.listSync().length, files);
  });

  test('notes of an earlier pack in a deleted folder are not filled there: '
      'the pack brings all its people again', () async {
    final tmp = await tempDir();
    final (_, v) = await newVault();
    Future<Node> title(String folder) async {
      final home = await v.createNode(NodeType.folder, null, title: folder);
      final t = await v.createNode(
        NodeType.note,
        home.id,
        title: 'Блич',
        template: 'title',
      );
      t.data['shiki'] = 'a269';
      await v.save(t);
      return home;
    }

    final old = await title('Старый');
    await importFolder(v, await _pack(tmp), '1', null, tmp);
    await v.trash(old.id);
    final home = await title('Новый');

    await importFolder(v, await _pack(tmp, extra: '!'), '1', null, tmp);
    Node seen(String name) =>
        v.all.where((n) => n.title == name && !v.isHidden(n)).single;
    final renji = seen('Ренджи Абарай');
    final zab = seen('Забимару');
    expect(v.path(renji.id).first.id, home.id);
    expect(renji.relations.single.targetId, zab.id);
    // What was deleted stays as it was.
    final gone = v.all.where(
      (n) => n.title == 'Ренджи Абарай' && v.isHidden(n),
    );
    expect(
      gone.single.sections.firstWhere((s) => s.title == 'Силы').text,
      'Шикай: Забимару',
    );

    // The old folder leaves the trash for good: the new notes are whole.
    await v.purge(old.id);
    expect(seen('Ренджи Абарай').relations.single.targetId, zab.id);
  });

  group('a newer pack', () {
    late Directory tmp;
    setUp(() async => tmp = await tempDir());

    /// The pack's Renji (text, two sections, photos), in [squad].
    Future<File> build(
      String name, {
      String text = 'Лейтенант.',
      List<(String, String)> sections = const [('Силы', 'Шикай')],
      Map<String, List<int>> photos = const {
        'a.jpg': [1, 1],
        'b.jpg': [2, 2],
      },
      String squad = '6-й отряд',
      List<String> more = const [],
      Set<String> known = const {},
      Map<String, dynamic>? base,
      List<String> tags = const ['bleach'],
      void Function(Vault)? look,
      Future<void> Function(Vault, Node)? also,
    }) async {
      final (_, v) = await newVault();
      final root = await v.createNode(NodeType.folder, null, title: 'Блич');
      final t = await v.createNode(
        NodeType.note,
        root.id,
        title: 'Блич',
        template: 'title',
      );
      t.data.addAll({'anchor': true, 'shiki': 'a269'});
      await v.save(t);
      final dir = await v.createNode(NodeType.folder, root.id, title: squad);
      Future<Node> person(String lid, String title) async {
        final n = await v.createNode(
          NodeType.note,
          dir.id,
          title: title,
          template: 'character',
        );
        n.data.addAll({'lid': 'bl:$lid', 'sourceId': t.id, 'text': text});
        n.sections = [
          for (final (h, x) in sections) Section(title: h, text: x),
        ];
        n.tags = [...tags];
        final ids = <String>[];
        for (final e in photos.entries) {
          final f = File('${tmp.path}/${e.key}')..writeAsBytesSync(e.value);
          ids.add(
            (await v.addFileAttachment(n, f, kind: AttachmentKind.image)).id,
          );
        }
        n.gallery = ids;
        await v.save(n);
        return n;
      }

      final renji = await person('renji', 'Ренджи');
      for (final m in more) {
        final n = await person(m, m);
        await v.addRelation(renji, 'friend', n);
      }
      look?.call(v);
      await also?.call(v, renji);
      final out = File('${tmp.path}/$name.notty');
      await exportFolder(
        v,
        root,
        '1',
        out,
        tmp,
        iterations: 1000,
        complete: true,
        known: known,
        base: base,
      );
      return out;
    }

    Set<String> shas(Vault v) => {
      for (final n in v.all)
        for (final a in n.attachments) ?a.sha,
    };

    test('replaces what the pack wrote and keeps what I did', () async {
      final (_, v) = await newVault();
      await importFolder(
        v,
        await build('1', more: ['Рукия', 'Лишний', 'Мой']),
        '1',
        null,
        tmp,
      );
      final renji = _named(v, 'Ренджи').single;
      final oldA = renji.gallery.first;
      // Mine: a rating, a mark, a section, a photo; one frame thrown out.
      renji.data['rating'] = 9;
      renji.tags = [...renji.tags, 'моё'];
      renji.sections = [
        ...renji.sections,
        Section(title: 'Мысли', text: 'Люблю его'),
      ];
      final f = File('${tmp.path}/my.jpg')..writeAsBytesSync([7, 7, 7]);
      final my = await v.addFileAttachment(
        renji,
        f,
        kind: AttachmentKind.image,
      );
      renji.gallery = [...renji.gallery, my.id];
      await v.save(renji);
      await v.removeAttachment(
        renji,
        renji.attachments.firstWhere((a) => a.name == 'b.jpg').id,
      );
      final own = _named(v, 'Мой').single;
      own.data['text'] = 'Тут я писал';
      await v.save(own);

      late PackReport r;
      await importFolder(
        v,
        await build(
          '2',
          text: 'Капитан.',
          sections: const [('Силы', 'Банкай'), ('Путь', 'Новое')],
          photos: const {
            'a.jpg': [1, 1],
            'b.jpg': [2, 2],
            'c.jpg': [3, 3],
          },
          squad: 'Капитаны',
          more: ['Рукия'],
          tags: const ['bleach', 'capt'],
        ),
        '1',
        null,
        tmp,
        report: (x) => r = x,
      );
      expect(_named(v, 'Ренджи').single.id, renji.id);
      expect(renji.text, 'Капитан.');
      expect(renji.rating, 9);
      expect(renji.tags, unorderedEquals(['bleach', 'capt', 'моё']));
      expect(
        [for (final s in renji.sections) '${s.title}: ${s.text}'],
        ['Силы: Банкай', 'Путь: Новое', 'Мысли: Люблю его'],
      );
      // The same frame is the same file; the one I deleted is not back.
      expect(renji.gallery.first, oldA);
      expect(
        [for (final a in renji.attachments) a.name],
        ['a.jpg', 'c.jpg', 'my.jpg'],
      );
      for (final id in renji.gallery) {
        expect(await v.readAttachment(id), isNotEmpty);
      }
      expect(renji.relations, hasLength(1));
      expect(v.get(renji.parentId!)!.title, 'Капитаны');
      // Gone from the pack: in the trash, unless I wrote there.
      expect(_named(v, 'Лишний'), isEmpty);
      expect(_named(v, 'Мой').single.text, 'Тут я писал');
      expect((r.removed, r.kept), (1, 1));
      // What the note was can be brought back.
      expect(await v.versions(renji.id), isNotEmpty);
    });

    test('each new file is shown once while it lies unpacked', () async {
      final (_, v) = await newVault();
      final pack = await build('files');
      for (final want in [
        {
          'a.jpg': [1, 1],
          'b.jpg': [2, 2],
        },
        <String, List<int>>{},
      ]) {
        final seen = <String, List<int>>{};
        await importFolder(
          v,
          pack,
          '1',
          null,
          tmp,
          onFile: (a, plain) async {
            seen[a.name] = plain.readAsBytesSync();
            // Its failure does not stop the pack.
            throw StateError('x');
          },
        );
        expect(seen, want);
      }
      expect(_named(v, 'Ренджи').single.attachments, hasLength(2));
    });

    test('of two same pictures the one I threw out stays out', () async {
      for (final out in ['a.jpg', 'b.jpg']) {
        final (_, v) = await newVault();
        // The same content under two names, with two people.
        final pack = await build(
          'twins',
          more: ['Рукия'],
          photos: const {
            'a.jpg': [1, 1],
            'b.jpg': [1, 1],
            'c.jpg': [3, 3],
          },
        );
        await importFolder(v, pack, '1', null, tmp);
        final renji = _named(v, 'Ренджи').single;
        final rukia = _named(v, 'Рукия').single;
        await v.removeAttachment(
          renji,
          renji.attachments.firstWhere((a) => a.name == out).id,
        );
        await v.removeAttachment(
          rukia,
          rukia.attachments
              .firstWhere((a) => a.name != out && a.name != 'c.jpg')
              .id,
        );
        final left = {
          for (final n in [renji, rukia])
            n.id: [for (final a in n.attachments) a.name],
        };
        for (var i = 0; i < 2; i++) {
          await importFolder(v, pack, '1', null, tmp);
          for (final n in [renji, rukia]) {
            expect([for (final a in n.attachments) a.name], left[n.id]);
            expect(n.gallery, [for (final a in n.attachments) a.id]);
            for (final id in n.gallery) {
              expect(await v.readAttachment(id), isNotEmpty);
            }
          }
        }
      }
    });

    test('a picture two others show under two names comes in once', () async {
      final (_, v) = await newVault();
      final pack = await build(
        'shared',
        photos: const {
          'a.jpg': [1, 1],
        },
        more: ['Рукия', 'Бьякуя'],
        also: (v, renji) async {
          // Two files of the same content, each with its own person first.
          final rukia = _named(v, 'Рукия').single;
          final both = _named(v, 'Бьякуя').single;
          both.attachments.clear();
          final a = renji.attachments.single, b = rukia.attachments.single;
          b.name = 'b.jpg';
          await v.save(rukia);
          await v.shareAttachmentTo(both, a);
          await v.shareAttachmentTo(both, b);
          both.gallery = [a.id, b.id];
          await v.save(both);
        },
      );
      for (var i = 0; i < 2; i++) {
        await importFolder(v, pack, '1', null, tmp);
        final n = _named(v, 'Бьякуя').single;
        expect(n.attachments, hasLength(1));
        expect(n.gallery, [n.attachments.single.id]);
        expect(await v.readAttachment(n.gallery.single), isNotEmpty);
      }
    });

    test('a heart follows to the photo cut anew, though the note is renamed '
        'and another one shows the same photo', () async {
      final (_, v) = await newVault();
      await importFolder(v, await build('1', more: ['Рукия']), '1', null, tmp);
      final renji = _named(v, 'Ренджи').single;
      final old = renji.attachments.first.id;
      v.media.favorites.add(old);
      v.media.albums.add(
        MediaAlbum(id: 'mine', name: 'Моё')..items = [MediaRef(renji.id, old)],
      );
      await v.saveMedia();
      await importFolder(
        v,
        await build(
          '2',
          more: ['Рукия'],
          photos: const {
            'a.jpg': [1, 5],
            'b.jpg': [2, 2],
          },
          look: (p) {
            for (final n in p.all) {
              if (n.title == 'Ренджи' || n.title == 'Рукия') {
                n.title = '${n.title} (капитан)';
              }
            }
          },
        ),
        '1',
        null,
        tmp,
      );
      final now = v.get(renji.id)!;
      expect(now.title, 'Ренджи (капитан)');
      final fresh = now.attachments.firstWhere((a) => a.name == 'a.jpg').id;
      expect(fresh, isNot(old));
      expect(v.media.favorites, {fresh});
      expect(v.media.album('mine')!.items.single.att, fresh);
    });

    test('my text and name stay when I changed them', () async {
      final (_, v) = await newVault();
      await importFolder(v, await build('1'), '1', null, tmp);
      final renji = _named(v, 'Ренджи').single;
      renji.title = 'Рэндзи';
      renji.data['text'] = 'Мой текст';
      renji.sections = [];
      await v.save(renji);
      await importFolder(v, await build('2', text: 'X'), '1', null, tmp);
      expect(renji.title, 'Рэндзи');
      expect(renji.text, 'Мой текст');
      expect(renji.sections, isEmpty);
      expect(_named(v, 'Ренджи'), isEmpty);
    });

    test('a note from a pack without a trace: told by its base', () async {
      final (_, v) = await newVault();
      await importFolder(v, await build('1'), '1', null, tmp);
      final renji = _named(v, 'Ренджи').single;
      renji.data
        ..remove('packBase')
        ..['rating'] = 8;
      renji.sections = [
        ...renji.sections,
        Section(title: 'Мысли', text: 'Моё'),
      ];
      renji.updatedAt = DateTime.now().add(const Duration(minutes: 1));
      await v.save(renji, touch: false);
      Map<String, dynamic>? base;
      await build(
        'old',
        look: (w) => base = {
          for (final n in w.all)
            if (n.data['lid'] case final String l)
              l: packTrace(
                n,
                parent: w.get(n.parentId)!.title,
                loose: true,
                lidOf: (id) => w.get(id)?.data['lid'] as String?,
              ),
        },
      );
      await importFolder(
        v,
        await build(
          '2',
          text: 'Капитан.',
          sections: const [('Путь', 'Новое')],
          photos: const {
            'c.jpg': [3, 3],
          },
          squad: 'Капитаны',
          base: base,
        ),
        '1',
        null,
        tmp,
      );
      expect(renji.text, 'Капитан.');
      expect(renji.rating, 8);
      expect([for (final s in renji.sections) s.title], ['Путь', 'Мысли']);
      expect([for (final a in renji.attachments) a.name], ['c.jpg']);
      expect(v.get(renji.parentId!)!.title, 'Капитаны');
      expect(_named(v, '6-й отряд'), isEmpty);
    });

    for (final old in [false, true]) {
      test(
        'a photo I threw out does not come back cut anew '
        '(${old ? 'a trace without names' : 'names in the trace'})',
        () async {
          final (_, v) = await newVault();
          await importFolder(v, await build('1'), '1', null, tmp);
          final renji = _named(v, 'Ренджи').single;
          await v.removeAttachment(
            renji,
            renji.attachments.firstWhere((a) => a.name == 'b.jpg').id,
          );
          if (old) {
            (renji.data[packBaseKey] as Map).remove('f');
            await v.save(renji);
          }
          await importFolder(
            v,
            await build(
              '2',
              photos: const {
                'a.jpg': [1, 5],
                'b.jpg': [2, 5],
                'c.jpg': [3, 5],
              },
              base: {
                'bl:renji': {
                  'f': ['a.jpg', 'b.jpg'],
                },
              },
            ),
            '1',
            null,
            tmp,
          );
          expect(
            [for (final a in renji.attachments) a.name],
            ['a.jpg', 'c.jpg'],
          );
          expect(renji.gallery, hasLength(2));
        },
      );
    }

    test('taken out for the room: back only when it is wanted', () async {
      final (_, v) = await newVault();
      await importFolder(v, await build('1'), '1', null, tmp);
      final renji = _named(v, 'Ренджи').single;
      final all = [for (final a in renji.attachments) a.name];
      // One is thrown out for good, one only for the room.
      await v.removeAttachment(renji, renji.attachments.last.id);
      final b = renji.attachments.first;
      markFreed(renji, [b]);
      await v.removeAttachment(renji, b.id);
      final pack = await build('1');
      expect((await packPlace(v, pack, '1')).freed, 1);
      await importFolder(v, pack, '1', null, tmp);
      expect(renji.attachments.map((a) => a.name), isNot(contains(b.name)));
      expect((await packPlace(v, pack, '1')).freed, 1);
      await importFolder(v, pack, '1', null, tmp, freed: true);
      expect(renji.attachments.map((a) => a.name), contains(b.name));
      expect(renji.attachments.map((a) => a.name), isNot(contains(all.last)));
      expect((await packPlace(v, pack, '1')).freed, 0);
    });

    test('a correction brings a photo its new note may lack', () async {
      // b.jpg of Renji, thrown out by the user, now belongs to his sword too.
      Future<File> pack(String name, {required bool more}) async {
        final (_, v) = await newVault();
        final root = await v.createNode(NodeType.folder, null, title: 'Блич');
        final t = await v.createNode(
          NodeType.note,
          root.id,
          title: 'Блич',
          template: 'title',
        );
        t.data.addAll({'anchor': true, 'shiki': 'a269'});
        await v.save(t);
        for (final (lid, photos) in [
          ('bl:renji', ['a.jpg', 'b.jpg']),
          // The very same picture under two names.
          ('bl:rose', ['r.jpg', 'r.jpg#2']),
          (
            'bl:sword',
            [
              if (more) ...['b.jpg', 'c.jpg'],
            ],
          ),
        ]) {
          final n = await v.createNode(NodeType.note, root.id, title: lid);
          n.data.addAll({'lid': lid, 'sourceId': t.id});
          for (final x in photos) {
            final f = File('${tmp.path}/$x')
              ..writeAsStringSync(x.split('#').first);
            await v.addFileAttachment(
              n,
              f,
              kind: AttachmentKind.image,
              name: x,
            );
          }
          await v.save(n);
        }
        return exportFolder(
          v,
          root,
          '1',
          File('${tmp.path}/$name.notty'),
          tmp,
          iterations: 1000,
          complete: true,
        );
      }

      final old = await pack('old', more: false);
      final whole = await pack('whole', more: true);
      final fix = File('${tmp.path}/fix.notty');
      final made = await makeFix(whole, old, fix, tmp, password: '1');
      expect(made, (files: 3, moved: 2));
      expect((await readPackInfo(fix, tmp)).fix, isTrue);

      final (_, v) = await newVault();
      await importFolder(v, old, '1', null, tmp);
      Node by(String lid) => v.all.singleWhere((n) => n.data['lid'] == lid);
      final renji = by('bl:renji');
      await v.removeAttachment(
        renji,
        renji.attachments.firstWhere((a) => a.name == 'b.jpg').id,
      );
      await importFolder(v, fix, '1', null, tmp);
      List<String> names(String lid) => [
        for (final a in by(lid).attachments) a.name,
      ];
      expect(names('bl:renji'), ['a.jpg']);
      expect(names('bl:rose'), ['r.jpg', 'r.jpg#2']);
      for (final a in by('bl:rose').attachments) {
        expect(await v.readAttachment(a.id), 'r.jpg'.codeUnits);
      }
      expect(names('bl:sword'), ['b.jpg', 'c.jpg']);
      for (final a in by('bl:sword').attachments) {
        expect(await v.readAttachment(a.id), a.name.codeUnits);
      }
    });

    test('a correction carries only new files, and needs the pack', () async {
      final (_, v) = await newVault();
      await importFolder(v, await build('1'), '1', null, tmp);
      final fix = await build(
        '2',
        photos: const {
          'a.jpg': [1, 1],
          'c.jpg': [3, 3],
        },
        known: shas(v),
      );
      final info = await readPackInfo(fix, tmp);
      expect(info.fix, isTrue);
      final zip = ZipDecoder().decodeBytes(fix.readAsBytesSync());
      expect(zip.files.where((f) => f.name.startsWith('files/')), hasLength(1));
      await importFolder(v, fix, '1', null, tmp);
      final renji = _named(v, 'Ренджи').single;
      expect([for (final a in renji.attachments) a.name], ['a.jpg', 'c.jpg']);
      for (final a in renji.attachments) {
        expect(await v.readAttachment(a.id), isNotEmpty);
      }
      expect(v.store.filesDir.listSync(), hasLength(2));

      final (_, w) = await newVault();
      final before = w.all.length;
      await expectLater(
        importFolder(w, fix, '1', null, tmp),
        throwsA(isA<PackNeedsWholeException>()),
      );
      expect(w.all.length, before);
    });
  });
}
