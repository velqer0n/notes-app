import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../core/avif.dart';
import '../services/background_work.dart';
import '../services/platform_services.dart';
import '../core/crypto.dart' show CorruptDataException;
import 'manga.dart';
import 'models.dart';
import 'page_find.dart';
import 'page_zip.dart';
import 'phone_folder.dart' show sealed;
import 'photo_look.dart';
import 'vault.dart';
import 'vault_store.dart' show writeAtomic;

/// A page of a chapter that shows what was looked for.
class FoundPage {
  final Node comic;
  final Chapter chapter;
  final int page;
  final double sure;
  final Uint8List bytes;
  const FoundPage(this.comic, this.chapter, this.page, this.sure, this.bytes);
}

/// [bytes] as points, no more than [wide] of them across: a long strip
/// keeps its detail.
Future<Pixels?> pagePixels(Uint8List bytes, int wide) async {
  try {
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(await drawable(bytes)),
      getTargetSize: (w, h) => w <= wide
          ? const ui.TargetImageSize()
          : ui.TargetImageSize(
              width: wide,
              height: math.max(1, (h * wide / w).round()),
            ),
    );
    final im = (await codec.getNextFrame()).image;
    final d = await im.toByteData();
    final p = d == null
        ? null
        : Pixels(d.buffer.asUint8List(), im.width, im.height);
    im.dispose();
    codec.dispose();
    return p;
  } catch (_) {
    return null;
  }
}

Future<Grey> _look(Pixels p) => Isolate.run(() => pageLook(p));

/// What is looked for, made grey, without the bars of a screenshot.
Future<Grey> askedLook(Pixels p) =>
    Isolate.run(() => pageLook(p, box: insideOf(p), wide: 200));

/// Tiny grey copies of the pages of all comics, a file a chapter, encrypted
/// beside the notes. Not in the copies: they can be made again.
class PageLooks extends ChangeNotifier {
  PageLooks._(this.vault);
  static final _of = Expando<PageLooks>();
  static PageLooks of(Vault v) => _of[v] ??= PageLooks._(v);

  final Vault vault;
  WorkTask? task;
  bool get working => task?.running ?? false;

  Directory get _dir => Directory('${vault.store.root.path}/looks');
  File _file(String att) => File('${_dir.path}/$att.bin');

  static List<int> _mark(Attachment a) =>
      utf8.encode('looks_${a.id}_${a.sha ?? ''}_${a.size}');

  /// Chapters that can be looked at now: nothing in the bin or behind a
  /// password.
  List<(Node, Chapter, Attachment)> chapters() => [
    for (final n in vault.all)
      if (n.data['chapters'] != null &&
          !n.isFolder &&
          !n.isTrashed &&
          !vault.isHidden(n) &&
          !vault.isBehindLock(n))
        for (final c in chaptersOf(n))
          if (!c.away)
            for (final a in n.attachments)
              if (a.id == c.att && a.hasBlob) (n, c, a),
  ];

  /// Pages of chapters not looked at yet, of all comics or of some.
  int left({bool Function(Node)? where}) {
    var sum = 0;
    // One look at the folder, not one for every chapter.
    final here = {
      if (_dir.existsSync())
        for (final f in _dir.listSync()) f.path,
    };
    for (final (n, c, a) in chapters()) {
      if (where != null && !where(n)) continue;
      if (!here.contains(_file(a.id).path)) sum += math.max(1, c.pages);
    }
    return sum;
  }

  static Uint8List _pack(List<Grey?> l) {
    final out = BytesBuilder(copy: false);
    for (final g in l) {
      final h = ByteData(4)
        ..setUint16(0, g?.w ?? 0, Endian.little)
        ..setUint16(2, g?.h ?? 0, Endian.little);
      out.add(h.buffer.asUint8List());
      if (g != null) out.add(g.px);
    }
    return out.takeBytes();
  }

