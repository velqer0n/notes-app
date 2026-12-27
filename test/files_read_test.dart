import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/boxes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/subtitles.dart';
import 'package:notty/data/table_file.dart';

import 'fakes.dart';
import 'helpers.dart';

Uint8List _zip(Map<String, List<int>> files) {
  final a = Archive();
  files.forEach((n, b) => a.addFile(ArchiveFile(n, b.length, b)));
  return Uint8List.fromList(ZipEncoder().encode(a));
}

Uint8List _bytes(String s) => Uint8List.fromList(utf8.encode(s));

/// A phone that opens rar: it is a zip under another name here.
class _Phone extends FakeServices {
  _Phone(super.root);
  int taken = 0;
  @override
  Future<List<BoxEntry>?> boxList(String path, String password) async {
    if (!path.endsWith('.cbr')) return null;
    final z = await PageZip.open(FileSource(File(path)));
    return [
      for (final (i, e) in z.entries.indexed) BoxEntry(i, e.name, e.size),
    ];
  }

  @override
  Future<void> boxTake(
    String path,
    String password,
    String dir,
    List<int> which,
  ) async {
    taken++;
    final z = await PageZip.open(FileSource(File(path)));
    for (final i in which) {
      await z.copyTo(z.entries[i], File('$dir/$i'));
    }
  }
}

