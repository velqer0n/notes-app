import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../services/background_work.dart';

import '../core/image_size.dart';
import '../data/episodes.dart';
import '../data/models.dart';
import '../data/settings.dart' show PosterSource, posterSources;
import '../data/shikimori.dart';
import '../data/templates.dart';
import '../data/title_parts.dart';
import '../data/vault.dart';
import '../services/platform_services.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart' show pickFolder;
import 'dialogs/selection_info.dart' show selectionContents;
import 'navigation.dart' show openNode;
import 'poster_offers.dart';
import 'shikimori_import.dart';

/// What the library update did.
class LibraryReport {
  int titles = 0;
  int about = 0;
  int posters = 0;

  /// New posters waiting for a yes beside the ones they would replace.
  int offered = 0;
  int released = 0;
  int dates = 0;
  int extras = 0;

  /// Seasons, films and extras that came out or were announced since.
  int added = 0;

  /// Single films and seasons that got their card.
  int cards = 0;
  bool stopped = false;
  bool offline = false;

  /// It got to fetching the full-size posters that stood in at the end.
  bool late = false;

  /// Titles to go through, and how far it got.
  int total = 0;
  int reached = 0;

  /// What changed, title by title: note id → (title, lines).
  final changes = <String, (String, List<String>)>{};

  /// What was looked at and left as it was, with why (no better poster
  /// on the sites asked), title by title.
  final kept = <String, (String, List<String>)>{};

  /// Every title gone through, in order: note id → its name.
  final seen = <String, String>{};

  void note(Node t, String what) =>
      (changes[t.id] ??= (t.displayTitle, <String>[])).$2.add(what);

  void keep(Node t, String what) =>
      (kept[t.id] ??= (t.displayTitle, <String>[])).$2.add(what);

  /// Titles gone through where nothing changed.
  List<String> get untouched => [
    for (final e in seen.entries)
      if (!changes.containsKey(e.key)) e.value,
  ];

  bool get any =>
      about + posters + offered + released + dates + extras + cards + added > 0;

  String get summary {
    if (offline) return 'Shikimori не ответил — проверьте интернет';
    final l = [
      if (added > 0) 'новых сезонов и допов: $added',
      if (about > 0) 'описаний частей: $about',
      if (posters > 0) 'постеров: $posters',
      if (offered > 0) 'новых постеров на проверку: $offered',
      if (released > 0) 'вышло из анонсов: $released',
      if (dates > 0) 'дат анонсов: $dates',
      if (extras > 0) 'сезонов и допов разложено: $extras',
      if (cards > 0) 'карточек фильма или сезона: $cards',
    ];
    // All titles gone through: the stop came on the posters at the end
    // («на 1 из 1» read as if nothing was done).
    final at = reached >= total
        ? 'на докачке постеров, все тайтлы пройдены'
        : 'на $reached из $total';
    if (stopped && l.isEmpty) {
      return 'Остановлено $at — изменений пока нет';
    }
    final head = stopped ? 'Остановлено $at. ' : '';
    final misses = kept.values.fold(0, (n, k) => n + k.$2.length);
    final one = seen.length == 1 ? '«${seen.values.single}»: ' : '';
    final all = seen.length == 1 ? '' : ' (${titlesWord(total)})';
    if (l.isEmpty) {
      return misses == 0
          ? '$headВсё уже на месте$all'
          : '$head$oneизменений нет, оставлено как было: '
                '$misses$all';
    }
    final where = seen.length == 1
        ? one
        // Titles with a change of any kind (a poster from the very end
        // counts too: «в 0 тайтлах — постеров: 1» no more).
        : 'Обновлено в ${titlesWord(max(titles, changes.length), inWhich: true)} — ';
    return '$head$where${l.join(', ')}'
        '${misses > 0 ? '; оставлено как было: $misses' : ''}';
  }
}

/// «1 тайтл», «3 тайтла», «5 тайтлов»; [inWhich]: «в 1 тайтле», «в 3
/// тайтлах».
String titlesWord(int n, {bool inWhich = false}) {
  final m10 = n % 10, m100 = n % 100;
  final one = m10 == 1 && m100 != 11;
  if (inWhich) return '$n ${one ? 'тайтле' : 'тайтлах'}';
  final few = m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14);
  return '$n ${one ? 'тайтл' : (few ? 'тайтла' : 'тайтлов')}';
}