  static List<Grey?> _unpack(Uint8List b) {
    final d = ByteData.sublistView(b);
    final out = <Grey?>[];
    for (var o = 0; o + 4 <= b.length;) {
      final w = d.getUint16(o, Endian.little);
      final h = d.getUint16(o + 2, Endian.little);
      o += 4;
      out.add(
        w == 0 ? null : Grey(Uint8List.sublistView(b, o, o + w * h), w, h),
      );
      o += w * h;
    }
    return out;
  }

  Future<List<Grey?>?> _read(Attachment a) async {
    final f = _file(a.id);
    if (!f.existsSync()) return null;
    try {
      return _unpack(
        await vault.cipher.decrypt(await f.readAsBytes(), aad: _mark(a)),
      );
    } catch (_) {
      // Of the file before it was changed, or damaged: made anew.
      if (!vault.isDisposed && f.existsSync()) await f.delete();
      return null;
    }
  }

  /// The files of chapters looked at since the app was started, in order.
  final fresh = <String>[];

  /// What one looks for is most often seen just now: comics opened lately go
  /// first, in them the chapters before the place where one reads, back from
  /// it, then the rest.
  List<(Node, Chapter, Attachment)> _lately(
    List<(Node, Chapter, Attachment)> all,
  ) {
    final by = <String, List<(Node, Chapter, Attachment)>>{};
    for (final x in all) {
      (by[x.$1.id] ??= []).add(x);
    }
    int opened(Node n) => vault.log.opened[n.id] ?? 0;
    final comics = by.values.toList();
    final order = {for (final (i, l) in comics.indexed) l: i};
    comics.sort((a, b) {
      final d = opened(b.first.$1).compareTo(opened(a.first.$1));
      return d != 0 ? d : order[a]!.compareTo(order[b]!);
    });
    return [
      for (final l in comics)
        ...() {
          final at = l.indexWhere((x) => x.$2.id == mangaPlace(x.$1)?.chapter);
          return at < 0
              ? l
              : [...l.sublist(0, at + 1).reversed, ...l.sublist(at + 1)];
        }(),
    ];
  }

  /// One chapter, kept when it is done. False: stopped.
  Future<bool> _chapter(Attachment a, Future<bool> Function() onPage) async {
    final z = await PageZip.open(sealed(vault, a.id));
    final out = <Grey?>[];
    for (final e in z.pages()) {
      if (!await onPage()) return false;
      Pixels? p;
      try {
        p = await pagePixels(await z.read(e), 300);
      } on CorruptDataException {
        // This page is spoiled, the others may do.
      }
      out.add(p == null ? null : await _look(p));
    }
    if (vault.isDisposed) return false;
    await _dir.create(recursive: true);
    await writeAtomic(
      _file(a.id),
      await vault.cipher.encrypt(_pack(out), aad: _mark(a)),
    );
    fresh.add(a.id);
    return true;
  }

  bool _quiet = false;

  /// Chapters just read, by their files: looked at without a word, for a
  /// screenshot of them is what is looked for next.
  Future<void> lookAt(Set<String> files) async {
    if (_quiet || working || vault.isDisposed) return;
    _quiet = true;
    try {
      for (final (_, _, a) in chapters()) {
        if (!files.contains(a.id) || _file(a.id).existsSync()) continue;
        if (!await _chapter(a, () async => !vault.isDisposed && !working)) {
          return;
        }
      }
    } catch (_) {
      // Another time, with all the others.
    } finally {
      _quiet = false;
    }
  }

