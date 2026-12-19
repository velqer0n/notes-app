import 'package:material_ui/material_ui.dart';

import '../services/background_work.dart';

import '../core/image_size.dart';
import '../data/episodes.dart';
import '../data/models.dart';
import '../data/shikimori.dart';
import '../data/templates.dart';
import '../data/title_parts.dart';
import '../data/vault.dart';
import '../services/platform_services.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart' show pickFolder;
import 'dialogs/selection_info.dart' show selectionContents;
import 'shikimori_import.dart';

/// What the library update did.
class LibraryReport {
  int titles = 0;
  int about = 0;
  int posters = 0;
  int released = 0;
  int dates = 0;
  int extras = 0;

  /// Single films and seasons that got their card.
  int cards = 0;
  bool stopped = false;
  bool offline = false;

  bool get any => about + posters + released + dates + extras + cards > 0;

  String get summary {
    if (offline) return 'Shikimori не ответил — проверьте интернет';
    final l = [
      if (about > 0) 'описаний частей: $about',
      if (posters > 0) 'постеров: $posters',
      if (released > 0) 'вышло из анонсов: $released',
      if (dates > 0) 'дат анонсов: $dates',
      if (extras > 0) 'сезонов и допов разложено: $extras',
      if (cards > 0) 'карточек фильма или сезона: $cards',
    ];
    final head = stopped ? 'Остановлено. ' : '';
    return l.isEmpty
        ? '$headВсё уже на месте ($titles тайтлов)'
        : '$headОбновлено в $titles тайтлах — ${l.join(', ')}';
  }
}

/// Pictures narrower than this are too small for a poster.
const _smallPoster = 300;

/// Brings every anime from Shikimori up to date without touching what is
/// yours: only what is empty is filled. Parts get their descriptions,
/// announcements their dates (or become released), missing or small
/// posters a full-size one, and parts nobody marked by hand go to the
/// main story or the extras by Shikimori's sequel chain. The order of the
/// parts, scores, what was watched, your own pictures and ticks stay.
Future<LibraryReport> refreshLibrary(
  Vault vault,
  PlatformServices s, {
  Iterable<Node>? only,
  void Function(String)? onStep,
}) async {
  final r = LibraryReport();
  bool anime(Node n) =>
      n.data['template'] == 'title' &&
      (ShikiRef.parse(n.data['shiki'])?.manga == false);
  final titles = [
    for (final n in only ?? vault.allNotes())
      if (anime(n)) n,
  ];
  // Everything about all of them: a request per [shikiTextBatch] anime.
  final ids = <int>{
    for (final t in titles) ...[
      ShikiRef.parse(t.data['shiki'])!.id,
      for (final p in t.titleParts)
        if (ShikiRef.parse(p.src) case final x? when !x.manga) x.id,
    ],
  }.toList();
  final now = <int, ShikiAnimeNow>{};
  var failed = 0;
  for (var i = 0; i < ids.length; i += shikiTextBatch) {
    if (shikiStopped) break;
    onStep?.call('Shikimori: ${i ~/ 50 + 1} из ${(ids.length + 49) ~/ 50}…');
    try {
      await Future.delayed(shikiPause);
      now.addAll(
        parseShikiNow(
          await shikiPost(
            s,
            shikiGraphqlUrl,
            shikiNowQuery(ids.skip(i).take(shikiTextBatch)),
          ),
        ),
      );
    } catch (_) {
      failed++;
    }
  }
  if (now.isEmpty && failed > 0) {
    r.offline = true;
    return r;
  }
  var i = 0;
  for (final t in titles) {
    i++;
    if (shikiStopped) {
      r.stopped = true;
      break;
    }
    onStep?.call('$i из ${titles.length}: ${t.displayTitle}');
    if (await _refreshTitle(vault, s, t, now, r)) {
      r.titles++;
      await vault.save(t);
    }
  }
  return r;
}

