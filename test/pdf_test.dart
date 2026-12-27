import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/pdf_pages.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/pdf/pdf_reader.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import 'fakes.dart';
import 'helpers.dart';

/// [pages] pages that say «Лист N кит».
Future<Uint8List> _book(int pages) async {
  final font = pw.Font.ttf(
    File('assets/fonts/Roboto-Regular.ttf')
        .readAsBytesSync()
        .buffer
        .asByteData(),
  );
  final d = pw.Document();
  for (var i = 1; i <= pages; i++) {
    d.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a5,
        build: (_) => pw.Text('Лист $i кит', style: pw.TextStyle(font: font)),
      ),
    );
  }
  return d.save();
}

File _photo(Directory dir, String name, int w, int h) =>
    File('${dir.path}/$name')
      ..writeAsBytesSync(img.encodeJpg(img.Image(width: w, height: h)));

Future<List<String>> _said(Vault v, Attachment a) async {
  final d = await openVaultPdf(v, a);
  try {
    return [
      for (final p in d.pages) (await p.loadText())?.fullText.trim() ?? '',
    ];
  } finally {
    await d.dispose();
  }
}

void main() {
  test('photos: a page each, of its own shape', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final dir = await tempDir();
    await preparePdf(dir);
    final f = await photosToPdf([
      _photo(dir, 'a.jpg', 300, 600),
      _photo(dir, 'b.jpg', 800, 400),
    ], File('${dir.path}/o.pdf'));
    final d = await PdfDocument.openData(
      await f.readAsBytes(),
      sourceName: 'o',
    );
    expect(d.pages, hasLength(2));
    expect(d.pages[0].height / d.pages[0].width, closeTo(2, 0.01));
    expect(d.pages[1].width / d.pages[1].height, closeTo(2, 0.01));
    await d.dispose();
  });

  test('a big photo is made smaller, a small one is not', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final dir = await tempDir();
    final big = await pageJpeg(_photo(dir, 'a.jpg', 1000, 500), side: 400);
    expect((big.width, big.height), (400, 200));
    final small = await pageJpeg(_photo(dir, 'b.jpg', 100, 50), side: 400);
    expect((small.width, small.height), (100, 50));
  });

  test('the place goes with the file', () {
    final n = Node(
      id: 'n',
      type: NodeType.note,
      title: '',
      attachments: [
        Attachment(id: 'a', kind: AttachmentKind.file, name: 'x.PDF'),
      ],
      data: {
        'pdf': {
          'gone': {'page': 3},
        },
      },
    );
    expect(isPdf(n.attachments.single), isTrue);
    expect(PdfPlace.read(n, 'a').page, 1);
    const PdfPlace(page: 7, of: 9, marks: [2, 7]).write(n, 'a');
    final p = PdfPlace.read(n, 'a');
    expect((p.page, p.of, p.dark), (7, 9, false));
    expect(p.marks, [2, 7]);
    expect((n.data['pdf'] as Map).keys, ['a']);
  });

  Future<(dynamic, FakeServices, Node)> note(
    WidgetTester tester, {
    int pages = 5,
  }) async {
    final (app, s) = await startApp(tester);
    await setupVault(tester);
    final n = await io(tester, () async {
      final n = await app.vault.createNode(NodeType.note, null, title: 'Книга');
      final f = File('${s.root.path}/b.pdf')
        ..writeAsBytesSync(await _book(pages));
      await app.vault.addFileAttachment(
        n,
        f,
        kind: AttachmentKind.file,
        name: 'Книга.pdf',
      );
      return n;
    });
    unawaited(openNode(tester.element(find.byType(Scaffold).last), n));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    return (app, s, n);
  }

  Future<void> openBook(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Книга.pdf'));
    await tester.tap(find.text('Книга.pdf'));
    await pumpUntil(tester, find.byType(PdfViewer));
    await pumpIo(tester, rounds: 20);
  }

  testWidgets('read inside: place, bookmark, search', (tester) async {
    final (app, s, n) = await note(tester);
    await openBook(tester);
    expect(s.openedFiles, isEmpty);
    expect(find.text('1 из 5'), findsOneWidget);
    final reader = tester.state<PdfReaderState>(find.byType(PdfReader));
    for (var i = 0; i < 20 && reader.page != 3; i++) {
      unawaited(reader.goTo(3));
      await pumpIo(tester, rounds: 10);
    }
    expect(find.text('3 из 5'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pdfMark')));
    await pumpIo(tester);
    expect(PdfPlace.read(app.vault.get(n.id)!, n.attachments.single.id).marks, [
      3,
    ]);

    await tester.tap(find.byKey(const Key('pdfSearch')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('pdfWords')), 'КИТ');
    await tester.pump(const Duration(milliseconds: 400));
    // The nearest on, not the first in the file.
    await pumpUntil(tester, find.text('3/5'));
    await tester.tap(find.byKey(const Key('pdfSearchClose')));
    await tester.pump(const Duration(seconds: 1));

    // Back, and in again: at the same page.
    await tester.binding.handlePopRoute();
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 1));
    await pumpIo(tester);
    expect(find.textContaining('страница 3 из 5'), findsOneWidget);
    await openBook(tester);
    expect(find.text('3 из 5'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('pages: thrown out, moved, saved, and brought back', (
    tester,
  ) async {
    final (app, _, n) = await note(tester, pages: 3);
    await openBook(tester);
    await tester.tap(find.byKey(const Key('pdfMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Страницы:'));
    await pumpUntil(tester, find.byKey(const Key('page_2')));
    await tester.tap(find.byKey(const Key('page_0')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('pagesDrop')));
    await tester.pump();
    // The last one before the first.
    final g = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('page_1'))),
    );
    await tester.pump(const Duration(seconds: 1));
    await g.moveTo(tester.getCenter(find.byKey(const Key('page_0'))));
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.tap(find.byKey(const Key('pagesSave')));
    await pumpUntil(tester, find.text('1 из 2'));
    var a = app.vault.get(n.id)!.attachments.single as Attachment;
    expect(await io(tester, () => _said(app.vault, a)), [
      'Лист 3 кит',
      'Лист 2 кит',
    ]);
    await io(tester, () => app.vault.revertEdited(a));
    a = app.vault.get(n.id)!.attachments.single;
    expect(await io(tester, () => _said(app.vault, a)), hasLength(3));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('sheets from the camera: a new note with a PDF', (tester) async {
    final (app, s) = await startApp(tester);
    await setupVault(tester);
    await io(tester, () async {
      final d = await s.tempDir();
      s.sheets = [_photo(d, '1.jpg', 200, 300), _photo(d, '2.jpg', 200, 300)];
    });
    await tester.tap(find.byType(FloatingActionButton).first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('createScan')));
    await tester.tap(find.byKey(const Key('createScan')));
    await tester.pumpAndSettle();
    expect(find.text('Снято листов: 2'), findsOneWidget);
    await tester.tap(find.byKey(const Key('scanPdf')));
    await pumpUntil(tester, find.textContaining('.pdf'));
    final n = app.vault.search('Скан').first;
    await io(tester, () async {
      await preparePdf(await s.tempDir());
      expect(await _said(app.vault, n.attachments.single), hasLength(2));
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('sheets as text; no scanner is told plainly', (tester) async {
    final (app, s, n) = await note(tester, pages: 1);
    s.ocrText = 'Договор';
    await io(tester, () async {
      s.sheets = [_photo(await s.tempDir(), '1.jpg', 200, 300)];
    });
    Future<void> scan() async {
      await tester.ensureVisible(find.byKey(const Key('bar_camera')));
      await tester.tap(find.byKey(const Key('bar_camera')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('takeScan')));
      await tester.pumpAndSettle();
    }

    await scan();
    await tester.tap(find.byKey(const Key('scanText')));
    await pumpUntil(tester, find.byKey(const Key('ocrInsert')));
    await tester.tap(find.byKey(const Key('ocrInsert')));
    await pumpIo(tester);
    expect(app.vault.get(n.id)!.text, 'Договор');
    await tester.pump(const Duration(seconds: 10));
    s.sheets = null;
    await scan();
    expect(find.text('Сканер не открылся'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
