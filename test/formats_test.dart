import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:notty/data/app_box.dart';
import 'package:notty/data/book_reader.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/odd_pictures.dart';
import 'package:notty/data/phone_folder.dart' show kindOfName;
import 'package:notty/data/table_file.dart';

import 'helpers.dart';

// The files of test/formats are made by calibre, LibreOffice, python-pptx and
// ImageMagick: what the programs of people really write.

Uint8List _file(String name) => name.endsWith('.ppt')
    ? Uint8List.fromList(
        gzip.decode(File('test/formats/$name.gz').readAsBytesSync()),
      )
    : File('test/formats/$name').readAsBytesSync();

String _shown(Book b) =>
    b.text.replaceAll(RegExp('[\uE000-\uF8FF]'), '<рисунок>');

/// A book of Kindle of [records], the first being its header.
Uint8List _palm(List<List<int>> records, {String kind = 'BOOKMOBI'}) {
  final head = ByteData(78 + records.length * 8);
  final b = head.buffer.asUint8List()..setAll(60, latin1.encode(kind));
  head.setUint16(76, records.length);
  var at = b.length;
  for (final (i, r) in records.indexed) {
    head.setUint32(78 + i * 8, at);
    at += r.length;
  }
  return Uint8List.fromList([...b, for (final r in records) ...r]);
}