Future<bool> _refreshTitle(
  Vault vault,
  PlatformServices s,
  Node t,
  Map<int, ShikiAnimeNow> now,
  LibraryReport r,
) async {
  var changed = false;
  final have = {for (final a in t.attachments) a.id};
  final parts = t.titleParts;
  var partsChanged = false;

  // A single film or season: its card, as a title of several has. Not
  // when the episodes written down are more than this one has (a whole
  // franchise kept as one list).
  final self = ShikiRef.parse(t.data['shiki'])!;
  final x0 = parts.isEmpty ? now[self.id] : null;
  if (now[self.id]?.minutes case final m? when m > 0) {
    if (t.data['epMin'] != m) {
      t.data['epMin'] = m;
      changed = true;
    }
  }
  if (x0 case final x?) {
    final total = progressOf(t).total;
    if (total == 0 || x.episodes == 0 || total == x.episodes) {
      final year = int.tryParse(t.str('year')) ?? 0;
      final part = singlePart(
        self,
        x.kind,
        x.episodes > 0 ? x.episodes : total,
        year,
      );
      if (part != null) {
        part.soon = x.status == 'anons';
        parts.add(part);
        r.cards++;
        partsChanged = true;
      }
    }
  }

  // Seasons or extras by the sequel chain, for parts nobody marked.
  final open = parts
      .where((p) => p.extraSet == null && !p.soon && p.src.isNotEmpty)
      .toList();
  if (open.isNotEmpty && !shikiStopped) {
    final ref = ShikiRef.parse(t.data['shiki'])!;
    Set<int>? story;
    try {
      await Future.delayed(shikiPause);
      story = shikiStoryIds(
        await shikiFetch(s, shikiFranchiseUrl(ref)),
        ref.id,
      );
    } catch (_) {}
    if (story != null) {
      for (final p in open) {
        final id = ShikiRef.parse(p.src)?.id;
        if (id == null) continue;
        final main = story.contains(id);
        if (main == extraKinds.contains(p.kind)) {
          p.extraSet = !main;
          r.extras++;
          partsChanged = true;
        }
      }
    }
  }

  for (final p in parts) {
    final ref = ShikiRef.parse(p.src);
    final x = ref == null || ref.manga ? null : now[ref.id];
    if (x == null) continue;
    if (p.about.isEmpty && x.description.isNotEmpty) {
      p.about = x.description;
      r.about++;
      partsChanged = true;
    }
    // A web series' season (ONA, the main story) written as an OVA before.
    if (x.kind == 'ona' && p.kind == 'OVA / спешл' && !p.extra) {
      p.kind = 'Сезон';
      partsChanged = true;
    }
    // Episode length for honest watch time; one set by hand stays.
    if (!p.ownMinutes && x.minutes > 0 && p.minutes != x.minutes) {
      p.minutes = x.minutes;
      partsChanged = true;
    }
    if (p.soon && x.status.isNotEmpty && x.status != 'anons') {
      // Out now: its episodes count, it can be watched.
      p.soon = false;
      p.out = '';
      if (!p.ownCount && x.episodes > 0) p.count = x.episodes;
      r.released++;
      partsChanged = true;
    } else if (p.soon) {
      final out = x.due.length > 4 ? x.due : '';
      final year = x.due.length >= 4 ? x.due.substring(0, 4) : p.year;
      if (out != p.out || year != p.year) {
        if (out.length >= p.out.length) p.out = out;
        p.year = year;
        r.dates++;
        partsChanged = true;
      }
    } else if (p.count == 0 && !p.ownCount && x.episodes > 0) {
      p.count = x.episodes;
      partsChanged = true;
    }
    // A part without a poster, or with Shikimori's small one.
    final url = x.poster;
    // The title's own part shows the title's poster (below).
    final own = ref?.id == self.id && !have.contains(p.poster);
    if (url != null && !own && !shikiStopped) {
      final has = have.contains(p.poster);
      final shiki = has ? shikiPicBig(t, p.poster, partLabel(t, p)) : null;
      if (!has || shiki == false) {
        final mal = ref?.id;
        final id = await shikiPhoto(
          vault,
          s,
          t,
          url,
          partLabel(t, p),
          backup: mal == null ? null : () => aniCover(s, mal, also: now.keys),
        );
        if (id != null) {
          noteShikiPic(t, id, true);
          if (has) await _dropIfShiki(vault, t, p.poster, parts);
          p.poster = id;
          r.posters++;
          partsChanged = true;
        }
      }
    }
  }
  if (partsChanged) {
    applyParts(t, parts);
    changed = true;
  }

  // The title's own poster: none, Shikimori's small one, or any picture
  // too narrow to look like one (yours stays, after the new one).
  final url = now[self.id]?.poster;
  if (url != null && !shikiStopped) {
    final gallery = t.gallery;
    final cur = gallery.firstOrNull;
    var replace = cur == null || shikiPicBig(t, cur, 'Постер') == false;
    if (!replace) {
      try {
        final size = imageSize(await vault.readAttachment(cur));
        replace = size != null && size.$1 < _smallPoster;
      } catch (_) {}
    }
    if (replace) {
      final id = await shikiPhoto(
        vault,
        s,
        t,
        url,
        'Постер',
        backup: () => aniCover(s, self.id, also: now.keys),
      );
      if (id != null) {
        noteShikiPic(t, id, true);
        final theirs = cur != null && shikiPicBig(t, cur, 'Постер') != null;
        t.gallery = [
          id,
          for (final g in gallery)
            if (!(theirs && g == cur)) g,
        ];
        if (theirs) await _dropIfShiki(vault, t, cur, t.titleParts);
        r.posters++;
        changed = true;
      }
    }
  }
  // The part that is the title itself shows the title's poster.
  final first = t.gallery.firstOrNull;
  if (first != null) {
    final ps = t.titleParts;
    final mine = {for (final a in t.attachments) a.id};
    var set = false;
    for (final p in ps) {
      if (ShikiRef.parse(p.src) == self && !mine.contains(p.poster)) {
        p.poster = first;
        set = true;
      }
    }
    if (set) {
      t.titleParts = ps;
      changed = true;
    }
  }
  return changed;
}

