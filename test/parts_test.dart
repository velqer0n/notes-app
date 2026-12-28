import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/core/crypto.dart';
import 'package:notty/data/folder_pack.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/pack_parts.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/data/parts.dart';
import 'package:notty/data/vault.dart';

import 'helpers.dart';

const mb = 1 << 20;

Uint8List noise(int n, int seed) {
  final r = Random(seed);
  return Uint8List.fromList([for (var i = 0; i < n; i++) r.nextInt(256)]);
}

Future<Uint8List> all(PageZip z, ZipEntry e) async =>
    Uint8List.fromList([await for (final b in z.plain(e)) ...b]);

void main() {
  late Directory tmp;
  setUp(() async => tmp = await tempDir());
  File at(String n) => File('${tmp.path}/$n');

  test('the sum of zip files', () {
    expect(crc32('123456789'.codeUnits), 0xCBF43926);
    final b = noise(1000, 1);
    expect(crc32(b.sublist(333), crc32(b.sublist(0, 333))), crc32(b));
  });

  group('dealing out', () {
    PartItem item(int i, int size, [PartKind k = PartKind.photos]) =>
        PartItem(i, '$i.jpg', k, size);

    test('fits the limit, nothing lost, nothing twice', () {
      final items = [for (var i = 0; i < 60; i++) item(i, (i % 7 + 1) * 90000)];
      for (final order in [true, false]) {
        final plan = dealOut([('Часть', items)], limit: 2 * mb, inOrder: order);
        expect(plan.every((p) => p.bytes <= 2 * mb), isTrue);
        final got = [
          for (final p in plan)
            for (final s in p.slices) s.item.at,
        ];
        expect(got.toSet(), {for (var i = 0; i < 60; i++) i});
        expect(got, hasLength(60));
        if (order) expect(got, [...got]..sort());
      }
    });

    test('one bigger than a part is cut, and only it', () {
      final plan = dealOut([
        ('Видео', [item(0, 100), item(1, 5 * mb), item(2, 100)]),
      ], limit: 2 * mb);
      final cut = [
        for (final p in plan)
          for (final s in p.slices)
            if (s.cut) s,
      ];
      expect(cut.map((s) => s.no), [for (var i = 1; i <= cut.length; i++) i]);
      expect(cut.first.from, 0);
      expect(cut.last.to, 5 * mb);
      for (var i = 1; i < cut.length; i++) {
        expect(cut[i].from, cut[i - 1].to);
      }
      expect(plan.every((p) => p.bytes <= 2 * mb), isTrue);
      expect(plan, hasLength(3));
    });

    test('too small a part is refused', () {
      expect(
        () => dealOut([
          ('a', [item(0, 5)]),
        ], limit: 1000),
        throwsA(isA<PartsException>()),
      );
      expect(
        () => dealOut(
          [
            ('a', [item(0, 5)]),
          ],
          limit: 2 * mb,
          head: 2 * mb,
        ),
        throwsA(isA<PartsException>()),
      );
    });
  });

  test('zips past 4 GB are written and read (records of 64 bits)', () async {
    // Made by hand: python writes the long records for a small file too.
    final r = await Process.run('python3', [
      '-c',
      'import zipfile,sys\n'
          'z=zipfile.ZipFile(sys.argv[1],"w",zipfile.ZIP_DEFLATED)\n'
          'f=z.open("a.txt","w",force_zip64=True)\n'
          'f.write(b"x"*5000)\nf.close()\nz.comment="скажи".encode()\nz.close()',
      at('p.zip').path,
    ]);
    if (r.exitCode != 0) return markTestSkipped('no python');
    final z = await PageZip.open(FileSource(at('p.zip')));
    expect(z.comment, 'скажи');
    expect((await all(z, z.entries.single)).length, 5000);
  });

  group('an archive', () {
    Future<(File, Map<String, Uint8List>)> box() async {
      final files = {
        for (var i = 0; i < 12; i++) 'Глава 1/$i.jpg': noise(300000, i),
        'фильм.mkv': noise(3 * mb, 77),
        'читай.txt': Uint8List.fromList(List.filled(90000, 65)),
      };
      final f = at('Набор.zip');
      final z = await ZipOut.create(f);
      for (final e in files.entries) {
        if (e.key.endsWith('.txt')) {
          final c = Uint8List.fromList(ZLibEncoder(raw: true).convert(e.value));
          await z.addStream(
            ZipEntry(
              e.key,
              8,
              c.length,
              e.value.length,
              0,
              false,
              crc: crc32(e.value),
            ),
            Stream.value(c),
          );
        } else {
          await z.addBytes(e.key, e.value);
        }
      }
      await z.close();
      return (f, files);
    }

    Future<List<File>> split(File f) async {
      final z = await PageZip.open(FileSource(f));
      final plan = dealOut(
        [
          (
            'Всё',
            [
              for (final (i, e) in z.entries.indexed)
                PartItem(i, e.name, PartKind.files, sizeInPart(e, 2 * mb)),
            ],
          ),
        ],
        limit: 2 * mb,
        inOrder: true,
      );
      final marks = marksFor(
        plan,
        kind: 'box',
        name: 'Набор.zip',
        seed: 1,
        crcOf: (i) => z.entries[i.at].crc,
      );
      return [
        for (final (i, m) in marks.indexed)
          await writeZip(
            at(partFileName(m, '.zip')),
            putsOf(plan[i], f.path, z.entries),
            comment: m.write(),
          ),
      ];
    }

    test('split and joined holds just what it held', () async {
      final (f, files) = await box();
      final parts = await split(f);
      expect(parts.length, greaterThan(3));
      for (final x in parts) {
        expect(await x.length(), lessThanOrEqualTo(2 * mb));
      }
      // Any order will do.
      final set = await PartSet.open(parts.reversed);
      expect(set.missing, isEmpty);
      final back = await set.join(at('back.zip'));
      final z = await PageZip.open(FileSource(back));
      expect({for (final e in z.entries) e.name}, files.keys.toSet());
      for (final e in z.entries) {
        expect(await all(z, e), files[e.name]);
      }
    });

    test('says what is missing, foreign or spoiled', () async {
      final (f, _) = await box();
      final parts = await split(f);
      final set = await PartSet.open([parts[0], parts[2]]);
      expect(set.missing.first, 2);
      expect(set.missingWords, startsWith('часть 2 («Всё 2»)'));
      await expectLater(set.join(at('x.zip')), throwsA(isA<PartsException>()));
      await expectLater(PartSet.open([f]), throwsA(isA<PartsException>()));
      // One byte wrong on the way.
      final b = await parts[1].readAsBytes();
      b[b.length ~/ 2] ^= 1;
      await parts[1].writeAsBytes(b);
      await expectLater(
        (await PartSet.open(parts)).join(at('x.zip')),
        throwsA(
          isA<PartsException>().having((e) => e.message, '', contains('повре')),
        ),
      );
      expect(at('x.zip').existsSync(), isFalse);
      expect(at('x.zip.half').existsSync(), isFalse);
    });

    test('stopped, it leaves nothing', () async {
      final (f, _) = await box();
      final z = await PageZip.open(FileSource(f));
      final puts = [
        for (var i = 0; i < 40; i++)
          for (final e in z.entries) ZipPut.same(f.path, e),
      ];
      await expectLater(
        writeZip(at('s.zip'), puts, stopped: () => true),
        throwsA(isA<PartsStopped>()),
      );
      expect(at('s.zip.half').existsSync(), isFalse);
    });
  });

  group('pieces of any file', () {
    Future<(File, Uint8List, List<(String, File)>, PieceInfo)> cut() async {
      final b = noise(5 * mb + 123, 5);
      final f = at('игра.apk')..writeAsBytesSync(b);
      final sums = <int>[];
      final out = <(String, File)>[];
      for (var i = 0, a = 0; a < b.length; i++, a += 2 * mb) {
        final o = at(cutName('игра.apk', i + 1));
        sums.add(await cutPiece(f, o, a, min(a + 2 * mb, b.length)));
        out.add((o.uri.pathSegments.last, o));
      }
      expect(await pieceSums(f, 2 * mb), sums);
      return (f, b, out, PieceInfo('игра.apk', b.length, 2 * mb, sums));
    }

    test('joined it is the same to a byte', () async {
      final (_, b, out, info) = await cut();
      final note = at('как.txt')..writeAsStringSync(info.text);
      final set = await PieceSet.of([
        ('как собрать.txt', note),
        ...out.reversed,
      ]);
      expect(set.name, 'игра.apk');
      expect(set.info?.sums, info.sums);
      expect(await (await set.join(at('x'))).readAsBytes(), b);
      // Without the note too; a copy called «(1)» is the same piece.
      final bare = await PieceSet.of([
        ('игра.apk (1).002', out[1].$2),
        out[0],
        out[2],
      ]);
      expect(await (await bare.join(at('y'))).readAsBytes(), b);
      // And by the tools of a computer.
      final r = await Process.run('sh', [
        '-c',
        info.text.split('\r\n').firstWhere((l) => l.startsWith('cat ')),
      ], workingDirectory: tmp.path);
      expect(r.exitCode, 0);
      expect(at('игра.apk').readAsBytesSync(), b);
    });

    test('says which is missing, short or spoiled', () async {
      final (_, _, out, info) = await cut();
      final note = ('n.txt', at('n.txt')..writeAsStringSync(info.text));
      Matcher says(String s) =>
          throwsA(isA<PartsException>().having((e) => '$e', '', contains(s)));
      await expectLater(PieceSet.of([out[0], out[2]]), says('части 2'));
      await expectLater(PieceSet.of([out[0], out[1], note]), says('части 3'));
      final f = out[1].$2;
      final was = f.readAsBytesSync();
      f.writeAsBytesSync(was.sublist(1));
      await expectLater(PieceSet.of(out), says('Часть 2'));
      f.writeAsBytesSync(was..[5] ^= 1);
      final set = await PieceSet.of([...out, note]);
      await expectLater(set.join(at('z')), says('Часть 2'));
      expect(at('z').existsSync(), isFalse);
    });
  });

  group('a pack', () {
    Future<(File, String, Map<String, Uint8List>)> pack() async {
      final (_, v) = await newVault();
      final world = await v.createNode(NodeType.folder, null, title: 'Мир');
      final want = <String, Uint8List>{};
      Future<void> put(Node n, String name, AttachmentKind k, int size) async {
        final b = noise(size, name.hashCode);
        want[name] = b;
        await v.addFileAttachment(
          n,
          at('src_$name')..writeAsBytesSync(b),
          kind: k,
          name: name,
        );
      }

      for (var i = 0; i < 4; i++) {
        final n = await v.createNode(NodeType.note, world.id, title: 'З$i');
        n.text = 'текст $i';
        await v.save(n);
        await put(n, 'фото$i.jpg', AttachmentKind.image, 400000 + i);
        await put(n, 'клип$i.mp4', AttachmentKind.video, 700000 + i);
      }
      final n = await v.createNode(NodeType.note, world.id, title: 'Игра');
      await put(n, 'игра.apk', AttachmentKind.file, 5 * mb);
      final f = at('Мир.notty');
      await exportFolder(v, world, 'п', f, tmp, iterations: 1000);
      return (f, 'п', want);
    }

    Future<List<File>> split(File f, String pw, {bool byKind = false}) async {
      final inside = (await PackInside.open(f, pw))!;
      final plan = dealOut(
        byKind
            ? [
                (PartKind.notes.label, const <PartItem>[]),
                for (final k in PartKind.values)
                  if (inside.items.any((i) => i.kind == k))
                    (
                      k.label,
                      [
                        for (final i in inside.items)
                          if (i.kind == k) i,
                      ],
                    ),
              ]
            : [('Часть', inside.items)],
        limit: 2 * mb,
        head: inside.head,
      );
      final marks = inside.marks(plan, 'Мир.notty');
      return [
        for (final m in marks)
          await inside.make(plan, m, at(partFileName(m, '.notty'))),
      ];
    }

    Future<Map<String, Uint8List>> files(Vault v) async => {
      for (final n in v.all)
        for (final a in n.attachments)
          if (await v.store.attachmentFile(a.id).exists())
            a.name: await v.cipher.decryptFileToBytes(
              v.store.attachmentFile(a.id),
            ),
    };

    void same(Map<String, Uint8List> a, Map<String, Uint8List> b) {
      expect(a.keys.toSet(), b.keys.toSet());
      for (final k in a.keys) {
        expect(crc32(a[k]!), crc32(b[k]!), reason: k);
      }
    }

    test('split by kind: all parts at once give all there was', () async {
      final (f, pw, want) = await pack();
      final parts = await split(f, pw, byKind: true);
      expect(parts.first.path, contains('Записи'));
      for (final x in parts) {
        expect(await x.length(), lessThanOrEqualTo(2 * mb));
      }
      final (_, w) = await newVault();
      final info = await readPackInfo(parts[1], tmp, more: [parts.first]);
      expect(info.missing, isNotEmpty);
      PackReport? r;
      await importFolder(
        w,
        parts.last,
        pw,
        null,
        tmp,
        more: parts.sublist(0, parts.length - 1),
        report: (x) => r = x,
      );
      expect(r!.waiting, 0);
      expect(await PackWaiting.all(w), isEmpty);
      same(await files(w), want);
    });

    test('part by part, in any order, into the same notes', () async {
      final (f, pw, want) = await pack();
      final parts = await split(f, pw)
        ..shuffle(Random(3));
      final (_, w) = await newVault();
      Node? root;
      for (final (i, x) in parts.indexed) {
        PackReport? r;
        final n = await importFolder(w, x, pw, null, tmp, report: (y) => r = y);
        root ??= n;
        expect(n.id, root.id);
        expect(w.all.length, 6);
        expect(r!.waiting > 0, i < parts.length - 1);
        if (i < parts.length - 1) {
          final wait = (await PackWaiting.all(w)).single;
          expect(wait.got, hasLength(i + 1));
          // The same again changes nothing.
          await importFolder(w, x, pw, null, tmp, report: (y) => r = y);
          expect(r!.filled, 0);
        }
      }
      same(await files(w), want);
      expect(await PackWaiting.all(w), isEmpty);
      expect(
        Directory('${w.store.root.path}/pack_waiting').listSync(),
        isEmpty,
      );
    });

    test('what the user deleted meanwhile does not come back', () async {
      final (f, pw, _) = await pack();
      final parts = await split(f, pw, byKind: true);
      final (_, w) = await newVault();
      await importFolder(w, parts.first, pw, null, tmp);
      expect(await files(w), isEmpty);
      final n = w.all.firstWhere((n) => n.title == 'З1');
      await w.removeAttachment(n, n.attachments.first.id);
      for (final x in parts.skip(1)) {
        await importFolder(w, x, pw, null, tmp);
      }
      expect((await files(w)).length, 8);
      // The folder gone, the pack is loaded anew.
      await w.trash(w.all.firstWhere((n) => n.title == 'Мир').id);
      await importFolder(w, parts.first, pw, null, tmp);
      expect(w.all.where((n) => n.title == 'Мир'), hasLength(2));
    });

    test('joined into one file it loads as the first did', () async {
      final (f, pw, want) = await pack();
      final parts = await split(f, pw);
      final back = await joinPack(await PartSet.open(parts), at('b.notty'));
      final a = await PageZip.open(FileSource(f));
      final b = await PageZip.open(FileSource(back));
      expect(
        {for (final e in b.entries) (e.name, e.size, e.crc)},
        {for (final e in a.entries) (e.name, e.size, e.crc)},
      );
      expect(b.comment, '');
      final (_, w) = await newVault();
      await importFolder(w, back, pw, null, tmp);
      same(await files(w), want);
    });

    test('a wrong password and a foreign file', () async {
      final (f, pw, _) = await pack();
      await expectLater(
        PackInside.open(f, 'x'),
        throwsA(isA<WrongPasswordException>()),
      );
      expect(await PackInside.open(at('n')..writeAsStringSync('a'), 'x'), null);
      final inside = (await PackInside.open(f, pw))!;
      final i = inside.items.firstWhere((i) => i.name == 'фото1.jpg');
      expect(i.group, 'З1');
      expect((await inside.bytes(i)).length, 400001);
    });
  });
}
