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

  /// What changed, title by title: note id → (title, lines).
  final changes = <String, (String, List<String>)>{};

  void note(Node t, String what) =>
      (changes[t.id] ??= (t.displayTitle, <String>[])).$2.add(what);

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
        r.note(t, 'карточка: ${part.kind.toLowerCase()}');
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
          r.note(
            t,
            '${partLabel(t, p)}: ${main ? 'в основную историю' : 'в допы'}',
          );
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
      r.note(t, '${partLabel(t, p)}: описание');
      partsChanged = true;
    }
    // A web series' season (ONA, the main story) written as an OVA before.
    if (x.kind == 'ona' && p.kind == 'OVA / спешл' && !p.extra) {
      p.kind = 'Сезон';
      r.note(t, '${partLabel(t, p)}: теперь «Сезон», а не «OVA / спешл»');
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
      r.note(t, '${partLabel(t, p)}: вышел, больше не анонс');
      partsChanged = true;
    } else if (p.soon) {
      final out = x.due.length > 4 ? x.due : '';
      final year = x.due.length >= 4 ? x.due.substring(0, 4) : p.year;
      if (out != p.out || year != p.year) {
        if (out.length >= p.out.length) p.out = out;
        p.year = year;
        r.dates++;
        r.note(
          t,
          '${partLabel(t, p)}: анонс — ${p.out.isNotEmpty ? _day(p.out) : year}',
        );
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
      final maybeAni = has && await _maybeAni(vault, t, p.poster);
      if (!has || shiki == false || maybeAni) {
        final mal = ref?.id;
        final id = await _better(
          vault,
          s,
          t,
          url,
          partLabel(t, p),
          has ? p.poster : null,
          backup: mal == null || maybeAni
              ? null
              : () => aniCover(s, mal, also: now.keys),
        );
        if (id != null) {
          if (has) await _dropIfShiki(vault, t, p.poster, parts);
          p.poster = id;
          r.posters++;
          r.note(t, '${partLabel(t, p)}: новый постер');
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
    final maybeAni = !replace && cur != null && await _maybeAni(vault, t, cur);
    if (replace || maybeAni) {
      final id = await _better(
        vault,
        s,
        t,
        url,
        'Постер',
        cur,
        backup: maybeAni ? null : () => aniCover(s, self.id, also: now.keys),
      );
      if (id != null) {
        final theirs = cur != null && shikiPicBig(t, cur, 'Постер') != null;
        t.gallery = [
          id,
          for (final g in gallery)
            if (!(theirs && g == cur)) g,
        ];
        if (theirs) await _dropIfShiki(vault, t, cur, t.titleParts);
        r.posters++;
        r.note(t, 'новый постер');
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
/// A picture kept as full-size that may be AniList's smaller copy (before
/// those were told apart): 460 px wide or less, not looked at yet.
Future<bool> _maybeAni(Vault vault, Node t, String id) async {
  final m = t.data['shikiImg'];
  if (m is! Map || m[id] != 1) return false;
  final seen = t.data['shikiImgSeen'];
  if (seen is List && seen.contains(id)) return false;
  try {
    final size = imageSize(await vault.readAttachment(id));
    return size != null && size.$1 <= _aniWidth;
  } catch (_) {
    return false;
  }
}

/// "2026-12-11" → "11.12.2026".
String _day(String iso) {
  final p = iso.split('-');
  return p.length == 3 ? '${p[2]}.${p[1]}.${p[0]}' : iso;
}

/// AniList's largest covers are this wide.
const _aniWidth = 460;

/// Shikimori's [url] (or [backup]'s) in place of [cur]: kept only when it
/// is something better — not AniList's for AniList's, and wider than
/// [cur]. [cur] is not looked at again when nothing better came.
Future<String?> _better(
  Vault vault,
  PlatformServices s,
  Node t,
  String url,
  String name,
  String? cur, {
  Future<String?> Function()? backup,
}) async {
  final got = await shikiPicture(vault, s, t, url, name, backup: backup);
  if (got == null) return null;
  var keep = cur == null;
  if (!keep) {
    if (got.ani && shikiPicAni(t, cur)) {
      keep = false;
    } else if (shikiPicBig(t, cur, name) == true) {
      try {
        final a = imageSize(await vault.readAttachment(cur));
        final b = imageSize(await vault.readAttachment(got.id));
        keep = a != null && b != null && b.$1 > a.$1;
      } catch (_) {}
    } else {
      keep = true;
    }
  }
  if (!keep) {
    await vault.removeAttachment(t, got.id);
    if (cur != null) {
      final seen = t.data['shikiImgSeen'];
      t.data['shikiImgSeen'] = [if (seen is List) ...seen, cur];
    }
    return null;
  }
  noteShikiPic(t, got.id, got.first && !got.ani, ani: got.ani);
  return got.id;
}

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
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                Text(r.summary, key: const Key('libraryReport')),
                for (final (name, lines) in r.changes.values) ...[
                  const SizedBox(height: 12),
                  Text(
                    name,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  for (final l in lines)
                    Padding(
                      padding: const EdgeInsets.only(left: 8, top: 2),
                      child: Text('· $l'),
                    ),
                ],
              ],
            ),
          ),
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
