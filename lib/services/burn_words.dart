import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../core/moving.dart';
import '../data/manga.dart';
import '../data/page_looks.dart' show pagePixels;
import '../data/page_words.dart';
import '../data/page_zip.dart';
import '../data/pdf_pages.dart' show jpegOf;
import '../data/phone_folder.dart' show sealed;
import '../data/photo_look.dart' show Pixels;
import '../data/vault.dart';
import '../ui/manga/words_paint.dart';
import 'comic_words.dart';

const _rows = 1024;

/// The page [bytes] with [words] drawn in, as a JPEG; null: it does not
/// open.
Future<Uint8List?> pageWithWords(
  Uint8List bytes,
  (int, int) size,
  List<PageBubble> words,
) async {
  final (w, h) = size;
  // As it is, unless it would not go into the memory of a phone.
  final p = await pagePixels(
    bytes,
    math.min(w, math.sqrt(30e6 * w / math.max(1, h)).floor()),
  );
  if (p == null) return null;
  await _draw(p, WordsPaint(words));
  return jpegOf(p.rgba.buffer, p.w, p.h);
}

/// A strip is too tall for one picture: drawn piece by piece.
Future<void> _draw(Pixels p, WordsPaint words) async {
  for (var y = 0; y < p.h; y += _rows) {
    final rows = math.min(_rows, p.h - y);
    final part = Uint8List.sublistView(
      p.rgba,
      y * p.w * 4,
      (y + rows) * p.w * 4,
    );
    final got = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      part,
      p.w,
      rows,
      ui.PixelFormat.rgba8888,
      got.complete,
    );
    final under = await got.future;
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec)..drawImage(under, ui.Offset.zero, ui.Paint());
    words.paint(
      c,
      ui.Rect.fromLTWH(0, -y.toDouble(), p.w.toDouble(), p.h.toDouble()),
    );
    final out = await rec.endRecording().toImage(p.w, rows);
    under.dispose();
    final d = await out.toByteData();
    out.dispose();
    if (d != null) part.setAll(0, d.buffer.asUint8List());
  }
}

/// The chapter [c] as a .cbz in [target], the translation into [lang] drawn
/// on its pages; pages without words go as they are.
Future<void> chapterWithWords(
  Vault v,
  Chapter c,
  String lang,
  File target, {
  void Function(int page, int of)? step,
}) async {
  final z = await PageZip.open(sealed(v, c.att));
  final w = await readWords(v, c, lang);
  final pages = z.pages();
  final out = await ZipOut.create(target);
  var whole = false;
  try {
    for (final (i, e) in pages.indexed) {
      step?.call(i + 1, pages.length);
      final l = [
        for (final b in w?.pages[wordsKey(e)] ?? const <PageBubble>[])
          if (b.on && b.out.isNotEmpty) b,
      ];
      final raw = await z.read(e);
      final name = e.name.split('/').last;
      final dot = name.lastIndexOf('.');
      // What moves would stand still with words on it.
      final drawn = l.isEmpty || isMoving(raw)
          ? null
          : await pageWithWords(raw, await z.sizeOf(e) ?? (1, 1), l);
      final no = '${i + 1}'.padLeft(4, '0');
      await out.addBytes(
        '$no${drawn != null
            ? '.jpg'
            : dot < 0
            ? ''
            : name.substring(dot)}',
        drawn ?? raw,
      );
    }
    whole = true;
  } finally {
    await out.close(whole: whole);
  }
}
