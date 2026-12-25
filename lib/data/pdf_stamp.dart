/// A signature put onto pages of a PDF: the page itself stays as it was,
/// its text is still text.
library;

import 'dart:ffi';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium;
import 'package:pdfrx/pdfrx.dart';

import 'ink.dart';

class Stamp {
  final Ink ink;
  final int color;

  /// Page from 0; null: on every page.
  final int? page;

  /// The middle, 0..1 of the page as it is seen.
  final Offset at;

  /// Width, 0..1 of the page's width.
  final double size;

  /// Radians, clockwise.
  final double angle;
  const Stamp(
    this.ink, {
    this.color = 0x1A3FA0,
    this.page,
    this.at = const Offset(.5, .5),
    this.size = .3,
    this.angle = 0,
  });

  Stamp copyWith({
    Ink? ink,
    int? color,
    int? Function()? page,
    Offset? at,
    double? size,
    double? angle,
  }) => Stamp(
    ink ?? this.ink,
    color: color ?? this.color,
    page: page == null ? this.page : page(),
    at: at ?? this.at,
    size: size ?? this.size,
    angle: angle ?? this.angle,
  );

  /// Left top, right top and left bottom corners on a page of [w]×[h].
  List<Offset> corners(double w, double h) {
    final hw = size * w / 2, hh = hw * ink.height / ink.width;
    final c = math.cos(angle), s = math.sin(angle);
    final o = Offset(at.dx * w, at.dy * h);
    Offset turn(double x, double y) => o + Offset(x * c - y * s, x * s + y * c);
    return [turn(-hw, -hh), turn(hw, -hh), turn(-hw, hh)];
  }
}

pdfium.PDFium? _lib;

/// Whether [doc] carries an electronic signature.
Future<bool> hasSeal(PdfDocument doc) => doc.useNativeDocumentHandle((address) {
  final f = _lib ??= pdfium.getPdfium(modulePath: Pdfrx.pdfiumModulePath);
  return f.FPDF_GetSignatureCount(pdfium.FPDF_DOCUMENT.fromAddress(address)) >
      0;
});

/// [doc] with [stamps] on it. It is changed in memory only and should not be
/// shown afterwards; the bytes are a file without a password.
Future<Uint8List> stampPdf(PdfDocument doc, List<Stamp> stamps) async {
  await doc.useNativeDocumentHandle((address) {
    final f = _lib ??= pdfium.getPdfium(modulePath: Pdfrx.pdfiumModulePath);
    final d = pdfium.FPDF_DOCUMENT.fromAddress(address);
    final count = f.FPDF_GetPageCount(d);
    for (var i = 0; i < count; i++) {
      final mine = [
        for (final s in stamps)
          if (s.page == null || s.page == i) s,
      ];
      if (mine.isEmpty) continue;
      final page = f.FPDF_LoadPage(d, i);
      if (page == nullptr) throw FormatException('страница ${i + 1}');
      try {
        for (final s in mine) {
          _put(f, d, page, s);
        }
        if (f.FPDFPage_GenerateContent(page) == 0) {
          throw FormatException('страница ${i + 1}');
        }
      } finally {
        f.FPDF_ClosePage(page);
      }
    }
  });
  return doc.encodePdf(removeSecurity: true);
}

void _put(
  pdfium.PDFium f,
  pdfium.FPDF_DOCUMENT doc,
  pdfium.FPDF_PAGE page,
  Stamp s,
) {
  final w = s.ink.width, h = s.ink.height;
  final pixels = calloc<Uint8>(w * h * 4);
  final m = calloc<pdfium.FS_MATRIX>();
  final x = calloc<Double>(), y = calloc<Double>();
  pdfium.FPDF_BITMAP bitmap = nullptr;
  try {
    final p = pixels.asTypedList(w * h * 4);
    for (var i = 0; i < w * h; i++) {
      p[i * 4] = s.color & 255;
      p[i * 4 + 1] = s.color >> 8 & 255;
      p[i * 4 + 2] = s.color >> 16 & 255;
      p[i * 4 + 3] = s.ink.a[i];
    }
    bitmap = f.FPDFBitmap_CreateEx(
      w,
      h,
      pdfium.FPDFBitmap_BGRA,
      pixels.cast(),
      w * 4,
    );
    final o = f.FPDFPageObj_NewImageObj(doc);
    if (bitmap == nullptr ||
        o == nullptr ||
        f.FPDFImageObj_SetBitmap(nullptr, 0, o, bitmap) == 0) {
      throw const FormatException('подпись');
    }
    // The page as it is seen (turned, cut) in fine steps, so that whole
    // numbers are exact enough.
    final pw = f.FPDF_GetPageWidthF(page), ph = f.FPDF_GetPageHeightF(page);
    final k = 40000 / math.max(pw, ph);
    final sw = (pw * k).round(), sh = (ph * k).round();
    Offset onPage(Offset q) {
      f.FPDF_DeviceToPage(
        page,
        0,
        0,
        sw,
        sh,
        0,
        q.dx.round(),
        q.dy.round(),
        x,
        y,
      );
      return Offset(x.value, y.value);
    }

    final [lt, rt, lb] = [
      for (final c in s.corners(sw.toDouble(), sh.toDouble())) onPage(c),
    ];
    // A picture in a PDF is a square of 1×1 with its zero at the bottom.
    m.ref
      ..a = rt.dx - lt.dx
      ..b = rt.dy - lt.dy
      ..c = lt.dx - lb.dx
      ..d = lt.dy - lb.dy
      ..e = lb.dx
      ..f = lb.dy;
    f.FPDFPageObj_SetMatrix(o, m);
    f.FPDFPage_InsertObject(page, o);
  } finally {
    if (bitmap != nullptr) f.FPDFBitmap_Destroy(bitmap);
    calloc
      ..free(pixels)
      ..free(m)
      ..free(x)
      ..free(y);
  }
}