  /// Looks at the pages not seen yet: goes on while the app is used, can be
  /// stopped and gone on with. [rank]: comics with a smaller number go first,
  /// those below 0 are left.
  Future<void> run(PlatformServices s, {int Function(Node)? rank}) async {
    if (working) return;
    var stop = false;
    final work = BackgroundWork.instance;
    final t = task = work.start(
      s,
      'Смотрю страницы комиксов',
      onStop: () => stop = true,
    );
    notifyListeners();
    var bad = 0, done = 0;
    final total = math.max(
      1,
      left(where: rank == null ? null : (n) => rank(n) >= 0),
    );
    try {
      await _dir.create(recursive: true);
      final files = {
        for (final n in vault.all)
          for (final a in n.attachments) '${a.id}.bin',
      };
      await for (final f in _dir.list()) {
        if (f is File && !files.contains(f.uri.pathSegments.last)) {
          await f.delete();
        }
      }
      final all = _lately(chapters());
      final order = rank == null
          ? all
          : [
              for (final k in {
                for (final x in all) rank(x.$1),
              }.toList()..sort())
                if (k >= 0)
                  for (final x in all)
                    if (rank(x.$1) == k) x,
            ];
      for (final (_, c, a) in order) {
        if (stop || vault.isDisposed) break;
        if (_file(a.id).existsSync()) continue;
        final from = done;
        try {
          final whole = await _chapter(a, () async {
            await work.turn(t);
            if (stop || vault.isDisposed) return false;
            work.update(t, line: '$done из $total', progress: done / total);
            if (done < total) done++;
            if (done % 10 == 0) notifyListeners();
            return true;
          });
          if (!whole) break;
          notifyListeners();
        } catch (_) {
          bad++;
        }
        done = math.min(total, from + math.max(1, c.pages));
      }
      work.finish(
        t,
        result: stop || vault.isDisposed
            ? 'Остановлено. Просмотренные главы второй раз не смотрю'
            : bad > 0
            ? 'Просмотрено. Не открылись главы: $bad'
            : 'Страницы просмотрены',
      );
    } catch (_) {
      work.finish(t, failed: true, result: 'Не вышло посмотреть страницы');
    } finally {
      SealedSource.forget();
      if (!vault.isDisposed) notifyListeners();
    }
  }

  /// Pages that show [asked], the surest first. [not]: the page it was taken
  /// from, a chapter's file and a number. [files]: only in these chapters,
  /// and then only what is surely it: with few pages to compare with a chance
  /// likeness seems the best.
  Future<List<FoundPage>> find(
    Pixels asked, {
    (String, int)? not,
    bool Function(Node)? where,
    Set<String>? files,
    bool Function()? stopped,
  }) async {
    bool stop() => vault.isDisposed || (stopped?.call() ?? false);
    final q = await askedLook(asked);
    final all = <String, Grey>{};
    final by = <String, (Node, Chapter, int)>{};
    for (final (n, c, a) in chapters()) {
      if (stop()) return const [];
      if (vault.isAgeOut(n) || vault.ages.files.contains(a.id)) continue;
      if (where != null && !where(n)) continue;
      if (files != null && !files.contains(a.id)) continue;
      for (final (i, g) in (await _read(a) ?? const <Grey?>[]).indexed) {
        if (g == null || not == (a.id, i)) continue;
        all['${a.id}:$i'] = g;
        by['${a.id}:$i'] = (n, c, i);
      }
    }
    if (all.isEmpty) return const [];
    final out = <FoundPage>[];
    for (final (id, at) in (await likelyPagesApart(q, all)).take(14)) {
      if (stop()) return const [];
      if (at.sure < 0.6) continue;
      final (n, c, i) = by[id]!;
      try {
        final z = await PageZip.open(sealed(vault, c.att));
        final bytes = await z.read(z.pages()[i]);
        final p = await pagePixels(bytes, wideFor(at));
        if (p == null) continue;
        final sure = (await layOpened(p, q, at)).sure;
        if (sure > 0) out.add(FoundPage(n, c, i, sure, bytes));
      } catch (_) {
        // Changed or gone since it was looked at.
      }
    }
    SealedSource.forget();
    out.sort((a, b) => b.sure.compareTo(a.sure));
    if (files != null) {
      return [
        for (final f in out)
          if (f.sure >= surePage) f,
      ];
    }
    return out.take(worthShowing([for (final f in out) f.sure])).toList();
  }
}
