/// Photos of a site into a note: asked for as the browser would, in their
/// order, in the background.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../data/models.dart';
import '../../data/page_zip.dart' show crc32;
import '../../data/variants.dart' show samePicture;
import '../../data/vault.dart';
import '../../data/web_left.dart';
import '../../data/web_photos.dart';
import '../../data/web_ways.dart' show whyNot;
import '../../services/background_work.dart';
import '../../services/platform_services.dart';
import '../../services/web_page.dart';
import '../navigation.dart';
import '../widgets/similar_media.dart';

/// Asks a site for files in the name of the page they were seen on.
class WebAsker {
  final PlatformServices services;
  final String agent, referer;

  /// The page they stand on, while it is open: what the site gives to nobody
  /// but the browser is taken from there.
  final WebPage? page;
  WebAsker(this.services, this.agent, this.referer, {this.page});

  /// The same for another page of the site.
  WebAsker at(String address) =>
      WebAsker(services, agent, address, page: page).._kept = _kept;

  /// Pictures the page made itself: it drops them when it goes on.
  var _kept = <String, File>{};
  Future<void> keep(WebPhoto w) async {
    for (final u in {w.url, w.thumb}) {
      if (!isOwnOfPage(u) || _kept.containsKey(u)) continue;
      final b = await page?.picture(u);
      if (b == null) continue;
      final f = File(p.join((await services.tempDir()).path, 'own_${newId()}'));
      await f.writeAsBytes(b);
      _kept[u] = f;
    }
  }

  /// The site refused the app and gave the same to the browser.
  var _viaPage = 0;

  /// [get] for a picture: what does not come so is taken from the page.
  Future<WebAnswer> picture(
    String url, {
    int tries = 5,
    bool Function()? stopped,
  }) async {
    if (isOwnOfPage(url)) {
      final f = _kept[url];
      final b = f != null && await f.exists()
          ? await f.readAsBytes()
          : await page?.picture(url, stopped: stopped);
      return b == null ? WebAnswer(404, Uint8List(0)) : WebAnswer(200, b);
    }
    Future<WebAnswer?> shown() async {
      final pg = page;
      if (pg == null || pg.gone) return null;
      final b = await pg.picture(url, stopped: stopped);
      return b != null && pictureEnding(b) != null ? WebAnswer(200, b) : null;
    }

    if (_viaPage > 2) {
      if (await shown() case final a?) return a;
    }
    WebAnswer? a;
    Object? failed;
    try {
      a = await get(
        url,
        tries: page == null || page!.gone ? tries : math.min(tries, 3),
        stopped: stopped,
      );
      if (a.ok && pictureEnding(a.bytes) != null) return a;
    } catch (e) {
      failed = e;
    }
    if (!(stopped?.call() ?? false)) {
      if (await shown() case final b?) {
        _viaPage++;
        return b;
      }
    }
    if (a == null) throw failed!;
    return a;
  }

