import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/ink.dart';
import 'package:notty/data/pdf_pages.dart';
import 'package:notty/data/pdf_stamp.dart';
import 'package:pdf/pdf.dart' as raw;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import 'helpers.dart';

const _all = [Offset.zero, Offset(1, 0), Offset(1, 1), Offset(0, 1)];

Ink _bar(int w, int h, int l, int t, int r, int b) {
  final k = Ink.empty(w, h);
  for (var y = t; y < b; y++) {
    k.a.fillRange(y * w + l, y * w + r, 255);
  }
  return k;
}

int _sum(Ink k) => k.a.where((v) => v > 127).length;

void main() {
  test('ink comes off patterned paper in a shadow', () {
    const w = 300, h = 120;
    final px = Uint8List(w * h * 4);
    bool line(int x, int y) =>
        (y - (60 + 25 * math.sin(x / 20))).abs() < 2.5 && x > 30 && x < 270;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        // Pale waves of a card, the right side darker, a speck of dust.
        final shade = 1 - .45 * x / w;
        final wave = (x + y) % 9 < 2 ? .86 : 1.0;
        var c = [235 * wave, 240.0, 225 * wave];
        if (line(x, y)) c = [40, 55, 130];
        if (x == 150 && y == 110) c = [0, 0, 0];
        for (var i = 0; i < 3; i++) {
          px[(y * w + x) * 4 + i] = (c[i] * shade).round();
        }
      }
    }
    final k = inkFromPhoto(px, w, h, _all, side: w);
    expect((k.width, k.height), (w, h));
    var wrong = 0, lost = 0;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final on = k.a[y * w + x] > 127;
        if (on && !line(x, y)) wrong++;
        if (!on && line(x, y)) lost++;
      }
    }
    expect(wrong, lessThan(40));
    expect(lost, lessThan(40));
    expect(k.a[110 * w + 150], 0);
  });

  test('pulled straight, thicker, thinner, rubbed, trimmed, kept', () {
    // A line that climbs: its right side is pulled down.
    final k = Ink.empty(200, 100);
    for (var x = 20; x < 180; x++) {
      for (var d = -2; d <= 2; d++) {
        k.a[(80 - x ~/ 4 + d) * 200 + x] = 255;
      }
    }
    final straight = k.pulled(const [
      Offset.zero,
      Offset(1, .5),
      Offset(1, 1.5),
      Offset(0, 1),
    ]);
    expect((straight.width, straight.height), (200, 150));
    final flat = straight.trimmed(air: 0);
    expect(flat.height, lessThan(10));
    expect(k.trimmed(air: 0).height, greaterThan(40));

    final bar = _bar(200, 100, 20, 45, 180, 53);
    expect(_sum(bar.thicker(1)), greaterThan(_sum(bar) * 1.2));
    expect(_sum(bar.thicker(-.6)), lessThan(_sum(bar) * .9));
    expect(_sum(bar.thicker(-.6)), greaterThan(0));
    expect(bar.thicker(0), same(bar));

    final cut = bar.erased(const [Offset(.5, 0), Offset(.5, 1)], .1);
    expect(cut.a[49 * 200 + 100], 0);
    expect(cut.a[49 * 200 + 40], 255);
    expect(cut.isBlank, isFalse);

    final s = Sign('1', 'Моя', cut, 0x1A3FA0);
    final back = Sign.read(s.toJson())!;
    expect((back.name, back.color), ('Моя', 0x1A3FA0));
    expect(back.ink.a, cut.a);
    expect(Sign.read({'id': 1}), isNull);
  });

  test('kept closed, and come back with a backup', () async {
    final dir = await tempDir();
    final (store, v) = await newVault();
    final one = Sign('1', 'Моя', _bar(40, 20, 5, 8, 35, 12), 0x111111);
    await store.writeSigns(v.cipher, [one.toJson()]);
    expect(
      String.fromCharCodes(store.signsFile.readAsBytesSync()),
      isNot(contains('color')),
    );
    final zip = File('${dir.path}/copy.zip');
    await store.exportBackup(zip);
    await store.writeSigns(v.cipher, []);
    await store.importBackup(zip, 'master', mine: v.rawKey);
    expect(Sign.read((await store.readSigns(v.cipher)).single)!.name, 'Моя');
  });

  test('on a page: in its place, turned pages too; the text stays', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final dir = await tempDir();
    await preparePdf(dir);
    final font = pw.Font.ttf(
      File('assets/fonts/Roboto-Regular.ttf')
          .readAsBytesSync()
          .buffer
          .asByteData(),
    );
    final d = pw.Document();
    for (var i = 0; i < 3; i++) {
      d.addPage(
        pw.Page(
          pageFormat: raw.PdfPageFormat.a5,
          build: (_) => pw.Text('Договор', style: pw.TextStyle(font: font)),
        ),
      );
    }
    final src = await PdfDocument.openData(await d.save());
    // The second page lies on its side.
    src.pages = [src.pages[0], src.pages[1].rotatedCW90(), src.pages[2]];
    final bytes = await src.encodePdf();
    await src.dispose();

    // A solid mark near the right bottom corner, wider than high.
    final ink = _bar(40, 20, 0, 0, 40, 20);
    final doc = await PdfDocument.openData(bytes);
    final done = await stampPdf(doc, [
      Stamp(ink, color: 0xFF0000, page: 0, at: const Offset(.75, .8)),
      Stamp(ink, color: 0xFF0000, page: 1, at: const Offset(.75, .8)),
    ]);
    await doc.dispose();
    final out = await PdfDocument.openData(done);
    expect(out.pages, hasLength(3));
    for (var i = 0; i < 3; i++) {
      final p = out.pages[i];
      expect((await p.loadText())!.fullText, contains('Договор'));
      final im = (await p.render(
        fullWidth: 400,
        fullHeight: 400 * p.height / p.width,
        backgroundColor: 0xFFFFFFFF,
      ))!;
      var l = 9999, t = 9999, r = -1, b = -1;
      for (var y = 0; y < im.height; y++) {
        for (var x = 0; x < im.width; x++) {
          final o = (y * im.width + x) * 4;
          // BGRA
          if (im.pixels[o + 2] > 200 && im.pixels[o] < 60) {
            l = math.min(l, x);
            r = math.max(r, x);
            t = math.min(t, y);
            b = math.max(b, y);
          }
        }
      }
      if (i == 2) {
        expect(r, -1);
      } else {
        expect((l + r) / 2, closeTo(300, 2), reason: 'page $i');
        expect((t + b) / 2, closeTo(im.height * .8, 2), reason: 'page $i');
        expect(r - l, closeTo(120, 3), reason: 'page $i');
        expect(b - t, closeTo(60, 3), reason: 'page $i');
      }
      im.dispose();
    }
    await out.dispose();
  });
}
