/// Makes a whole chapter out of several incomplete ones ([wholeOrder]). The
/// ones it is made of stay.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../data/comic_info.dart' show isComicInfo;
import '../data/manga.dart';
import '../data/models.dart';
import '../data/page_fix.dart';
import '../data/page_zip.dart';
import '../data/phone_folder.dart' show putChapter, sealed;
import '../data/variants.dart' show changesOf, longSide;
import '../data/vault.dart';
import '../data/whole_comic.dart';
import 'platform_services.dart';

class WholeMade {
  /// Null = nothing was made.
  final Chapter? chapter;
  final WholeOrder order;

  /// What it was made of, as [WholeOrder] counts them.
  final List<Chapter> from;
  const WholeMade(this.chapter, this.order, this.from);
}

/// Null = stopped, or some of [ids] are not here any more.
Future<WholeMade?> makeWhole(
  Vault v,
  PlatformServices s,
  Node n,
  List<String> ids, {
  void Function(String line, double share)? progress,
  bool Function()? stopped,
}) async {
  bool stop() => v.isDisposed || (stopped?.call() ?? false);
  final by = {for (final c in chaptersOf(n)) c.id: c};
  final list = [for (final id in ids) ?by[id]];
  if (list.length != ids.length || list.any((c) => c.away)) return null;
  try {
    final zips = [for (final c in list) await PageZip.open(sealed(v, c.att))];
    final pages = [for (final z in zips) z.pages()];
    final all = pages.fold(0, (a, l) => a + l.length);
    var done = 0;
    final looks = <List<int?>>[];
    for (final (i, z) in zips.indexed) {
      final l = <int?>[];
      for (final e in pages[i]) {
        if (stop()) return null;
        l.add((await lookAtPage(PageSource.of(z, e))).hash);
        progress?.call('Смотрю страницы: ${++done} из $all', done / all * 0.4);
      }
      looks.add(l);
    }
    Future<Uint8List> read(PartPage x) => zips[x.$1].read(pages[x.$1][x.$2]);
    var compared = 0;
    final order = await wholeOrder(looks, (a, b) async {
      progress?.call(
        'Сверяю страницы: ${++compared}',
        0.4 + 0.4 * (compared / all).clamp(0, 1),
      );
      final c = await changesOf(await read(a), await read(b));
      return c == null || c.other
          ? PageLike.other
          : c.moved || c.places.isNotEmpty
          ? PageLike.changed
          : PageLike.same;
    }, stopped: stop);
    if (stop()) return null;
    // The longest one had it all.
    if (order.places.length == pages[order.files.first].length) {
      return WholeMade(null, order, list);
    }

    final f = File('${(await s.tempDir()).path}/whole_${newId()}.cbz');
    try {
      final out = await ZipOut.create(f);
      var ok = false;
      try {
        final base = zips[order.files.first];
        // What the file says of itself: also how many pages there must be.
        for (final e in base.entries) {
          if (isComicInfo(e.name) && e.size < 1 << 20) {
            await out.addBytes(p.posix.basename(e.name), await base.read(e));
          }
        }
        for (final (i, place) in order.places.indexed) {
          if (stop()) return null;
          Uint8List? best;
          var name = '', side = -1;
          for (final x in place) {
            Uint8List b;
            var w = 0;
            try {
              b = await read(x);
              if (looks[x.$1][x.$2] != null) w = await longSide(b);
            } catch (_) {
              continue;
            }
            // The biggest of the same pictures.
            if (w < side || w == side && b.length <= (best?.length ?? 0)) {
              continue;
            }
            best = b;
            side = w;
            name = pages[x.$1][x.$2].name;
          }
          if (best == null) continue;
          await out.addBytes(
            '${'${i + 1}'.padLeft(4, '0')}${p.extension(name)}',
            best,
          );
          progress?.call(
            'Собираю: ${i + 1} из ${order.places.length}',
            0.8 + 0.2 * (i + 1) / order.places.length,
          );
        }
        ok = true;
      } finally {
        await out.close(whole: ok);
      }
      final got = await v.importFile(f);
      final now = v.isDisposed ? null : v.get(n.id);
      if (now == null) {
        if (!v.isDisposed) await v.store.deleteAttachment(got.id);
        return null;
      }
      final names = {for (final c in chaptersOf(now)) c.name};
      var name = 'Собрано целиком';
      for (var k = 2; names.contains(name); k++) {
        name = 'Собрано целиком ($k)';
      }
      final c = Chapter(
        id: newId(),
        name: name,
        strip: list[order.files.first].strip,
      );
      await putChapter(v, now, c, got);
      return WholeMade(c, order, list);
    } finally {
      if (await f.exists()) await f.delete();
    }
  } finally {
    SealedSource.forget();
  }
}
