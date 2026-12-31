/// The poster of a comic that has none: its first page, whatever the page is
/// like.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../core/avif.dart';
import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/page_zip.dart';
import '../../data/phone_folder.dart';
import '../../data/vault.dart';
import '../../services/background_work.dart';
import '../../services/platform_services.dart';

/// Set once a poster was made by the app: taken off by hand, it stays off.
bool _bare(Node t) =>
    t.data['chapters'] != null &&
    t.data['coverMade'] != true &&
    t.data['photoId'] == null &&
    t.gallery.isEmpty &&
    !t.isTrashed &&
    chaptersOf(t).any((c) => !c.away);

/// Every comic of [v] without a poster gets one.
Future<int> coverComics(
  Vault v,
  PlatformServices s, {
  bool Function()? stopped,
}) async {
  var n = 0;
  for (final t in v.everyNote.toList()) {
    if (!_bare(t)) continue;
    if (BackgroundWork.instance.running || (stopped?.call() ?? false)) break;
    try {
      if (await coverComic(v, s, t)) n++;
    } catch (_) {
      // Pages that cannot be read: the next one.
    }
  }
  return n;
}

Future<bool> coverComic(Vault v, PlatformServices s, Node t) async {
  final temp = await s.tempDir();
  await firstPageCover(v, t, temp);
  if (t.gallery.isNotEmpty) return true;
  final c = chaptersOf(t).where((c) => !c.away).firstOrNull;
  if (c == null) return false;
  final z = await PageZip.open(sealed(v, c.att));
  for (final e in z.pages().take(3)) {
    final ui.Image picture;
    try {
      picture = await _top(await z.read(e), await z.sizeOf(e), s);
    } catch (_) {
      continue;
    }
    final data = await picture.toByteData(format: ui.ImageByteFormat.png);
    picture.dispose();
    if (data == null) continue;
    final f = File('${temp.path}/cover_${newId()}.png');
    File? small;
    try {
      await f.writeAsBytes(data.buffer.asUint8List());
      small = await s.compressImage(f);
      await keepCover(v, t, small);
      return true;
    } finally {
      for (final x in {f.path, ?small?.path}) {
        if (await File(x).exists()) await File(x).delete();
      }
    }
  }
  return false;
}

/// The page, or the top of one long as a strip.
Future<ui.Image> _top(
  Uint8List bytes,
  (int, int)? size,
  PlatformServices s,
) async {
  ui.Image? all;
  if (size case (final w, final h) when h > w * 2) {
    final got = await s.imagePart(bytes, 0, (w * 1.5).round());
    if (got != null) {
      final part = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        got.rgba,
        got.width,
        got.height,
        ui.PixelFormat.rgba8888,
        part.complete,
      );
      all = await part.future;
    }
  }
  if (all == null) {
    final codec = await ui.instantiateImageCodec(await drawable(bytes));
    all = (await codec.getNextFrame()).image;
    codec.dispose();
  }
  final w = all.width.toDouble();
  final h = all.height > all.width * 2 ? w * 1.5 : all.height.toDouble();
  final k = math.min(1.0, 1000 / w);
  final to = ui.Size((w * k).ceilToDouble(), (h * k).ceilToDouble());
  final rec = ui.PictureRecorder();
  ui.Canvas(rec).drawImageRect(
    all,
    ui.Rect.fromLTWH(0, 0, w, h),
    ui.Offset.zero & to,
    ui.Paint()..filterQuality = ui.FilterQuality.medium,
  );
  final out = await rec.endRecording().toImage(
    to.width.toInt(),
    to.height.toInt(),
  );
  all.dispose();
  return out;
}