/// Removes Shikimori's old picture [id] when nothing shows it any more.
Future<void> _dropIfShiki(
  Vault vault,
  Node t,
  String id,
  List<TitlePart> parts,
) async {
  final used =
      t.gallery.contains(id) ||
      parts.where((p) => p.poster == id).length > 1 ||
      episodePhotoIds(t).contains(id);
  if (used) return;
  await vault.removeAttachment(t, id);
  final m = t.data['shikiImg'];
  if (m is Map) m.remove(id);
}

/// «Обновить из Shikimori»: runs [refreshLibrary] with a progress line and
/// says what changed.
Future<void> runLibraryRefresh(
  BuildContext context, {
  Iterable<Node>? only,
}) async {
  final vault = context.vault;
  final services = context.services;
  shikiStopped = false;
  // In the background: it can take a while for a big library.
  BackgroundWork.instance.run<LibraryReport>(
    services,
    'Обновление из Shikimori',
    (step) => refreshLibrary(vault, services, only: only, onStep: step),
    onStop: () => shikiStopped = true,
    summary: (r) => r.summary.split('\n').first,
    after: (task, r) {
      task.actionLabel = 'ИТОГ';
      task.action = (c) => showDialog<void>(
        context: c,
        builder: (c) => AlertDialog(
          title: const Text('Обновление из Shikimori'),
          content: Text(r.summary, key: const Key('libraryReport')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    },
  );
}

/// Whether [folder] holds an anime from Shikimori, anywhere inside.
bool hasShikiAnime(Vault vault, String folder) => selectionContents(vault, [
  folder,
]).any((n) => ShikiRef.parse(n.data['shiki'])?.manga == false);

/// «Обновить из Shikimori» from the settings: the user picks a folder (the
/// home screen = the whole library), then only the anime in it are asked
/// for — a big library no longer has to wait for all of it.
Future<void> pickLibraryRefresh(BuildContext context) async {
  final vault = context.vault;
  final r = await pickFolder(
    context,
    vault,
    title: 'Что обновить? (Главная — всё)',
    okLabel: 'ОБНОВИТЬ',
  );
  if (r == null || !context.mounted) return;
  final folder = r.$2;
  await runLibraryRefresh(
    context,
    only: folder == null ? null : selectionContents(vault, [folder]),
  );
}
