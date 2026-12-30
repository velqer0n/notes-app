import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/bspatch.dart' show sha256Hex;
import '../data/ages.dart';
import '../data/manga.dart';
import '../data/models.dart';
import '../data/page_zip.dart';
import '../data/phone_folder.dart' show sealed;
import '../data/photo_look.dart';
import '../data/vault.dart';
import 'age_net.dart';
import 'background_work.dart';
import 'platform_services.dart';

/// Marks pictures, videos and chapters as ordinary, 16+ or 18+. What has a
/// mark of the user's, or was looked at, is never looked at again by itself.
class AgeCheck extends ChangeNotifier {
  AgeCheck._(this.vault);
  static final _of = Expando<AgeCheck>();
  static AgeCheck of(Vault v) => _of[v] ??= AgeCheck._(v);

  final Vault vault;
  WorkTask? task;
  bool get working => task?.running ?? false;

  /// In the settings of the notebook.
  static const newKey = 'agesNew', videoKey = 'agesVideo';

  /// Whether new files are looked at as they come.
  bool get auto => vault.settings.views[newKey] != false;
  bool get videos => vault.settings.views[videoKey] != false;

  /// Did not open in this session: not tried in a ring.
  final _failed = <String>{};

  /// How many frames of a video, and pages of a chapter at first.
  static const frames = 12, firstPages = 16;

  /// What may be looked at: nothing deleted, behind a password or in a
  /// closed album. By file, the newest first; [Chapter] for a comic's.
  Map<String, (Node, Attachment, Chapter?)> files() {
    final off = vault.closedMedia;
    final l = <(Node, Attachment, Chapter?)>[];
    for (final n in vault.everyNote) {
      final chapters = {for (final c in chaptersOf(n)) c.att: c};
      for (final a in n.attachments) {
        if (off.contains(a.id) || !AgeView.asks(a, chapters.keys.toSet())) {
          continue;
        }
        l.add((n, a, chapters[a.id]));
      }
    }
    l.sort((x, y) => y.$2.createdAt.compareTo(x.$2.createdAt));
    return {for (final x in l) x.$2.id: x};
  }

  bool _toLook(Attachment a) =>
      !_failed.contains(a.id) &&
      (videos || a.kind != AttachmentKind.video) &&
      vault.media.ages[a.id] == null &&
      vault.store.attachmentFile(a.id).existsSync();

  /// Looked at as a whole only: the parts are still to come.
  bool _toFinish(Attachment a) {
    final m = vault.media.ages[a.id];
    return m != null && m.by != AgeBy.own && !m.full && !_failed.contains(a.id);
  }

  /// How many were never looked at, and how many only once over.
  ({int first, int parts}) left() {
    var first = 0, parts = 0;
    for (final (_, a, _) in files().values) {
      if (_toLook(a)) {
        first++;
      } else if (_toFinish(a)) {
        parts++;
      }
    }
    return (first: first, parts: parts);
  }

  /// What there is to look at in [nodes] and in the folders of them: not
  /// looked at yet, and with a mark of the app. The user's own marks stay.
  ({Set<String> fresh, Set<String> known}) inside(Iterable<Node> nodes) {
    final top = {for (final n in nodes) n.id};
    final fresh = <String>{}, known = <String>{};
    final under = <String, bool>{};
    for (final (n, a, _) in files().values) {
      if (!(under[n.id] ??=
          top.contains(n.id) ||
          vault.path(n.parentId).any((f) => top.contains(f.id)))) {
        continue;
      }
      final m = vault.media.ages[a.id];
      if (m?.by == AgeBy.own ||
          !vault.store.attachmentFile(a.id).existsSync()) {
        continue;
      }
      (m == null || !m.full ? fresh : known).add(a.id);
    }
    return (fresh: fresh, known: known);
  }

  /// Waiting for the user's word.
  List<(Node, Attachment)> unsure() => [
    for (final (n, a, _) in files().values)
      if (vault.media.ages[a.id]?.by == AgeBy.unsure) (n, a),
  ];

  /// Those that came just now ([since] on), when it is allowed and the
  /// networks are here.
  Future<void> lookAtNew(PlatformServices s, DateTime since) async {
    if (working || !auto || vault.isDisposed) return;
    final part = AgePart.instance;
    if (part.dir == null) await part.look(s);
    if (!part.ready || working || vault.isDisposed) return;
    final l = [
      for (final (_, a, _) in files().values)
        if ((!a.createdAt.isBefore(since) || vault.newLooks.contains(a.id)) &&
            _toLook(a))
          a.id,
    ];
    if (l.isEmpty) return;
    // A few at once with all their parts, a shelf of them in passing.
    await run(s, only: l.toSet(), parts: l.length <= 20, now: true);
  }