void main() {
  test('.mobi and .azw3: chapters, looks, pictures, cover', () {
    for (final n in ['k.mobi', 'k.azw3']) {
      final b = readBook(_file(n), name: n);
      expect((b.title, b.author), ('Книга', 'Ктото'), reason: n);
      // Named only in the list of contents of the book.
      expect(b.found.map((p) => p.title), ['Утро', 'День', 'Вечер'], reason: n);
      expect(
        _shown(b),
        contains('Был 2 час, и 3: дождь то шёл, то **кончался**.'),
      );
      expect('<рисунок>'.allMatches(_shown(b)), hasLength(1), reason: n);
      expect(img.decodeJpg(b.pics.values.single)!.width, 300, reason: n);
      expect(b.cover, isNotNull, reason: n);
      expect(b.text, isNot(contains('Contents')), reason: n);
    }
  });

  test('a book of Kindle: locked, plain, tightly packed', () {
    ByteData head(int pack, {int locked = 0, int records = 1}) => ByteData(16)
      ..setUint16(0, pack)
      ..setUint16(8, records)
      ..setUint16(12, locked);
    List<int> bytes(ByteData d) => d.buffer.asUint8List();
    expect(
      () => readBook(_palm([bytes(head(2, locked: 2)), utf8.encode('х' * 80)])),
      throwsA(
        isA<BookError>().having((e) => e.message, 'why', contains('защищена')),
      ),
    );
    // «c0» = a space and «@», «80 0b» = three letters from one letter back.
    final plain = readBook(
      _palm([
        bytes(head(2)),
        [...ascii.encode('abc'), 0x80, 0x18, 0xC1, ...ascii.encode(' end')],
      ], kind: 'TEXtREAd'),
      name: 'a.prc',
    );
    expect(plain.text, 'abcabc A end');

    // Codes of 8 bits stand for phrases, the last first; the phrase 1 is
    // itself packed: phrase 0 twice.
    final huff = ByteData(24 + 1024 + 256);
    huff.buffer.asUint8List().setAll(0, ascii.encode('HUFF'));
    huff
      ..setUint32(8, 24)
      ..setUint32(12, 24 + 1024);
    for (var i = 0; i < 256; i++) {
      huff.setUint32(24 + i * 4, 255 << 8 | 0x80 | 8);
    }
    final said = <(List<int>, bool)>[
      (ascii.encode('da '), true),
      ([255, 255], false),
    ];
    final cdic = BytesBuilder()..add(ascii.encode('CDIC'));
    void u32(int v) =>
        cdic.add((ByteData(4)..setUint32(0, v)).buffer.asUint8List());
    void u16(int v) =>
        cdic.add((ByteData(2)..setUint16(0, v)).buffer.asUint8List());
    u32(16);
    u32(said.length);
    u32(8);
    var at = said.length * 2;
    for (final (b, _) in said) {
      u16(at);
      at += 2 + b.length;
    }
    for (final (b, whole) in said) {
      u16(b.length | (whole ? 0x8000 : 0));
      cdic.add(b);
    }
    final h = ByteData(16 + 232);
    final hb = h.buffer.asUint8List()
      ..setAll(0, bytes(head(17480)))
      ..setAll(16, ascii.encode('MOBI'));
    h
      ..setUint32(20, 232)
      ..setUint32(28, 65001)
      ..setUint32(36, 6)
      ..setUint32(108, 0xFFFFFFFF)
      ..setUint32(112, 2)
      ..setUint32(116, 2)
      ..setUint32(244, 0xFFFFFFFF);
    final b = readBook(
      _palm([
        hb,
        [254, 255, 254],
        huff.buffer.asUint8List(),
        cdic.takeBytes(),
      ]),
    );
    expect(b.text, 'da da da da da');
  });

  test('.odt: headings, looks, pictures, tables', () {
    final b = readBook(_file('k.odt'), name: 'k.odt');
    expect(b.title, 'Документ проверки');
    expect(_shown(b).split('\n'), [
      '# Глава 1. Начало',
      'Первый абзац с *курсивом* и **жирным** словом.',
      '<рисунок>',
      '# Глава 2. Дальше',
      startsWith('После'),
      'Новая строка.',
      'я00 · я01',
      'я10 · я11',
    ]);
  });

  test('slides of all three kinds read the same', () {
    for (final n in ['k.pptx', 'k.ppt', 'k.odp']) {
      final s = _shown(readBook(_file(n), name: n));
      expect(
        [
          for (final l in s.split('\n'))
            if (l.startsWith('#')) l,
        ],
        [
          '# Слайд 1. Осень в лесу',
          '# Слайд 2. Что мы увидим',
          '# Слайд 3',
          '# Слайд 4. Таблица',
          '# Слайд 5. График',
        ],
        reason: n,
      );
      expect(
        s,
        contains(
          'Листья — жёлтые\nГрибы под ёлкой\nПодпись сбоку\n# Слайд 3\n<рисунок>\n',
        ),
        reason: n,
      );
      expect(s, contains('я00'), reason: n);
      expect(s, endsWith('[диаграмма здесь не показывается]'), reason: n);
    }
  });

  test('.ods as LibreOffice shows it', () {
    final [a, b] = readTable(_file('k.ods'), 'k.ods');
    expect((a.name, b.name), ('Расходы', 'Второй'));
    expect(a.rows[1], ['хлеб', '45.5', '25%', '24.12.2026']);
    expect(a.rows[4][5], 'далеко');
    expect(a.rows[6], ['слито']);
    expect(a.rows, hasLength(8), reason: 'not the million empty ones');
    expect(b.rows, [
      [],
      ['', 'да'],
    ]);
  });

  testWidgets('pictures: red above, blue below', (t) async {
    await t.runAsync(() async {
      for (final n in [
        'k_lzw.tif',
        'k_16.tif',
        'k_cmyk.tif',
        'k_tile.tif',
        'k.psd',
        'k_cmyk.psd',
      ]) {
        expect(kindOfName(n), AttachmentKind.image);
        expect(isOddBytes(_file(n)), isTrue);
        final p = img.decodeImage(await drawOdd(_file(n)))!;
        expect((p.width, p.height), (64, 40), reason: n);
        final a = p.getPixel(30, 2), b = p.getPixel(30, 37);
        expect(a.r > 220 && a.b < 40, isTrue, reason: '$n $a');
        expect(b.b > 220 && b.r < 40, isTrue, reason: '$n $b');
      }
      final svg = utf8.encode(
        '<?xml version="1.0"?>\n<svg xmlns="http://www.w3.org/2000/svg" '
        'viewBox="0 0 24 12"><rect width="12" height="12" fill="#f00"/></svg>',
      );
      final p = img.decodePng(await drawOdd(svg))!;
      expect((p.width, p.height), (2048, 1024));
      expect(p.getPixel(100, 100).r, 255);
      expect(p.getPixel(1500, 100).a, 0, reason: 'seen through');
      // A usual picture and a usual page are left alone.
      expect(isOddBytes(img.encodeJpg(p)), isFalse);
      expect(isOddBytes(utf8.encode('<html><body>x</body></html>')), isFalse);
    });
  });

  testWidgets('a raw of a camera: its biggest shot, the right way up', (
    t,
  ) async {
    Uint8List jpg(int w, int h) =>
        img.encodeJpg(img.Image(width: w, height: h));
    final small = jpg(16, 10), big = jpg(90, 60);
    // The folder: a little shot, turned; the one under it: the big shot, and
    // the raw itself in a third.
    Uint8List dng({required bool shots}) {
      final d = ByteData(400);
      d.buffer.asUint8List().setAll(0, [0x49, 0x49, 42, 0, 8, 0, 0, 0]);
      void folder(int at, List<(int, int, int)> tags) {
        d.setUint16(at, tags.length, Endian.little);
        for (final (i, (tag, type, v)) in tags.indexed) {
          final p = at + 2 + i * 12;
          d
            ..setUint16(p, tag, Endian.little)
            ..setUint16(p + 2, type, Endian.little)
            ..setUint32(p + 4, 1, Endian.little)
            ..setUint32(p + 8, v, Endian.little);
        }
      }

      folder(8, [
        (274, 3, 6),
        if (shots) (273, 4, 400),
        if (shots) (279, 4, small.length),
        (330, 4, 200),
        (50706, 4, 0x401),
      ]);
      folder(200, [
        (262, 3, 32803),
        if (shots) (513, 4, 400 + small.length),
        if (shots) (514, 4, big.length),
      ]);
      return Uint8List.fromList([...d.buffer.asUint8List(), ...small, ...big]);
    }

    await t.runAsync(() async {
      final p = img.bakeOrientation(
        img.decodeJpg(await drawOdd(dng(shots: true)))!,
      );
      expect((p.width, p.height), (60, 90));
      await expectLater(
        drawOdd(dng(shots: false)),
        throwsA(
          isA<PictureError>().having(
            (e) => e.message,
            'why',
            contains('нет готового'),
          ),
        ),
      );
    });
  });

  testWidgets('kept in a note, a .tif is shown and stays itself', (t) async {
    await t.runAsync(() async {
      final (store, v) = await newVault();
      final n = await v.createNode(NodeType.note, null, title: 'a');
      final f = File('test/formats/k_lzw.tif');
      final a = await v.addFileAttachment(
        n,
        f,
        kind: AttachmentKind.image,
        name: 'k_lzw.tif',
      );
      final seen = await v.readAttachment(a.id);
      expect(img.decodeJpg(seen)!.width, 64);
      expect(store.shownFile(a.id).existsSync(), isTrue);
      final out = await v.exportAttachment(
        a.id,
        File('${(await tempDir()).path}/x.tif'),
      );
      expect(out.readAsBytesSync(), f.readAsBytesSync());
      await store.deleteAttachment(a.id);
      expect(store.shownFile(a.id).existsSync(), isFalse);
    });
  });

  test('spoiled files say so, and never hang', () async {
    final sw = Stopwatch()..start();
    for (final n in ['k.mobi', 'k.azw3', 'k.odt', 'k.pptx', 'k.ppt']) {
      final whole = _file(n);
      for (var i = 1; i < 12; i++) {
        final cut = whole.sublist(0, whole.length * i ~/ 12);
        final bad = Uint8List.fromList(whole);
        for (var k = i * 97; k < bad.length; k += 1999) {
          bad[k] = 0xFF - bad[k];
        }
        for (final b in [cut, bad]) {
          try {
            readBook(b, name: n);
          } on BookError {
            // As it must be.
          }
        }
      }
    }
    for (final n in ['k_lzw.tif', 'k_16.tif', 'k_cmyk.psd']) {
      final whole = _file(n);
      for (var i = 1; i < 8; i++) {
        final bad = whole.sublist(0, whole.length * i ~/ 8);
        if (!isOddBytes(bad)) continue;
        try {
          await drawOdd(bad);
        } on PictureError {
          // As it must be.
        }
      }
    }
    expect(sw.elapsed.inSeconds, lessThan(40));
  });

  test('an app in parts: what of it goes onto this phone', () {
    const phone = ['arm64-v8a', 'armeabi-v7a', 'armeabi'];
    // .xapk
    var p = chooseParts([
      'manifest.json',
      'icon.png',
      'config.arm64_v8a.apk',
      'config.armeabi_v7a.apk',
      'config.ru.apk',
      'config.xxhdpi.apk',
      'com.a.game.apk',
      'Android/obb/com.a.game/main.5.com.a.game.obb',
    ], phone);
    expect(p.base, 'com.a.game.apk');
    expect(p.pieces, [
      'config.arm64_v8a.apk',
      'config.ru.apk',
      'config.xxhdpi.apk',
    ]);
    expect(p.data, hasLength(1));
    // Only for the older kind of processor, which this one knows too.
    p = chooseParts([
      'base.apk',
      'split_config.armeabi_v7a.apk',
      'split_config.x86.apk',
    ], phone);
    expect(p.pieces, ['split_config.armeabi_v7a.apk']);
    expect(p.strange, isEmpty);
    p = chooseParts(['base.apk', 'split_config.x86_64.apk'], phone);
    expect(p.pieces, isEmpty);
    expect(p.strange, ['x86_64']);
    // As bundletool makes them.
    p = chooseParts([
      'toc.pb',
      'splits/base-master.apk',
      'splits/base-master_2.apk',
      'splits/base-arm64_v8a.apk',
      'splits/base-arm64_v8a_2.apk',
      'splits/base-x86.apk',
      'splits/base-ru.apk',
      'standalones/standalone-arm64_v8a_xxhdpi.apk',
    ], phone);
    expect(p.base, 'splits/base-master.apk');
    expect(p.pieces, ['splits/base-arm64_v8a.apk', 'splits/base-ru.apk']);
    expect(chooseParts(['universal.apk'], phone).base, 'universal.apk');
    expect(() => chooseParts(['a.txt'], phone), throwsA(isA<AppBoxError>()));
  });

  test('an .xapk laid out: the app its list names, then the pieces', () async {
    final dir = await tempDir();
    ArchiveFile f(String n, String s) => ArchiveFile.bytes(n, utf8.encode(s));
    final box = File('${dir.path}/a.xapk')
      ..writeAsBytesSync(
        ZipEncoder().encode(
          Archive()
            ..addFile(f('aa.apk', 'piece'))
            ..addFile(f('com.long.name.apk', 'app'))
            ..addFile(f('config.arm64_v8a.apk', 'code'))
            ..addFile(f('main.1.obb', 'data'))
            ..addFile(
              f(
                'manifest.json',
                jsonEncode({
                  'split_apks': [
                    {'file': 'com.long.name.apk', 'id': 'base'},
                    {'file': 'aa.apk', 'id': 'aa'},
                  ],
                }),
              ),
            ),
        ),
      );
    final r = await openAppBox(box, Directory('${dir.path}/o'), ['arm64-v8a']);
    expect(r.apks.map((x) => x.readAsStringSync()), ['app', 'piece', 'code']);
    expect(r.data.single.path, endsWith('main.1.obb'));
    box.writeAsBytesSync([1, 2, 3]);
    await expectLater(
      openAppBox(box, Directory('${dir.path}/p'), ['arm64-v8a']),
      throwsA(isA<AppBoxError>()),
    );
  });
}
