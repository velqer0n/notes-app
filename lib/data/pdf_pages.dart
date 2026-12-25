/// PDF files of the vault: opened without a decrypted copy, put together
/// from photos and from other PDFs, and where each was left.
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import 'models.dart';
import 'page_zip.dart';
import 'vault.dart';

bool isPdf(Attachment a) =>
    a.kind == AttachmentKind.file && a.name.toLowerCase().endsWith('.pdf');

/// Asks for the password of a file that has one; null: given up.
typedef AskPassword = Future<String?> Function();

/// [cache] is only for fonts the file does not carry.
Future<void> preparePdf(Directory cache) async {
  Pdfrx.cacheDirectoryPath ??= cache.path;
  await pdfrxFlutterInitialize();
}

/// Opens [a] piece by piece from its encrypted file.
Future<PdfDocument> openVaultPdf(
  Vault vault,
  Attachment a, {
  AskPassword? password,
}) async {
  final src = SealedSource(vault.cipher, vault.store.attachmentFile(a.id));
  return PdfDocument.openCustom(
    read: (buffer, from, count) async {
      final b = await src.read(from, count);
      buffer.setAll(0, b);
      return b.length;
    },
    fileSize: await src.length(),
    sourceName: '${a.id}:${DateTime.now().microsecondsSinceEpoch}',
    passwordProvider: password,
  );
}

/// Where a PDF was left and what is marked in it.
class PdfPlace {
  final int page, of;
  final List<int> marks;
  final bool dark;
  const PdfPlace({
    this.page = 1,
    this.of = 0,
    this.marks = const [],
    this.dark = false,
  });

  static PdfPlace read(Node n, String id) {
    final m = (n.data['pdf'] as Map?)?[id];
    if (m is! Map) return const PdfPlace();
    return PdfPlace(
      page: (m['page'] as num?)?.toInt() ?? 1,
      of: (m['of'] as num?)?.toInt() ?? 0,
      marks: [for (final x in (m['marks'] as List?) ?? const []) x as int],
      dark: m['dark'] == true,
    );
  }

  void write(Node n, String id) {
    n.data['pdf'] = {
      for (final e in ((n.data['pdf'] as Map?) ?? const {}).entries)
        // Files that are gone take their places along.
        if (n.attachments.any((a) => a.id == e.key)) e.key as String: e.value,
      id: {
        'page': page,
        'of': of,
        if (marks.isNotEmpty) 'marks': marks,
        if (dark) 'dark': true,
      },
    };
  }

  PdfPlace copyWith({int? page, int? of, List<int>? marks, bool? dark}) =>
      PdfPlace(
        page: page ?? this.page,
        of: of ?? this.of,
        marks: marks ?? this.marks,
        dark: dark ?? this.dark,
      );
}

/// A photo as a JPEG for a page: upright, no side longer than [side].
Future<({Uint8List bytes, int width, int height})> pageJpeg(
  File photo, {
  int side = 2400,
}) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(
    await photo.readAsBytes(),
  );
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (w, h) {
      final k = math.min(1.0, side / math.max(w, h));
      return ui.TargetImageSize(
        width: math.max(1, (w * k).round()),
        height: math.max(1, (h * k).round()),
      );
    },
  );
  final frame = await codec.getNextFrame();
  codec.dispose();
  final im = frame.image;
  final w = im.width, h = im.height;
  final raw = (await im.toByteData())!.buffer;
  im.dispose();
  return (bytes: await jpegOf(raw, w, h), width: w, height: h);
}

/// Apart, so that only the pixels go to the other isolate.
Future<Uint8List> jpegOf(ByteBuffer raw, int w, int h) => Isolate.run(() {
  final m = img.Image.fromBytes(
    width: w,
    height: h,
    bytes: raw,
    numChannels: 4,
  );
  return img.encodeJpg(m, quality: 85);
});

/// A PDF where every photo is a page of its own shape, A4 wide or high.
Future<File> photosToPdf(
  List<File> photos,
  File target, {
  void Function(double done)? progress,
}) async {
  final doc = pw.Document(creator: 'Notty');
  for (final (i, f) in photos.indexed) {
    final p = await pageJpeg(f);
    final k = PdfPageFormat.a4.height / math.max(p.width, p.height).toDouble();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(p.width * k, p.height * k),
        build: (_) => pw.Image(pw.MemoryImage(p.bytes), fit: pw.BoxFit.fill),
      ),
    );
    progress?.call((i + 1) / photos.length);
  }
  return target.writeAsBytes(await doc.save(), flush: true);
}

/// A new PDF of [pages], which may come from several files and be turned.
Future<File> pagesToPdf(List<PdfPage> pages, File target) async {
  final doc = await PdfDocument.createNew(sourceName: target.path);
  try {
    doc.pages = pages;
    return await target.writeAsBytes(await doc.encodePdf(), flush: true);
  } finally {
    await doc.dispose();
  }
}

/// Page [p] as a picture good enough to recognise letters in.
Future<File> pagePicture(PdfPage p, File target, {int side = 2200}) async {
  final k = side / math.max(p.width, p.height);
  final w = (p.width * k).round(), h = (p.height * k).round();
  final image = await p.render(
    fullWidth: w.toDouble(),
    fullHeight: h.toDouble(),
    backgroundColor: 0xFFFFFFFF,
  );
  if (image == null) throw const FormatException('страница не открылась');
  final done = await image.createImage();
  image.dispose();
  final png = await done.toByteData(format: ui.ImageByteFormat.png);
  done.dispose();
  return target.writeAsBytes(png!.buffer.asUint8List(), flush: true);
}