  /// Waits and asks again while the line is down or the site is busy.
  Future<WebAnswer> get(
    String url, {
    int tries = 5,
    bool Function()? stopped,
  }) async {
    for (var i = 1; ; i++) {
      WebAnswer? a;
      try {
        a = await services.fetchWeb(url, agent: agent, referer: referer);
        final busy = a.status == 429 || a.status >= 500;
        if (!busy || i >= tries) return a;
      } catch (_) {
        if (i >= tries) rethrow;
      }
      final wait = math.min(60, math.max(a?.wait ?? 0, 1 << i));
      for (var n = 0; n < wait * 4; n++) {
        if (stopped?.call() ?? false) return WebAnswer(0, Uint8List(0));
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
  }

  /// The biggest copy the site gives; null = none came. [status]: what it
  /// said last.
  Future<(Uint8List, String)?> photo(
    WebPhoto w, {
    bool openPage = false,
    bool Function()? stopped,
    void Function(int status)? status,
  }) async {
    var urls = isOwnOfPage(w.url) ? [w.url] : biggerOf(w.url);
    if (openPage && w.page != null) {
      final a = await get(w.page!, stopped: stopped);
      final s = a.ok
          ? photoOnPage(utf8.decode(a.bytes, allowMalformed: true), w.page!)
          : null;
      if (s != null) urls = {...biggerOf(s), ...urls}.toList();
    }
    for (final u in urls) {
      final a = u == urls.last
          ? await picture(u, stopped: stopped)
          // A guess at a bigger one is not worth waiting for.
          : await get(u, tries: 2, stopped: stopped);
      status?.call(a.status);
      final ext = a.ok ? pictureEnding(a.bytes) : null;
      if (ext != null) return (a.bytes, ext);
      if (stopped?.call() ?? false) return null;
    }
    return null;
  }
}

/// Which photos of a site are here already: by the photo's own page if it
/// was taken before, else by how it looks.
class WebTwins {
  final Vault v;
  WebTwins(this.v);

  /// Taken from this page once, still here or not.
  static Map<String, String> takenFrom(Node? n) => {
    if (n?.data['web'] case final Map all)
      for (final page in all.values)
        if (page is Map)
          if (page['got'] case final Map got)
            for (final e in got.entries) '${e.key}': '${e.value}',
  };

  List<MapEntry<String, int>>? _prints;

  /// Prints of the photos of [first] are made if they are not yet.
  Future<void> ready(Node? first, {bool Function()? stopped}) async {
    if (first != null) {
      var made = false;
      for (final a in first.attachments) {
        if (a.kind != AttachmentKind.image ||
            !a.hasBlob ||
            v.media.hashes.containsKey(a.id)) {
          continue;
        }
        if (stopped?.call() ?? false) break;
        int? h;
        try {
          h = await pictureHash(await v.readAttachment(a.id));
        } catch (_) {}
        v.media.hashes[a.id] = h ?? 0;
        made = true;
      }
      if (made) await v.saveMedia();
    }
    _prints = [
      for (final (_, a) in allFiles(v))
        if (a.kind == AttachmentKind.image)
          if (v.media.hashes[a.id] case final h? when h != 0) MapEntry(a.id, h),
    ];
  }

  /// The attachment [small] shows. [closer] gives a bigger copy when the
  /// small ones agree: another variant of a drawing is no copy.
  Future<String?> find(
    Uint8List small,
    int print,
    Future<Uint8List?> Function() closer,
  ) async {
    final near = [
      for (final e in _prints ?? const <MapEntry<String, int>>[])
        if (looksSame(e.value, print, maxDiff: 5)) e.key,
    ].take(6);
    Uint8List? big;
    for (final id in near) {
      try {
        final own = await v.readAttachment(id);
        if (!await samePicture(own, small)) continue;
        big ??= await closer();
        if (big == null || await samePicture(own, big)) return id;
      } catch (_) {}
    }
    return null;
  }
}

/// How a photo got its name: by its place, so that names keep the order.
String webPhotoName(int number, int all, String ext) =>
    '${'$number'.padLeft(math.max(3, '$all'.length), '0')}$ext';

/// Takes [photos] into [n] in the background. [page]: the address they are
/// from, kept in the note, so that next time only new ones are offered.
/// What came from there already is not asked for again; [from]: how many
/// stood in the note when it began. Without [twins] the same picture of the page comes once.
WorkTask downloadWebPhotos(
  Vault v,
  WebAsker asker,
  Node n,
  String page,
  List<WebPhoto> photos, {
  bool openPages = false,
  bool twins = true,
  int? from,
}) {
  final s = asker.services;
  final work = BackgroundWork.instance;
  var stop = false, refused = 0, got = 0;
  final task = work.start(
    s,
    'Фото с сайта: ${n.displayTitle}',
    onStop: () => stop = true,
    beforeRetry: () => stop = false,
    web: true,
  );
  webGoing.add(n.id);
  var locked = false;
  v.stopAtLock(() => stop = locked = true);
  asker.page?.hold();
  // Already here, where the rest is being taken.
  final had = from == null ? const <String, String>{} : gotFrom(n, page);
  final from_ = from ?? n.attachments.length;
  final gallery = n.data['template'] != null && n.gallery.isNotEmpty;

  // The same file under another address, by its number on the page.
  final prints = <String>{};
  final again = <int>{};

  // Why those that did not come did not.
  final why = <String, int>{};
  Future<({Attachment a, String key, int i})?> one(WebPhoto w, int i) async {
    var said = 0;
    final (Uint8List, String)? r;
    try {
      r = await asker.photo(
        w,
        openPage: openPages,
        stopped: () => stop,
        status: (x) {
          said = x;
          refused = x == 401 || x == 403 ? refused + 1 : 0;
        },
      );
    } catch (_) {
      why.update(whyNot(0), (n) => n + 1, ifAbsent: () => 1);
      rethrow;
    }
    if (r == null) {
      if (!stop) why.update(whyNot(said), (n) => n + 1, ifAbsent: () => 1);
      return null;
    }
    var (bytes, ext) = r;
    if (!twins && !prints.add('${bytes.length}-${crc32(bytes)}')) {
      again.add(i);
      return null;
    }
    final temp = await s.tempDir();
    final f = File(p.join(temp.path, 'web_${newId()}$ext'));
    File? small;
    try {
      await f.writeAsBytes(bytes);
      if (v.settings.compressImages) {
        small = await s.compressImage(f);
        if (small.path != f.path) ext = p.extension(small.path);
      }
      final file = small ?? f;
      final id = await v.importFile(file);
      return (
        a: Attachment(
          id: id.id,
          kind: AttachmentKind.image,
          name: webPhotoName(from_ + i + 1, from_ + photos.length, ext),
          size: id.size,
          createdAt: v.clock(),
        ),
        key: w.key,
        i: i,
      );
    } finally {
      if (await f.exists()) await f.delete();
      if (small != null && small.path != f.path && await small.exists()) {
        await small.delete();
      }
    }
  }

  /// By the number on the page: what came late is put where it belongs.
  final here = {for (final a in n.attachments) a.id};
  final placed = {
    for (final (i, w) in photos.indexed)
      if (had[w.key] case final id? when here.contains(id)) i: id,
  };
  // All are told apart by [had]: taken and deleted since, not wanted.
  final line = [
    for (var i = 0; i < photos.length; i++)
      if (!had.containsKey(photos[i].key)) i,
  ];
  Future<void> keep(List<({Attachment a, String key, int i})> l) async {
    if (l.isEmpty) return;
    final web = n.data['web'] = {...?(n.data['web'] as Map?)};
    final was = (web[page] as Map?) ?? const {};
    web[page] = {
      'got': {...?(was['got'] as Map?), for (final x in l) x.key: x.a.id},
    };
    final late_ = placed.keys.any((k) => k > l.first.i);
    for (final x in l) {
      placed[x.i] = x.a.id;
    }
    await v.attachAll(n, [for (final x in l) x.a], gallery: gallery);
    if (late_) {
      await v.orderAttachments(n, [
        for (final k in placed.keys.toList()..sort()) placed[k]!,
      ]);
    }
    got += l.length;
  }

  unawaited(() async {
    final missed = <(int, WebPhoto)>[];
    var gone = false;
    try {
      await keepLeft(
        v,
        n,
        WebLeft(
          address: page,
          agent: asker.agent,
          photos: photos,
          from: from_,
          openPages: openPages,
          twins: twins,
        ),
      );
    } catch (_) {
      // Only the way back to it is lost.
    }
    for (var i = 0; i < line.length && !stop; i += 3) {
      await work.webTurn(task, stopped: () => stop);
      if (stop) break;
      work.update(
        task,
        line: '$i из ${line.length}',
        progress: i / line.length,
      );
      final part = line.sublist(i, math.min(i + 3, line.length));
      final came = await Future.wait([
        for (final k in part)
          one(photos[k], k).then<({Attachment a, String key, int i})?>(
            (x) => x,
            onError: (_) => null,
          ),
      ]);
      gone = v.get(n.id) == null;
      if (gone) break;
      try {
        await keep([for (final x in came) ?x]);
      } catch (_) {
        gone = true;
        break;
      }
      for (final (j, x) in came.indexed) {
        if (x == null && !again.contains(part[j])) {
          missed.add((part[j], photos[part[j]]));
        }
      }
      if (got == 0 && refused >= 6) break;
    }
    // Closed by the lock: it is offered again after the way in.
    if (!gone && !locked) {
      try {
        await keepLeft(v, n, null);
      } catch (_) {}
    }
    final no = got == 0 && refused >= 6;
    if (!gone && !no) {
      task.retry.addAll([
        for (final (i, w) in missed)
          () async {
            final x = await one(w, i);
            if (x != null) await keep([x]);
            return x != null || again.contains(i);
          },
      ]);
    }
    if (got > 0) {
      task
        ..actionLabel = 'ОТКРЫТЬ'
        ..action = (c) => openNode(c, n);
    }
    asker.page?.release();
    webGoing.remove(n.id);
    work.finish(
      task,
      result: gone
          ? 'Заметки больше нет. Скачано: $got'
          : no
          ? 'Сайт не отдаёт эти картинки'
          : stop
          ? 'Остановлено. Скачано: $got из ${line.length}'
          : missed.isEmpty
          ? 'Скачано: $got'
                '${again.isEmpty ? '' : ', повторов пропущено: ${again.length}'}'
          : 'Скачано: $got, не дошло: ${missed.length}'
                '${why.isEmpty ? '' : ' (${why.keys.take(2).join(', ')})'}',
      failed: gone || no || !stop && missed.isNotEmpty,
    );
  }());
  return task;
}
