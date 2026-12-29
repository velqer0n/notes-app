/// What was left in the middle, for «Продолжить» on the home screen: a
/// comic, a story, a long video. Titles «В процессе» are there by
/// themselves (continue_strip.dart).
library;

import 'dart:async';

import 'day_log.dart';
import 'file_place.dart';
import 'manga.dart';
import 'models.dart';
import 'pdf_pages.dart' show PdfPlace, isPdf;
import 'story.dart';
import 'templates.dart' show storyRead;
import 'vault.dart';

class LeftOff {
  final RecentShown it;

  /// Where exactly: «Глава 5 · стр. 12», «с 12:30».
  final String where;

  /// 0…1, null when nobody can say.
  final double? share;

  /// The chapter to open, for a comic.
  final Chapter? next;
  const LeftOff(this.it, this.where, {this.share, this.next});

  bool get isFile => it.file != null;

  /// Looked at, not read.
  bool get isVideo => it.file?.kind == AttachmentKind.video;
  bool get isSound => it.file?.kind == AttachmentKind.audio;
  String get kind => isVideo
      ? 'Видео'
      : isSound
      ? 'Звук'
      : isFile
      ? (isPdf(it.file!) ? 'PDF' : 'Книга')
      : next != null
      ? 'Комикс'
      : 'Рассказ';
  String get key => isFile ? it.file!.id : it.note.id;
}

String clockOf(Duration d) {
  final s = d.inSeconds, two = (s % 60).toString().padLeft(2, '0');
  final h = s ~/ 3600, m = s ~/ 60 % 60;
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$two' : '$m:$two';
}

const _over = {storyRead, 'Завершено', 'Брошено', 'Отложено'};

/// Newest first. From «Недавнее», so nothing behind a password; [but] are
/// the notes shown already.
List<LeftOff> leftOff(Vault v, {Set<String> but = const {}, int most = 8}) {
  final out = <LeftOff>[];
  final seen = <String>{};
  for (final r in recentOf(v)) {
    final x = _left(v, r, but);
    if (x == null || !seen.add(x.key)) continue;
    final off = v.log.left[x.key];
    if (off != null && r.item.at.millisecondsSinceEpoch <= off) continue;
    out.add(x);
    if (out.length == most) break;
  }
  return out;
}

LeftOff? _left(Vault v, RecentShown r, Set<String> but) {
  final n = r.note;
  if (n.data['homeOff'] == 'all') return null;
  if (r.file case final f?) {
    final at = v.media.resume[f.id];
    if (at != null) {
      // A song is not something left in the middle.
      return f.kind == AttachmentKind.audio && at < 180000
          ? null
          : LeftOff(r, 'с ${clockOf(Duration(milliseconds: at))}');
    }
    if (f.kind != AttachmentKind.file) return null;
    if (isPdf(f)) {
      final p = PdfPlace.read(n, f.id);
      return p.page < 2 || p.page >= p.of
          ? null
          : LeftOff(r, 'страница ${p.page} из ${p.of}', share: p.page / p.of);
    }
    final b = FilePlace.read(n, f.id);
    return b == null || b.over
        ? null
        : LeftOff(
            r,
            b.of > 1 ? b.said : 'с того же места',
            share: b.of > 1 ? b.part / b.of : null,
          );
  }
  if (but.contains(n.id) || _over.contains(n.data['status'])) return null;
  if (r.chapter != null) {
    final next = nextChapter(n);
    if (next == null) return null;
    final all = chaptersOf(n), at = mangaPlace(n);
    return LeftOff(
      r,
      at != null && at.chapter == next.id && at.page > 0
          ? '${next.label} · стр. ${at.page + 1}'
          : next.label,
      share: all.where((c) => c.read).length / all.length,
      next: next,
    );
  }
  if (!isStory(n)) return null;
  final at = placeOf(n);
  if (at == null) return null;
  final parts = storyParts(n);
  final i = parts.indexWhere((s) => s.id == at.part);
  if (i < 0) return null;
  final name = parts[i].title.trim();
  return LeftOff(
    r,
    name.isNotEmpty
        ? name
        : parts.length > 1
        ? 'часть ${i + 1} из ${parts.length}'
        : 'с того же места',
    share: parts.length < 2 ? null : i / parts.length,
  );
}

/// Off the home screen until it is opened again.
void takeOffLeft(Vault v, LeftOff x, {bool back = false}) {
  final id = x.key;
  v.log.left = {
    for (final e in v.log.left.entries)
      if (e.key != id && v.log.left.length < 200) e.key: e.value,
    if (!back) id: x.it.item.at.millisecondsSinceEpoch,
  };
  unawaited(v.saveLog());
  v.notifyListeners();
}
