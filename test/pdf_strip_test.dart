import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:notty/data/page_zip.dart';
import 'package:notty/data/pdf_pages.dart';
import 'package:notty/data/pdf_originals.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import 'helpers.dart';

Uint8List _picture(int w, int h, int c) {
  final i = img.Image(width: w, height: h);
  img.fill(i, color: img.ColorRgb8(c, 255 - c, 90));
  return img.encodeJpg(i);
}

Future<PdfDocument> _open(Future<Uint8List> b) async =>
    PdfDocument.openData(await b);

Future<Uint8List> _strip(List<Uint8List> pages, {String? words}) {
  final d = pw.Document();
  for (final p in pages) {
    final m = pw.MemoryImage(p);
    d.addPage(
      pw.Page(
        margin: pw.EdgeInsets.zero,
        pageFormat: PdfPageFormat(m.width! * .75, m.height! * .75),
        build: (_) => pw.Stack(
          fit: pw.StackFit.expand,
          children: [pw.Image(m), if (words != null) pw.Text(words)],
        ),
      ),
    );
  }
  return d.save();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('the pictures of a PDF come out as they were put in', () async {
    final dir = await tempDir();
    await preparePdf(dir);
    final put = [_picture(300, 900, 10), _picture(300, 700, 200)];
    final pdf = await _strip(put);
    final d = await _open(Future.value(pdf));
    expect((await pageOriginal(d, 1))!.bytes, put[1]);
    expect(await isStripPdf(d), true);
    await d.dispose();

    final zip = File('${dir.path}/a.zip');
    var drawn = 0;
    await pdfToPages(() => _open(Future.value(pdf)), zip, dir, (f) async {
      drawn++;
      return f;
    }, (_) => true);
    final z = await PageZip.open(FileSource(zip));
    expect(z.pages().map((e) => e.name), ['0001.jpg', '0002.jpg']);
    expect(await z.read(z.pages().first), put.first);
    expect(drawn, 0, reason: 'nothing was drawn or squeezed anew');
  });

  test('a page with more than its picture is drawn whole', () async {
    final dir = await tempDir();
    await preparePdf(dir);
    final d = await _open(
      _strip([_picture(300, 900, 10), _picture(300, 900, 90)], words: 'kit'),
    );
    expect(await pageOriginal(d, 0), null);
    expect(await isStripPdf(d), false);
    await d.dispose();
  });
}
