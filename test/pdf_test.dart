import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/pdf_export.dart';
import 'package:notty/ui/screens/settings_screen.dart' show createLinkedSample;
import 'package:pdf/widgets.dart' as pw;

import 'fakes.dart';
import 'helpers.dart';

Future<PdfFonts> testFonts() async {
  Future<pw.Font> f(String n) async => pw.Font.ttf(
    ByteData.sublistView(await File('assets/fonts/$n').readAsBytes()),
  );
  return PdfFonts(
    await f('Roboto-Regular.ttf'),
    await f('Roboto-Bold.ttf'),
    await f('Roboto-Italic.ttf'),
  );
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  test('a folder becomes a PDF with contents; secrets stay out', () async {
    await initializeDateFormatting('ru');
    final (_, v) = await newVault();
    final dir = await tempDir();
    final world = await v.createNode(NodeType.folder, null, title: 'Наруто');
    await createLinkedSample(v, world.id);
    final acc = await v.createNode(NodeType.account, world.id, title: 'Почта');
    acc.data.addAll({'login': 'me', 'password': 'Секрет123'});
    await v.save(acc);
    final hero = v.all.firstWhere((n) => n.title == 'Итачи Учиха');
    final img = await writeImage('${dir.path}/p.bmp', 0x884422);
    final a = await v.addFileAttachment(hero, img, kind: AttachmentKind.image);
    hero.gallery = [a.id];
    final sec = Section(title: 'История');
    sec.blocks = [
      Block(text: 'Ушёл из деревни ради [[Саске Учиха]].'),
      Block(kind: BlockKind.image, ref: a.id, width: 0.4, text: 'Подпись'),
      Block(kind: BlockKind.toggle, ref: 'Спойлер', text: 'Правда о клане'),
    ];
    hero.sections = [sec];
    await v.save(hero);

    final notes = pdfContents(v, world);
    expect(notes.map((e) => e.$2.title), contains('Итачи Учиха'));
    final out = await buildPdf(
      v,
      notes,
      File('${dir.path}/Наруто.pdf'),
      title: 'Наруто',
      fonts: await testFonts(),
      cover: true,
    );
    final bytes = await out.readAsBytes();
    expect(String.fromCharCodes(bytes.take(4)), '%PDF');
    expect(bytes.length, greaterThan(10000));
    // A deeper look where poppler is installed (not on CI).
    ProcessResult? txt;
    try {
      txt = await Process.run('pdftotext', [out.path, '-']);
    } on ProcessException {
      txt = null;
    }
    if (txt != null && txt.exitCode == 0) {
      final s = txt.stdout as String;
      expect(s, contains('Содержание'));
      expect(s, contains('Итачи Учиха'));
      expect(s, contains('Ушёл из деревни ради Саске Учиха'));
      expect(s, isNot(contains('Секрет123')));
      expect(s, isNot(contains('[[')));
    }
    // Kept for a look: build/pdf_sample.pdf
    await out.copy('build/pdf_sample.pdf');
  });
}