/// Pictures narrower than this are too small for a poster.
const _smallPoster = smallPosterWidth;

/// Brings every anime from Shikimori up to date without touching what is
/// yours: only what is empty is filled. New seasons, films and extras are
/// added (see [_newParts]). Parts get their descriptions,
/// announcements their dates (or become released), missing or small
/// posters a full-size one, and parts nobody marked by hand go to the
/// main story or the extras by Shikimori's sequel chain. The order of the
/// parts, scores, what was watched, your own pictures and ticks stay.
Future<LibraryReport> refreshLibrary(
  Vault vault,
  PlatformServices s, {
  Iterable<Node>? only,
  void Function(String)? onStep,
  // Asked by hand («Заменить на большие»): each poster is tried now, not
  // skipped for a day after a miss or for a line that cut it before.
  bool force = false,
}) async {
  final r = LibraryReport();
  bool anime(Node n) =>
      n.data['template'] == 'title' &&
      (ShikiRef.parse(n.data['shiki'])?.manga == false);
  final titles = [
    for (final n in only ?? vault.everyNote)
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
  Future<bool> ask(Iterable<int> some) async {
    try {
      await Future.delayed(shikiPause);
      now.addAll(
        parseShikiNow(await shikiPost(s, shikiGraphqlUrl, shikiNowQuery(some))),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  for (var i = 0; i < ids.length; i += shikiTextBatch) {
    if (shikiStopped) break;
    onStep?.call(
      'Shikimori: ${i + 1}–${min(i + shikiTextBatch, ids.length)} '
      'из ${ids.length}…',
    );
    final some = ids.skip(i).take(shikiTextBatch).toList();
    if (await ask(some)) continue;
    // One at a time: a long description may be what did not get through.
    for (final id in some) {
      if (shikiStopped) break;
      if (!await ask([id])) failed++;
    }
  }
  if (now.isEmpty && failed > 0) {
    r.offline = true;
    return r;
  }
  _late.clear();
  r.total = titles.length;
  var i = 0;
  for (final t in titles) {
    i++;
    r.reached = i - 1;
    if (shikiStopped) {
      r.stopped = true;
      break;
    }
    onStep?.call('$i из ${titles.length}: ${t.displayTitle}');
    r.seen[t.id] = t.displayTitle;
    if (now[ShikiRef.parse(t.data['shiki'])!.id] == null) {
      r.keep(t, 'Shikimori ничего о нём не прислал — пропущен');
    }
    final seen = t.data[shikiSeenKey];
    final seenAt = t.data[_seenAtKey];
    final changed = await _refreshTitle(vault, s, t, now, r);
    if (changed) r.titles++;
    if (changed ||
        !_sameList(seen, t.data[shikiSeenKey]) ||
        seenAt != t.data[_seenAtKey]) {
      await vault.save(t);
    }
  }
  if (!r.stopped) r.reached = titles.length;
  await _upgradeLate(vault, s, r, onStep, force: force);
  return r;
}

/// Posters another source's copy stood in for because the first source's
/// did not come in time: (note id, Shikimori's url, label, MAL id, how
/// TMDB finds it).
final _lateOf = Expando<List<(String, String, String, int?, _Tmdb?)>>();

/// This run's list: two updates at once (a fill's «Заменить на большие»
/// beside another) no longer clear each other's.
List<(String, String, String, int?, _Tmdb?)> get _late =>
    _lateOf[shikiRun] ??= [];

/// Names, year and film or not: what TMDB finds a poster by.
typedef _Tmdb = ({List<String> names, int year, bool movie});

_Tmdb? _tmdbOf(ShikiAnimeNow? x) => x == null
    ? null
    : (names: [x.russian, x.name], year: x.year, movie: x.kind == 'movie');

/// How long one such poster may take: a line that cuts it for longer
/// will not bring it whole anyway (minutes, then nothing).
const _lateLimit = Duration(seconds: 90);
const _lateAgain = Duration(days: 1);

/// After everything else: the first source's posters for those another
/// one stood in for, with no hurry now (a cutting line gets there in
/// pieces). Each replaces the stand-in as it comes; «Стоп» keeps what is
/// there.
Future<void> _upgradeLate(
  Vault vault,
  PlatformServices s,
  LibraryReport r,
  void Function(String)? onStep, {
  bool force = false,
}) async {
  final todo = List.of(_late);
  _late.clear();
  var i = 0;
  final first = posterSources.first;
  for (final (id, url, name, mal, tm) in todo) {
    i++;
    if (shikiStopped) {
      r.stopped = true;
      return;
    }
    final t = vault.get(id);
    if (t == null) continue;
    final parts = t.titleParts;
    final part = name == 'Постер'
        ? null
        : parts.where((p) => partLabel(t, p) == name).firstOrNull;
    final cur = part?.poster ?? t.gallery.firstOrNull;
    if (cur == null ||
        !(shikiPicStandIn(t, cur) ||
            (first == PosterSource.shiki && await _maybeAni(vault, t, cur)))) {
      continue;
    }
    if (first != PosterSource.shiki &&
        (first == PosterSource.tmdb ? tm == null : mal == null)) {
      continue;
    }
    onStep?.call(
      first == PosterSource.shiki
          ? 'Постеры с Shikimori в полном размере: $i из ${todo.length}…'
          : 'Постеры с ${first.label}: $i из ${todo.length}…',
    );
    // One that did not come is asked again a day later, not every time.
    final tried = t.data['shikiLateAt'];
    final at = tried is Map ? DateTime.tryParse('${tried[cur]}') : null;
    if (!force && at != null && DateTime.now().difference(at) < _lateAgain) {
      continue;
    }
    // The line cuts Shikimori right now: up to 90 s of waiting per poster
    // for nothing (it looked hung). Next time, not marked as tried.
    if (!force && first == PosterSource.shiki && s.lineCuts(url)) {
      r.keep(
        t,
        '${name == 'Постер' ? 'постер тайтла' : '$name: постер'} — большой с '
        'Shikimori не ждал: связь с ним режется, попробую в следующий раз',
      );
      continue;
    }
    r.late = true;
    s.netLog?.call(
      '«$name»: жду большую с ${first.label} (до ${_lateLimit.inSeconds} с)',
    );
    final misses = <String>[];
    final got = await _better(
      vault,
      s,
      t,
      url,
      name,
      cur,
      mal: mal,
      tm: tm,
      limit: _lateLimit,
      sources: [first],
      misses: misses,
    );
    if (got == null) {
      if (!shikiStopped) r.keep(t, _keptLine(name, true, misses));
      if (!shikiStopped) {
        t.data['shikiLateAt'] = {
          if (tried is Map) ...tried,
          cur: DateTime.now().toIso8601String(),
        };
      }
      await vault.save(t); // what was looked at is not asked again
      continue;
    }
    // Not swapped silently: shown beside the one there, for a yes.
    await offerPoster(vault, t, at: part?.id ?? '', cur: cur, got: got);
    r.offered++;
    r.note(
      t,
      first == PosterSource.shiki
          ? '$name: постер с Shikimori в полном размере — на проверку'
          : '$name: постер с ${first.label} — на проверку',
    );
    await vault.save(t);
  }
}

/// «2 сезон: постер прежний — у TMDB нет постера, у Kitsu нет постера».
String _keptLine(String label, bool had, List<String> misses) {
  final why = {...misses}.join(', ');
  final what = label == 'Постер' ? 'постер тайтла' : '$label: постер';
  return '$what ${had ? 'прежний' : 'так и не нашёлся'}'
      '${why.isEmpty ? '' : ' — $why'}';
}

/// When the franchise was last looked at for new seasons.
const _seenAtKey = 'shikiSeenAt';

bool _sameList(Object? a, Object? b) =>
    a is List && b is List && a.length == b.length && a.every(b.contains);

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

  // Seasons or extras by the sequel chain, for parts nobody marked (an
  // announcement once it is out), and what came out since.
  bool waits(TitlePart p) =>
      p.soon && (now[ShikiRef.parse(p.src)?.id]?.status ?? 'anons') == 'anons';
  final open = parts
      .where((p) => p.extraSet == null && !waits(p) && p.src.isNotEmpty)
      .toList();
  final fresh = <String>{};
  // New seasons are looked for once a week: the franchise is a request a
  // title, and a long one; parts to sort out always ask.
  final checked = DateTime.tryParse(t.str(_seenAtKey));
  final due =
      checked == null ||
      DateTime.now().difference(checked) > const Duration(days: 7);
  if ((open.isNotEmpty || (parts.isNotEmpty && due)) && !shikiStopped) {
    Object? json;
    Set<int>? story;
    try {
      await Future.delayed(shikiPause);
      json = await shikiFetch(s, shikiFranchiseUrl(self));
      story = shikiStoryIds(json, self.id);
    } catch (_) {}
    if (json != null && due) {
      t.data[_seenAtKey] = DateTime.now().toIso8601String();
      final added = await _newParts(s, t, parts, json, story, now);
      if (added.isNotEmpty) {
        applyParts(t, parts);
        parts
          ..clear()
          ..addAll(t.titleParts);
        partsChanged = true;
        for (final p in parts.where((p) => added.contains(p.id))) {
          fresh.add(p.id);
          r.added++;
          r.note(
            t,
            '${partLabel(t, p)}: добавлен'
            '${p.soon ? ', анонс${p.expected.isNotEmpty ? ' ${p.expected}' : ''}' : ''}'
            '${p.extra ? ' (доп)' : ''}',
          );
        }
      }
    }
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
    if (p.about.isEmpty && !p.noAbout && x.description.isNotEmpty) {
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
    final own = ref?.id == self.id && now[self.id]?.poster != null;
    final off = p.poster.isEmpty && p.noPoster; // taken off by hand
    if (url != null && !own && !off && !shikiStopped) {
      final has = have.contains(p.poster);
      final shiki = has ? shikiPicBig(t, p.poster, partLabel(t, p)) : null;
      final mal = ref?.id;
      final maybeAni =
          has &&
          (shikiPicStandIn(t, p.poster) ||
              (posterSources.first == PosterSource.shiki &&
                  await _maybeAni(vault, t, p.poster)));
      if (maybeAni) {
        // Only maybe smaller: tried at the end, not holding the rest up.
        _late.add((t.id, url, partLabel(t, p), mal, _tmdbOf(x)));
      } else if (!has || shiki == false && !_standInOk(t, p.poster)) {
        final misses = <String>[];
        final id = await _better(
          vault,
          s,
          t,
          url,
          partLabel(t, p),
          has ? p.poster : null,
          mal: mal,
          tm: _tmdbOf(x),
          also: now.keys,
          misses: misses,
        );
        if (id == null && !shikiStopped) {
          r.keep(t, _keptLine(partLabel(t, p), has, misses));
        }
        if (id != null && has) {
          await offerPoster(vault, t, at: p.id, cur: p.poster, got: id);
          r.offered++;
          r.note(t, '${partLabel(t, p)}: новый постер — на проверку');
          changed = true;
        } else if (id != null) {
          p.poster = id;
          r.posters++;
          if (!fresh.contains(p.id)) {
            r.note(t, '${partLabel(t, p)}: новый постер');
          }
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
    final standIn = cur != null && shikiPicStandIn(t, cur);
    var replace =
        cur == null ||
        (!standIn &&
            !_standInOk(t, cur) &&
            shikiPicBig(t, cur, 'Постер') == false);
    if (!replace) {
      try {
        final size = imageSize(await vault.readAttachment(cur));
        replace = size != null && size.$1 < _smallPoster;
      } catch (_) {}
    }
    final maybeAni =
        !replace &&
        cur != null &&
        (standIn ||
            (posterSources.first == PosterSource.shiki &&
                await _maybeAni(vault, t, cur)));
    if (maybeAni) {
      _late.add((t.id, url, 'Постер', self.id, _tmdbOf(now[self.id])));
    }
    if (replace) {
      final misses = <String>[];
      final id = await _better(
        vault,
        s,
        t,
        url,
        'Постер',
        cur,
        mal: self.id,
        tm: _tmdbOf(now[self.id]),
        also: now.keys,
        misses: misses,
      );
      if (id == null && !shikiStopped) {
        r.keep(t, _keptLine('Постер', cur != null, misses));
      }
      if (id != null && cur != null) {
        await offerPoster(vault, t, at: '', cur: cur, got: id);
        r.offered++;
        r.note(t, 'новый постер — на проверку');
        changed = true;
      } else if (id != null) {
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
    final old = <String>[];
    for (final p in ps) {
      if (ShikiRef.parse(p.src) != self || p.poster == first) continue;
      if (p.poster.isEmpty && p.noPoster) continue;
      // Its own copy of the same poster (Shikimori's or AniList's): the
      // title's one instead, the copy goes. A picture of yours stays.
      final theirs =
          !mine.contains(p.poster) ||
          shikiPicBig(t, p.poster, partLabel(t, p)) != null;
      if (!theirs) continue;
      if (mine.contains(p.poster)) old.add(p.poster);
      p.poster = first;
      set = true;
    }
    if (set) {
      t.titleParts = ps;
      for (final o in old) {
        await _dropIfShiki(vault, t, o, ps);
      }
      changed = true;
    }
  }
  if (await _dedupe(vault, t)) changed = true;
  return changed;
}

/// Parts for franchise entries that came out or were announced since the
/// note last saw the franchise ([shikiSeenKey]), put among the others in
/// Shikimori's order; [parts] gets them, their ids are returned. With no
/// such record (filled before it was kept) only the main story newer than
/// what is there and what is announced or airing: old extras left out on
/// purpose stay out. A film kept as its own title gets nothing.
Future<Set<String>> _newParts(
  PlatformServices s,
  Node t,
  List<TitlePart> parts,
  Object json,
  Set<int>? story,
  Map<int, ShikiAnimeNow> now,
) async {
  final self = ShikiRef.parse(t.data['shiki'])!;
  final all = parseShikiFranchise(json)
      .where((f) => f.kind != 'music')
      .toList();
  if (all.length < 2) return const {};
  final apart = shikiApartIds(json, self.id);
  final own = [
    for (final f in all)
      if (!apart.contains(f.ref.id)) f,
  ];
  final have = shikiPartsInNote(parts, all);
  if (have.isEmpty) return const {};
  if (have.length == 1 &&
      all.firstWhere((f) => have.containsKey(f.ref.id)).kind == 'movie') {
    return const {};
  }
  final gone = partsGone(t);
  final before = t.data[shikiSeenKey];
  final seen = before is List
      ? {
          for (final x in before)
            if (x is num) x.toInt(),
        }
      : null;
  final latest = [
    for (final f in all)
      if (have.containsKey(f.ref.id)) f.year,
  ].fold(0, max);
  bool main(ShikiItem f) =>
      !shikiRecap(f) &&
      (story?.contains(f.ref.id) ??
          const {'tv', 'movie', 'tv_special'}.contains(f.kind));
  var want = [
    for (final f in own)
      if (!have.containsKey(f.ref.id) &&
          !gone.contains(f.ref.key) &&
          !const {'cm', 'pv'}.contains(f.kind) &&
          !shikiRecap(f) &&
          (seen == null
              ? f.year == 0 || f.year >= latest
              : !seen.contains(f.ref.id)))
        f,
  ];
  // What they are now: one request for all of them.
  final ask = [
    for (final f in want)
      if (!now.containsKey(f.ref.id)) f.ref.id,
  ];
  if (ask.isNotEmpty) {
    try {
      await Future.delayed(shikiPause);
      now.addAll(
        parseShikiNow(await shikiPost(s, shikiGraphqlUrl, shikiNowQuery(ask))),
      );
    } catch (_) {
      return const {}; // next time, the franchise not marked as seen
    }
  }
  if (seen == null) {
    want = [
      for (final f in want)
        if (main(f) ||
            const {'anons', 'ongoing'}.contains(now[f.ref.id]?.status))
          f,
    ];
  }
  t.data[shikiSeenKey] = [for (final f in all) f.ref.id];
  if (want.isEmpty) return const {};

  final order = {for (var i = 0; i < all.length; i++) all[i].ref.id: i};
  final at = {for (final e in have.entries) e.value: order[e.key]!};
  final groups = shikiSeasonGroups(own);
  final added = <String>{};
  for (final f in want) {
    final x = now[f.ref.id];
    final isMain = main(f);
    final kind = shikiPartKind(f.kind, main: isMain);
    final p = TitlePart(kind: kind, src: f.ref.key);
    if (isMain == extraKinds.contains(kind)) p.extraSet = !isMain;
    final due = x?.due ?? '';
    final year = f.year > 0 ? '${f.year}' : '';
    if (x?.status == 'anons') {
      p.soon = true;
      p.out = due.length > 4 ? due : '';
      p.year = due.length >= 4 ? due.substring(0, 4) : year;
    } else {
      p.year = year.isNotEmpty || due.length < 4 ? year : due.substring(0, 4);
      final n = x?.episodes ?? 0;
      p.count = n > 0 ? n : (kind == 'Фильм' ? 1 : 0);
    }
    if ((x?.minutes ?? 0) > 0) p.minutes = x!.minutes;
    p.about = x?.description ?? '';
    if (groups[f.ref.id] case final g?) {
      p.season = g.season;
      p.name = g.name;
    }
    if (p.name.isEmpty && kind != 'Сезон') {
      p.name = shortPartName(f.title, [t.title]);
    }
    // Before the first part that comes after it on Shikimori.
    final k = order[f.ref.id]!;
    var pos = parts.indexWhere((q) => (at[q.id] ?? -1) > k);
    if (pos < 0) pos = parts.length;
    parts.insert(pos, p);
    at[p.id] = k;
    added.add(p.id);
  }
  final ordered = seasonsTogether(parts);
  numberShikiSeasons(ordered, own);
  parts
    ..clear()
    ..addAll(ordered);
  return added;
}

/// The same picture twice (a poster fetched again for a part and for the
/// title, or kept beside its new copy): one stays, shown everywhere the
/// other was. Only Shikimori's and AniList's, never two of yours.
Future<bool> _dedupe(Vault vault, Node t) async {
  final images = [
    for (final a in t.attachments)
      if (a.kind == AttachmentKind.image) a,
  ];
  if (images.length < 2) return false;
  final bytes = <String, List<int>>{};
  for (final a in images) {
    try {
      bytes[a.id] = await vault.readAttachment(a.id);
    } catch (_) {}
  }
  bool theirs(Attachment a) {
    final m = t.data['shikiImg'];
    if (m is Map && m.containsKey(a.id)) return true;
    final dot = a.name.lastIndexOf('.');
    final base = dot > 0 ? a.name.substring(0, dot) : a.name;
    return base == 'Постер' || t.titleParts.any((p) => partLabel(t, p) == base);
  }

  final gone = <String, String>{}; // copy → the one kept
  for (var i = 0; i < images.length; i++) {
    final a = images[i];
    final x = bytes[a.id];
    if (x == null || gone.containsKey(a.id)) continue;
    for (var j = i + 1; j < images.length; j++) {
      final b = images[j];
      final y = bytes[b.id];
      if (y == null || gone.containsKey(b.id) || y.length != x.length) {
        continue;
      }
      if (!theirs(b) || !_same(x, y)) continue;
      gone[b.id] = a.id;
    }
  }
  if (gone.isEmpty) return false;
  final parts = t.titleParts;
  for (final p in parts) {
    p.poster = gone[p.poster] ?? p.poster;
  }
  t.titleParts = parts;
  t.gallery = [
    ...{for (final g in t.gallery) gone[g] ?? g},
  ];
  final episodes = episodePhotoIds(t);
  for (final id in gone.keys) {
    if (episodes.contains(id)) continue;
    await vault.removeAttachment(t, id);
    final m = t.data['shikiImg'];
    if (m is Map) m.remove(id);
  }
  return true;
}

bool _same(List<int> a, List<int> b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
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

/// Kitsu's or AniList's copy [id] that is the first source's own: as good
/// as it gets, not swapped.
bool _standInOk(Node t, String id) {
  final src = shikiPicSrc(t, id);
  return src != null && src != PosterSource.shiki && src == posterSources.first;
}

/// A poster from the sources in order (Shikimori's [url], Kitsu's and
/// AniList's by MAL id [mal]) in place of [cur]: kept only when it is
/// something better — not a stand-in for one as good, and wider than
/// Shikimori's full-size [cur]. [cur] is not looked at again when nothing
/// better came.
Future<String?> _better(
  Vault vault,
  PlatformServices s,
  Node t,
  String url,
  String name,
  String? cur, {
  int? mal,
  _Tmdb? tm,
  Iterable<int> also = const [],
  Duration? limit,
  List<PosterSource>? sources,
  List<String>? misses,
}) async {
  final got = await shikiPicture(
    vault,
    s,
    t,
    url,
    name,
    backup: mal == null ? null : () => aniCover(s, mal, also: also),
    kitsu: mal == null ? null : () => kitsuCover(s, mal),
    tmdb: tm == null
        ? null
        : () => tmdbCover(s, names: tm.names, year: tm.year, movie: tm.movie),
    limit: limit,
    sources: sources,
    misses: misses,
  );
  if (got == null) return null;
  if (got.late && got.src != PosterSource.shiki) {
    _late.add((t.id, url, name, mal, tm));
  }
  var keep = cur == null;
  if (!keep) {
    if (shikiPicNoGain(t, cur, got.src)) {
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
    misses?.add('с ${got.src.label} не лучше нынешнего');
    await vault.removeAttachment(t, got.id);
    if (cur != null) {
      final seen = t.data['shikiImgSeen'];
      t.data['shikiImgSeen'] = [if (seen is List) ...seen, cur];
    }
    return null;
  }
  noteShikiPic(t, got.id, got.first, src: got.src);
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
  bool force = false,
}) async {
  final vault = context.vault;
  final services = context.services;
  // Its own «Стоп»: a fill running beside it goes on.
  final run = ShikiRun();
  vault.stopAtLock(run.stop);
  BackgroundWork.instance.run<LibraryReport>(
    services,
    'Обновление из Shikimori',
    (step) => run.run(
      () => refreshLibrary(
        vault,
        services,
        only: only,
        onStep: step,
        force: force,
      ),
    ),
    onStop: run.stop,
    summary: (r) => r.summary.split('\n').first,
    failed: (r) => r.offline,
    after: (task, r) {
      if (r.offered > 0) {
        task.actionLabel = 'СРАВНИТЬ ПОСТЕРЫ';
        task.action = (c) => openPosterOffers(c, notes: only?.toList());
        return;
      }
      task.actionLabel = 'ИТОГ';
      task.action = (c) => showDialog<void>(
        context: c,
        builder: (_) => LibraryReportDialog(report: r),
      );
    },
  );
}

/// The update's result, title by title: what changed (✓), what was looked
/// at and left as it was and why (·), and the titles where all was in
/// place. A name opens its note.
class LibraryReportDialog extends StatelessWidget {
  final LibraryReport report;
  const LibraryReportDialog({super.key, required this.report});

  @override
  Widget build(BuildContext context) {
    final r = report;
    final theme = Theme.of(context);
    final dim = TextStyle(color: theme.colorScheme.onSurfaceVariant);
    final ids = [
      for (final id in r.seen.keys)
        if (r.changes.containsKey(id) || r.kept.containsKey(id)) id,
      // Lines of titles noted outside the walk (none so far): not lost.
      for (final id in {...r.changes.keys, ...r.kept.keys})
        if (!r.seen.containsKey(id)) id,
    ];
    final calm = [
      for (final e in r.seen.entries)
        if (!r.changes.containsKey(e.key) && !r.kept.containsKey(e.key)) e,
    ];
    void open(String id) {
      final n = context.vault.get(id);
      if (n == null) return;
      // The dialog's own context is gone once it closes: the navigator's
      // stays.
      final nav = Navigator.of(context);
      nav.pop();
      openNode(nav.context, n);
    }

    Widget line(IconData icon, Color color, String text, {TextStyle? style}) =>
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Expanded(child: Text(text, style: style)),
            ],
          ),
        );

    Widget name(String id, String title) => InkWell(
      key: Key('reportTitle_$id'),
      onTap: () => open(id),
      child: Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 2),
        child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
      ),
    );

    return AlertDialog(
      title: const Text('Обновление из Shikimori'),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView(
          shrinkWrap: true,
          children: [
            Text(r.summary, key: const Key('libraryReport')),
            for (final id in ids) ...[
              name(id, (r.changes[id] ?? r.kept[id])!.$1),
              for (final l in r.changes[id]?.$2 ?? const <String>[])
                line(Icons.check, theme.colorScheme.primary, l),
              for (final l in r.kept[id]?.$2 ?? const <String>[])
                line(
                  Icons.remove,
                  theme.colorScheme.onSurfaceVariant,
                  l,
                  style: dim,
                ),
            ],
            if (calm.length == 1 && r.seen.length == 1)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  'Проверено: части, постеры, описания, анонсы и даты — '
                  'менять нечего.',
                  key: const Key('reportCalm'),
                  style: dim,
                ),
              )
            else if (calm.isNotEmpty)
              Theme(
                data: theme.copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  key: const Key('reportCalm'),
                  tilePadding: EdgeInsets.zero,
                  title: Text('Всё на месте: ${titlesWord(calm.length)}'),
                  children: [
                    for (final e in calm)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(e.value),
                        onTap: () => open(e.key),
                      ),
                  ],
                ),
              ),
            if (r.stopped && r.reached < r.total)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  'Не дошло до ${titlesWord(r.total - r.reached)} — '
                  'остановлено.',
                  style: dim,
                ),
              ),
          ],
        ),
      ),
      actions: [
        if (report.offered > 0)
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              openPosterOffers(context);
            },
            child: Text('СРАВНИТЬ ПОСТЕРЫ (${report.offered})'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    );
  }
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