  /// Looks at what was not looked at yet; [parts]: then piece by piece at
  /// what was seen only as a whole. [only]: at these files. [again]: even
  /// if they have a mark. [chosen]: by the user, so videos too, and those
  /// that did not open. [night]: waits for the night and the charger;
  /// [now]: for nothing.
  Future<void> run(
    PlatformServices s, {
    bool parts = true,
    Set<String>? only,
    bool again = false,
    bool chosen = false,
    bool night = false,
    bool now = false,
  }) async {
    if (working) return;
    final part = AgePart.instance;
    if (part.dir == null) await part.look(s);
    if (!part.ready || working || vault.isDisposed) return;
    final all = files();
    final mine = [
      for (final e in all.values)
        if (only == null || only.contains(e.$2.id)) e,
    ];
    if (again || chosen) _failed.removeAll(mine.map((e) => e.$2.id));
    final first = [
      for (final e in mine)
        if (again ||
            _toLook(e.$2) ||
            chosen && vault.media.ages[e.$2.id] == null)
          e,
    ];
    final second = [
      if (parts)
        for (final e in mine)
          if (!again && _toFinish(e.$2)) e,
    ];
    if (first.isEmpty && second.isEmpty) return;
    var stop = false;
    final work = BackgroundWork.instance;
    final t = task = work.start(
      s,
      'Смотрю возраст: обычное, 16+, 18+',
      onStop: () => stop = true,
    );
    t.now = now;
    t.wait = night ? WorkWait.night : null;
    notifyListeners();
    // By content: a picture that is here twice is looked at once.
    final known = <String, AgeMark>{};
    for (final m in vault.media.ages.values) {
      final was = known[m.sum];
      if (m.sum.isNotEmpty &&
          (was == null || m.by == AgeBy.own || m.full && !was.full)) {
        if (was?.by != AgeBy.own) known[m.sum] = m;
      }
    }
    final net = part.open();
    var done = 0, bad = 0, inRow = 0, unsaved = 0;
    var total = first.length + second.length;
    Future<bool> go() async {
      await work.turn(t);
      return !stop && !vault.isDisposed;
    }

    Future<void> save() async {
      if (unsaved == 0 || vault.isDisposed) return;
      unsaved = 0;
      await vault.saveMedia();
      notifyListeners();
    }

    try {
      final queue = [
        for (final e in first) (e, false),
        for (final e in second) (e, true),
      ];
      for (var i = 0; i < queue.length; i++) {
        final ((_, a, c), finish) = queue[i];
        if (!await go()) break;
        work.update(t, line: '$done из $total', progress: done / total);
        // The user marked it meanwhile.
        final was = vault.media.ages[a.id];
        final own = was?.by == AgeBy.own;
        if (!own || again) {
          try {
            final m = await _markOf(
              s,
              net,
              a,
              c,
              was: finish ? was : null,
              // First everything once over, then the parts.
              parts: finish || again || (only != null && parts),
              known: again ? const {} : known,
              go: go,
            );
            if (m == null) break;
            if (vault.isDisposed) break;
            // Asked to look anew at one marked by hand: that is what is
            // wanted, unless the hand came in between.
            final at = vault.media.ages[a.id];
            if (at?.by != AgeBy.own || again && identical(at, was)) {
              vault.media.ages[a.id] = m;
            }
            if (m.sum.isNotEmpty) known[m.sum] = m;
            unsaved++;
            inRow = 0;
            if (parts && !finish && !m.full) {
              queue.add((queue[i].$1, true));
              total++;
            }
          } catch (_) {
            if (vault.isDisposed) break;
            bad++;
            _failed.add(a.id);
            // The networks do not start, or there is no room.
            if (++inRow >= 5) break;
          }
        }
        done++;
        if (unsaved >= 25) await save();
      }
      await save();
      final ask = vault.isDisposed ? 0 : unsure().length;
      work.finish(
        t,
        failed: inRow >= 5,
        result: inRow >= 5
            ? 'Прервалось на $done из $total. Нажмите ещё раз, продолжится '
                  'с этого места'
            : stop
            ? 'Остановлено: $done из $total. Продолжится с этого места'
            : [
                'Проверено: ${done - bad}',
                if (bad > 0) 'не открылись: $bad',
                if (ask > 0) 'не уверен: $ask',
              ].join(', '),
      );
    } catch (_) {
      work.finish(t, failed: true, result: 'Не вышло проверить возраст');
    } finally {
      await net.close();
      SealedSource.forget();
      if (!vault.isDisposed) notifyListeners();
    }
  }

