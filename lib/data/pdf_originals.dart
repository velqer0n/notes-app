/// The very pictures a PDF was put together from. A chapter kept as a PDF is
/// mostly one JPEG on each page: taken out as it is, it costs nothing and
/// loses nothing, while drawing the page anew takes seconds and blurs it.
library;

import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium;
import 'package:pdfrx/pdfrx.dart';

/// [bytes]: the picture as it lies in the file, when it can be taken so.
/// [width]: how wide it is; the page drawn this wide is as sharp as it was.
typedef PageOriginal = ({Uint8List? bytes, int width});

/// The one picture page [index] (from 0) consists of; null: the page is
/// made of something else as well.
Future<PageOriginal?> pageOriginal(PdfDocument doc, int index) async {
  try {
    final handle = await doc.useNativeDocumentHandle((h) => h);
    // In the worker of the library: two threads in it at once break it.
    return await PdfrxEntryFunctions.instance.compute(_look, (
      handle,
      index,
      Pdfrx.pdfiumModulePath,
    ));
  } catch (_) {
    return null;
  }
}

pdfium.PDFium? _lib;

PageOriginal? _look((int, int, String?) m) {
  final (handle, index, path) = m;
  final l = _lib ??= pdfium.getPdfium(modulePath: path);
  final page = l.FPDF_LoadPage(pdfium.FPDF_DOCUMENT.fromAddress(handle), index);
  if (page == nullptr) return null;
  final mem = Arena();
  try {
    if (l.FPDFPage_CountObjects(page) != 1 ||
        l.FPDFPage_GetRotation(page) != 0 ||
        l.FPDFPage_GetAnnotCount(page) > 0) {
      return null;
    }
    final o = l.FPDFPage_GetObject(page, 0);
    if (o == nullptr || l.FPDFPageObj_GetType(o) != pdfium.FPDF_PAGEOBJ_IMAGE) {
      return null;
    }
    final w = mem<UnsignedInt>(), h = mem<UnsignedInt>();
    if (l.FPDFImageObj_GetImagePixelSize(o, w, h) == 0) return null;
    // All of the page and nothing past its edges, not turned over.
    final at = mem<pdfium.FS_MATRIX>();
    if (l.FPDFPageObj_GetMatrix(o, at) == 0) return null;
    final wide = l.FPDF_GetPageWidthF(page), high = l.FPDF_GetPageHeightF(page);
    final x = at.ref;
    bool near(double a, double b, double of) => (a - b).abs() <= of * 0.01;
    final left = mem<Float>(), low = mem<Float>();
    final right = mem<Float>(), top = mem<Float>();
    if (l.FPDFPageObj_GetBounds(o, left, low, right, top) == 0) return null;
    final full =
        x.a > 0 &&
        x.d > 0 &&
        near(x.b, 0, wide) &&
        near(x.c, 0, high) &&
        near(right.value - left.value, wide, wide) &&
        near(top.value - low.value, high, high) &&
        // Not squeezed: the shape of the page is that of the picture.
        near(wide / high * h.value, w.value.toDouble(), w.value.toDouble());
    if (!full) return null;
    final PageOriginal drawn = (bytes: null, width: w.value);
    if (l.FPDFPageObj_HasTransparency(o) != 0 ||
        l.FPDFImageObj_GetImageFilterCount(o) != 1) {
      return drawn;
    }
    final name = mem<Uint8>(32);
    final n = l.FPDFImageObj_GetImageFilter(o, 0, name.cast(), 32);
    if (n < 2 || String.fromCharCodes(name.asTypedList(n - 1)) != 'DCTDecode') {
      return drawn;
    }
    final info = mem<pdfium.FPDF_IMAGEOBJ_METADATA>();
    // Inks and palettes look otherwise outside of the file.
    if (l.FPDFImageObj_GetImageMetadata(o, page, info) == 0 ||
        !const {
          pdfium.FPDF_COLORSPACE_DEVICEGRAY,
          pdfium.FPDF_COLORSPACE_DEVICERGB,
          pdfium.FPDF_COLORSPACE_CALGRAY,
          pdfium.FPDF_COLORSPACE_CALRGB,
          pdfium.FPDF_COLORSPACE_ICCBASED,
        }.contains(info.ref.colorspace) ||
        info.ref.bits_per_pixel > 24) {
      return drawn;
    }
    final size = l.FPDFImageObj_GetImageDataRaw(o, nullptr, 0);
    if (size < 4) return drawn;
    final raw = mem<Uint8>(size);
    if (l.FPDFImageObj_GetImageDataRaw(o, raw.cast(), size) != size) {
      return drawn;
    }
    final bytes = Uint8List.fromList(raw.asTypedList(size));
    return bytes[0] == 0xFF && bytes[1] == 0xD8
        ? (bytes: bytes, width: w.value)
        : drawn;
  } finally {
    mem.releaseAll();
    l.FPDF_ClosePage(page);
  }
}