void main() {
  test('text tables: any separator, quotes, letters of Windows', () {
    final t = readTable(
      _bytes('Имя;Цена\r\n"Кит; большой";"1 ""000"""\r\nЁж;\r\n\r\n'),
      'a.csv',
    ).single;
    expect(t.rows, [
      ['Имя', 'Цена'],
      ['Кит; большой', '1 "000"'],
      ['Ёж', ''],
    ]);
    // A comma inside words is no separator when tabs part the line.
    expect(readTable(_bytes('а, б\tв\nг\tд, е'), 'a.tsv').single.rows.first, [
      'а, б',
      'в',
    ]);
    final win = Uint8List.fromList([0xCA, 0xE8, 0xF2, 0x2C, 0x31]);
    expect(readTable(win, 'a.csv').single.rows.single, ['Кит', '1']);
  });

  test('Excel: sheets, shared words, dates, gaps', () {
    const ns = 'xmlns="x" xmlns:r="r"';
    final b = _zip({
      'xl/workbook.xml': _bytes(
        '<workbook $ns><sheets><sheet name="Долги" sheetId="1" r:id="rId7"/>'
        '<sheet name="Два" sheetId="2" r:id="rId8"/></sheets></workbook>',
      ),
      'xl/_rels/workbook.xml.rels': _bytes(
        '<Relationships><Relationship Id="rId7" Target="worksheets/b.xml"/>'
        '<Relationship Id="rId8" Target="/xl/worksheets/a.xml"/>'
        '</Relationships>',
      ),
      'xl/sharedStrings.xml': _bytes(
        '<sst><si><t>Кто</t></si><si><r><t>Ки</t></r><r><t>т</t></r>'
        '<rPh><t>кана</t></rPh></si></sst>',
      ),
      'xl/styles.xml': _bytes(
        '<styleSheet><numFmts><numFmt numFmtId="170" '
        'formatCode="dd/mm/yy h:mm"/></numFmts><cellStyleXfs><xf numFmtId="9"/>'
        '</cellStyleXfs><cellXfs><xf numFmtId="0"/><xf numFmtId="14"/>'
        '<xf numFmtId="170"/><xf numFmtId="9"/></cellXfs></styleSheet>',
      ),
      'xl/worksheets/b.xml': _bytes(
        '<worksheet><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c>'
        '<c r="C1" t="s"><v>1</v></c></row><row r="3">'
        '<c r="A3" s="1"><v>46023</v></c><c r="B3" s="2"><v>46023.5</v></c>'
        '<c r="C3" s="3"><v>0.25</v></c>'
        '<c r="D3"><f>A+B</f><v>0.30000000000000004</v></c>'
        '<c r="AA3" t="b"><v>1</v></c></row></sheetData></worksheet>',
      ),
      'xl/worksheets/a.xml': _bytes(
        '<worksheet><sheetData><row><c t="inlineStr"><is><t>Ёж</t></is></c>'
        '<c><v>5</v></c></row></sheetData></worksheet>',
      ),
    });
    final t = readTable(b, 'a.xlsx');
    expect([for (final s in t) s.name], ['Долги', 'Два']);
    expect(t[0].rows[0], ['Кто', '', 'Кит']);
    expect(t[0].rows[1], isEmpty);
    expect(t[0].rows[2].take(4), [
      '01.01.2026',
      '01.01.2026 12:00',
      '25%',
      '0,3',
    ]);
    expect(t[0].rows[2][26], 'да');
    expect(columnName(26), 'AA');
    expect(t[1].rows.single, ['Ёж', '5']);
    expect(
      () => readTable(Uint8List.fromList([0xD0, 0xCF, 1, 2]), 'a.xls'),
      throwsA(isA<TableError>()),
    );
  });

  test('subtitles: srt, vtt, ass', () {
    final srt = parseSubtitles(
      '1\r\n00:00:01,000 --> 00:00:02,500\r\n<i>Кит</i>\r\nплывёт\r\n\r\n'
      '2\r\n00:00:02,000 --> 00:00:04,000\r\n- Да\r\n',
    );
    expect(srt.map((c) => c.text), ['Кит\nплывёт', '- Да']);
    Duration ms(int n) => Duration(milliseconds: n);
    expect(saidAt(srt, ms(500)), '');
    expect(saidAt(srt, ms(1500)), 'Кит\nплывёт');
    expect(saidAt(srt, ms(2200)), 'Кит\nплывёт\n- Да');
    expect(saidAt(srt, ms(2200), ms(1500)), '');
    expect(saidAt(srt, ms(4000)), '');
    final vtt = parseSubtitles('WEBVTT\n\n00:01.000 --> 00:02.000\nЁж\n');
    expect((vtt.single.from, vtt.single.text), (ms(1000), 'Ёж'));
    final ass = parseSubtitles(
      '[Script Info]\n[V4+ Styles]\nFormat: Name, Fontname\n[Events]\n'
      'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, '
      'Effect, Text\n'
      r'Dialogue: 1,0:00:01.20,0:00:03.00,D,,0,0,0,,{\an8}Кит, привет\NЁж'
      '\n'
      r'Dialogue: 0,0:00:01.20,0:00:03.00,D,,0,0,0,,{\bord3}Кит, привет\NЁж'
      '\n'
      r'Dialogue: 0,0:00:01.20,0:00:03.00,D,,0,0,0,,{\p1}m 0 0 l 9 9'
      '\n',
    );
    expect(ass.single.text, 'Кит, привет\nЁж');
    expect(ass.single.from, ms(1200));
  });

  test('subtitles go with the video of their name', () {
    final at = DateTime(2026);
    Attachment a(String id, AttachmentKind k, String name) =>
        Attachment(id: id, kind: k, name: name, createdAt: at);
    final v = a('v', AttachmentKind.video, 'Серия 1.mp4');
    final n = Node(id: 'n', type: NodeType.note, createdAt: at)
      ..attachments.addAll([
        v,
        a('x', AttachmentKind.file, 'Серия 10.srt'),
        a('s', AttachmentKind.file, 'Серия 1.ru.srt'),
      ]);
    expect(subtitlesOf(n, v)?.id, 's');
    chooseSubtitles(n, v, 'x');
    expect(subtitlesOf(n, v)?.id, 'x');
    chooseSubtitles(n, v, '');
    expect(subtitlesOf(n, v), isNull);
  });

  test('names of old zips are read; none becomes a path', () async {
    expect(boxName(Uint8List.fromList([0x8A, 0xA8, 0xE2])), 'Кит');
    expect(boxName(Uint8List.fromList([0xCA, 0xE8, 0xF2])), 'Кит');
    final d = await tempDir();
    final f = File('${d.path}/a.zip')
      ..writeAsBytesSync(_zip({'../../злой.txt': _bytes('x')}));
    final box = await Box.open(FakeServices(d), f);
    final to = Directory('${d.path}/out');
    final got = await box.take(box.files, to);
    expect(got.values.single.parent.path, to.path);
  });

  test('chapters in rar come as they do in zip', () async {
    final (_, v) = await newVault();
    final d = await tempDir();
    final page = await writeImage('${d.path}/p.bmp', 0x102030);
    final b = page.readAsBytesSync();
    final root = Directory('${d.path}/Кит')..createSync();
    for (final i in [1, 2]) {
      File('${root.path}/Глава $i.cbr').writeAsBytesSync(
        _zip({'с/1.bmp': b, 'с/2.bmp': b, if (i == 2) 'с/3.bmp': b}),
      );
    }
    final s = _Phone(d);
    final boxes = unboxer(s, d);
    final found = (await scanFolder(root, boxes: boxes))!;
    expect(found.foreign, 0);
    final r = await takeIn(v, found, null, d, boxes: boxes);
    expect(r.failed, isEmpty);
    // Not compared byte by byte: the files of the phone are not «sources».
    expect(r.sources, isEmpty);
    expect(r.changed, hasLength(2));
    final n = v.allNotes().single;
    expect(chaptersOf(n).map((c) => c.pages), [2, 3]);
    expect(
      d.listSync().where((f) => f.path.contains('box_')),
      isEmpty,
      reason: 'nothing unpacked stays',
    );
  });

  test('a guest is in no list, leaves nothing, or becomes a note', () async {
    final (store, v) = await newVault();
    final f = File('${(await tempDir()).path}/a.txt')..writeAsStringSync('кит');
    final n = v.addGuest('Кит');
    final a = await v.addFileAttachment(n, f, kind: AttachmentKind.file);
    expect(v.get(n.id), n);
    expect(v.allNotes(), isEmpty);
    expect(v.search('кит'), isEmpty);
    expect(store.attachmentFile(a.id).existsSync(), isTrue);
    // Killed while it was looked at: the file goes as the app opens.
    await v.flush();
    final again = await reopen(store);
    await again.flush();
    expect(store.attachmentFile(a.id).existsSync(), isFalse);

    final m = again.addGuest('Ёж');
    final b = await again.addFileAttachment(m, f, kind: AttachmentKind.file);
    await again.keepGuest(m, null);
    await again.dropGuest(m);
    final third = await reopen(store);
    expect(third.allNotes().single.title, 'Ёж');
    expect(store.attachmentFile(b.id).existsSync(), isTrue);

    final gone = third.addGuest('Лис');
    final c = await third.addFileAttachment(gone, f, kind: AttachmentKind.file);
    await third.dropGuest(gone);
    expect(store.attachmentFile(c.id).existsSync(), isFalse);
  });
}