  static AgeMark _mark(AgeGuess g, {required bool full, String sum = ''}) =>
      AgeMark(g.age, g.sure ? AgeBy.sure : AgeBy.unsure, full: full, sum: sum);

  /// Null: stopped in the middle.
  Future<AgeMark?> _markOf(
    PlatformServices s,
    AgeNet net,
    Attachment a,
    Chapter? c, {
    required AgeMark? was,
    required bool parts,
    required Map<String, AgeMark> known,
    required Future<bool> Function() go,
  }) async {
    if (c != null) return _chapter(net, a, all: parts, go: go);
    if (a.kind == AttachmentKind.video) return _video(s, net, a, go);
    final b = await vault.readAttachment(a.id);
    final sum = (await _sumOf(b)).substring(0, 24);
    final same = known[sum];
    if (same != null && (same.full || !parts)) return same;
    final l = await agePictures(b);
    if (l.isEmpty) {
      // Does not open: the user says what it is.
      return AgeMark(Age.ordinary, AgeBy.unsure, full: true, sum: sum);
    }
    if (l.length > 1) {
      final g = <AgeGuess>[];
      for (final p in l) {
        if (!await go()) return null;
        g.add((await agePicture(net, p)).guess);
      }
      return _mark(ofMany(g), full: true, sum: sum);
    }
    var stopped = false;
    final r = await agePicture(
      net,
      l.single,
      parts: parts,
      whole: was == null ? null : (age: was.age, sure: was.known),
      go: () async {
        final on = await go();
        stopped = stopped || !on;
        return on;
      },
    );
    if (stopped) return null;
    return _mark(r.guess, full: r.full, sum: sum);
  }

  static Future<String> _sumOf(Uint8List b) => Isolate.run(() => sha256Hex(b));

  Future<AgeMark?> _video(
    PlatformServices s,
    AgeNet net,
    Attachment a,
    Future<bool> Function() go,
  ) async {
    final dir = await s.tempDir();
    final plain = File('${dir.path}/${a.id}_age');
    final shot = File('${dir.path}/${a.id}_age.jpg');
    try {
      await vault.exportAttachment(a.id, plain);
      final info = await s.videoInfo(plain.path);
      if (info == null || info.us <= 0) {
        return const AgeMark(Age.ordinary, AgeBy.unsure, full: true);
      }
      final g = <AgeGuess>[];
      final n = info.us < 4000000 ? 4 : frames;
      for (var i = 0; i < n; i++) {
        if (!await go()) return null;
        if (await shot.exists()) await shot.delete();
        final ok = await s.videoFrame(
          plain.path,
          Duration(microseconds: info.us * (2 * i + 1) ~/ (2 * n)),
          shot,
          side: 1400,
        );
        if (!ok || !await shot.exists()) continue;
        final p = (await agePictures(await shot.readAsBytes())).firstOrNull;
        if (p != null) g.add((await agePicture(net, p)).guess);
      }
      return _mark(
        g.length < 3 ? (age: ofMany(g).age, sure: false) : ofMany(g),
        full: true,
      );
    } finally {
      for (final f in [plain, shot]) {
        if (await f.exists()) await f.delete();
      }
    }
  }

  /// [all]: every page, some of them by parts; else a few from all over.
  Future<AgeMark?> _chapter(
    AgeNet net,
    Attachment a, {
    required bool all,
    required Future<bool> Function() go,
  }) async {
    final z = await PageZip.open(sealed(vault, a.id));
    final pages = z.pages();
    if (pages.isEmpty) {
      return const AgeMark(Age.ordinary, AgeBy.unsure, full: true);
    }
    final some = math.min(firstPages, pages.length);
    final spread = {
      for (var i = 0; i < some; i++) (i * pages.length / some).floor(),
    };
    final order = [
      ...spread,
      if (all)
        for (var i = 0; i < pages.length; i++)
          if (!spread.contains(i)) i,
    ];
    final g = <AgeGuess>[];
    for (final i in order) {
      if (!await go()) return null;
      Pixels? p;
      try {
        p = (await agePictures(await z.read(pages[i]))).firstOrNull;
      } catch (_) {
        // This page is spoiled, the others tell enough.
      }
      if (p == null) continue;
      final r = await agePicture(
        net,
        p,
        parts: all && spread.contains(i),
        go: go,
      );
      g.add(r.guess);
      if (g.where((x) => x.sure && x.age == Age.adult).length >= 2) {
        return const AgeMark(Age.adult, AgeBy.sure, full: true);
      }
    }
    if (g.isEmpty) return const AgeMark(Age.ordinary, AgeBy.unsure, full: true);
    return _mark(ofMany(g), full: all || order.length == pages.length);
  }
}
