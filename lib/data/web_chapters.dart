/// Chapters of a comic on a site: which links of a page lead to them, which
/// pictures of a chapter are its pages, how it is numbered.
library;

import 'manga.dart';
import 'models.dart';
import 'vault.dart';
import 'web_files.dart';
import 'web_photos.dart';

typedef WebChapterName = ({String volume, String number, String name});

final _volumeDash = RegExp(
  r'^#?(\d{1,3})\s*[-–—]\s*(\d{1,4}(?:[.,]\d{1,2})?)(?=$|[\s.:])[\s.:\-–—]*(.*)$',
);
final _dashInside = RegExp(
  r'\s(\d{1,3})\s*[-–—]\s*(\d{1,4}(?:[.,]\d{1,2})?)(?=$|[\s:])[\s:\-–—]*(.*)$',
);
final _word = RegExp(
  r'(глав|chapter|\bch\b|(^|\s)гл\b|(^|\s)том|\bvol|эпизод|episode|выпуск|часть)',
  caseSensitive: false,
);
final _inAddress = RegExp(
  r'(?:chapter|chap|ch|glava|episode|ep|c)[-_/.]?(\d{1,4}(?:[.\-_]\d{1,2})?)(?=$|[/?#.\-_])',
  caseSensitive: false,
);

String _plain(String s) {
  final d = double.tryParse(s.replaceAll(RegExp('[,_-]'), '.'));
  return d == null
      ? s
      : d == d.roundToDouble()
      ? '${d.round()}'
      : '$d';
}

String _own(String s) => s.length > 120 ? s.substring(0, 120).trim() : s;

/// What the site calls a chapter → its volume, number and name. [title], the
/// name of its page, and [url] are asked when the link says nothing.
WebChapterName webChapter(String label, {String title = '', String url = ''}) {
  final said = plainMarks(label.replaceAll(RegExp(r'\s+'), ' ').trim());
  if (_volumeDash.firstMatch(said) case final m?) {
    return (volume: _plain(m[1]!), number: _plain(m[2]!), name: _own(m[3]!));
  }
  for (final s in [said, title]) {
    // «Кано 1 - 2», where no word says which is which.
    final m = _word.hasMatch(s) ? null : _dashInside.firstMatch(s);
    if (m != null) {
      return (
        volume: _plain(m[1]!),
        number: _plain(m[2]!),
        name: _own(m[3]!.trim()),
      );
    }
    final c = s.isEmpty ? null : parseChapterName(s);
    if (c != null && c.number.isNotEmpty) {
      return (volume: c.volume, number: c.number, name: _own(c.name));
    }
  }
  // «12 Имя»: the number first and then what it is called.
  if (RegExp(r'^#?(\d{1,4}(?:[.,]\d{1,2})?)[\s.:]+(.+)$').firstMatch(said)
      case final m?) {
    return (volume: '', number: _plain(m[1]!), name: _own(m[2]!));
  }
  final at = _inAddress.allMatches(Uri.tryParse(url)?.path ?? '').lastOrNull;
  return (
    volume: '',
    number: at == null ? '' : _plain(at[1]!),
    name: _own(said),
  );
}

/// The chapter that is open: what the page calls itself, its list of
/// chapters first. [title]: its heading.
WebChapterName openChapter(String title, PageAhead a, {String url = ''}) {
  for (final s in a.names) {
    if (!_word.hasMatch(s) && !_volumeDash.hasMatch(s)) continue;
    final c = webChapter(s);
    if (c.number.isNotEmpty) return c;
  }
  return webChapter(title, url: url);
}

/// What chapters of one comic on a site have in common in their addresses;
/// null = nothing can be told by it.
String? _seriesOf(String url) {
  final u = Uri.tryParse(url);
  if (u == null || u.host.isEmpty) return null;
  final l = [
    for (final s in u.pathSegments)
      if (s.isNotEmpty) s.toLowerCase(),
  ];
  if (l.length < 2) return null;
  final last = l.removeLast().replaceAll(RegExp(r'\d+'), '#');
  final own = last.replaceAll(
    RegExp(r'(chapter|chap|ch|glava|episode|vol|tom|html?|[^a-zа-яё])'),
    '',
  );
  const plain = {
    'read', 'reader', 'chapter', 'chapters', 'manga', 'manhwa', 'comic', //
    'comics', 'view', 'online', 'ru', 'en', 'g', 'title', 'series',
  };
  if (own.length < 3 && plain.contains(l.last)) return null;
  return '${u.host}/${l.join('/')}/$last';
}

/// The comic chapters beside [url] went into before.
Node? comicFrom(Vault v, String url) {
  final want = _seriesOf(url);
  if (want == null) return null;
  Node? best;
  for (final n in v.allNotes()) {
    final web = n.data['web'];
    if (web is! Map || n.isTrashed || v.isHidden(n) || v.isBehindLock(n)) {
      continue;
    }
    if (chaptersOf(n).isEmpty) continue;
    final from = [
      for (final e in web.entries) ...[
        '${e.key}',
        if (e.value case {'got': final Map got}) ...got.keys.map((k) => '$k'),
      ],
    ];
    if (from.any((x) => x == url || _seriesOf(x) == want) &&
        (best == null || n.updatedAt.isAfter(best.updatedAt))) {
      best = n;
    }
  }
  return best;
}

/// The same for a whole list: where the others are «1 - 2 Имя», «1 Экстра» is
/// of the first volume and not the first chapter.
Map<WebFile, WebChapterName> webChapters(Iterable<WebFile> l) {
  final dashed = l.where((f) => _volumeDash.hasMatch(f.label)).length;
  final volumes = dashed * 2 > l.length;
  final out = <WebFile, WebChapterName>{};
  for (final f in l) {
    final m = volumes && !_volumeDash.hasMatch(f.label)
        ? RegExp(r'^#?(\d{1,3})\s+(\D.*)$').firstMatch(f.label)
        : null;
    out[f] = m != null
        ? (volume: _plain(m[1]!), number: '', name: _own(m[2]!.trim()))
        : webChapter(f.label, url: f.url);
  }
  return out;
}

/// Links of [pages] that lead to chapters, as they stand; empty = this is no
/// list of chapters.
List<WebFile> chapterLinks(List<WebFile> pages) {
  final by = <String, List<WebFile>>{};
  for (final f in pages) {
    if (f.page) (by[pageShape(f.url)] ??= []).add(f);
  }
  var best = const <WebFile>[];
  var most = 0;
  for (final l in by.values) {
    final numbers = <String>{};
    for (final f in l) {
      final told =
          _word.hasMatch(f.label) ||
          _volumeDash.hasMatch(f.label) ||
          RegExp(r'^#?\d{1,4}([.,]\d{1,2})?$').hasMatch(f.label) ||
          _inAddress.hasMatch(Uri.tryParse(f.url)?.path ?? '');
      if (!told) continue;
      final c = webChapter(f.label, url: f.url);
      if (c.number.isNotEmpty) numbers.add('${c.volume}:${c.number}');
    }
    // Different numbers, and most of them have one: pages of a list «1 2 3»
    // are not taken for chapters unless the address says so.
    final paging = l.every(
      (f) =>
          RegExp(r'^\d{1,3}$').hasMatch(f.label) &&
          !_inAddress.hasMatch(Uri.tryParse(f.url)?.path ?? ''),
    );
    if (paging || numbers.length < 2 || numbers.length * 2 < l.length) continue;
    if (numbers.length > most) {
      most = numbers.length;
      best = l;
    }
  }
  return best;
}

/// What an address of a chapter is known by. A site leads from a link to its
/// reader: «/readcomix/12/3456.html» and «/reader/12/3456» are one.
String chapterKey(String url) {
  final u = Uri.tryParse(url);
  if (u == null || u.host.isEmpty) return url;
  final host = u.host.replaceFirst(RegExp(r'^(www|m)\.'), '');
  final path = [
    for (final s in u.pathSegments)
      if (s.isNotEmpty) s.replaceFirst(RegExp(r'\.html?$'), ''),
  ];
  if (path.length > 2 &&
      RegExp(r'^\d{3,}$').hasMatch(path.last) &&
      RegExp(r'^\d{2,}$').hasMatch(path[path.length - 2])) {
    return '$host ${path[path.length - 2]} ${path.last}';
  }
  return '$host/${path.join('/')}${u.hasQuery ? '?${u.query}' : ''}';
}

/// The chapter of [n] that came from [url].
Chapter? cameFrom(Node n, String url) {
  final key = chapterKey(url);
  if (n.data['web'] case final Map m) {
    final ids = {
      for (final x in m.values)
        if (x is Map && x['got'] is Map)
          for (final e in (x['got'] as Map).entries)
            if (chapterKey('${e.key}') == key) e.value,
    };
    return chaptersOf(n).where((c) => ids.contains(c.id)).firstOrNull;
  }
  return null;
}

/// Whether [n] has the chapter called [c] that [url] leads to. «Экстра» of
/// one volume is not that of another, nor one that came from elsewhere.
bool inComic(Node n, String url, WebChapterName c) {
  if (c.number.isNotEmpty) {
    return chaptersOf(n).any((x) => x.isOf(c.number, c.volume, c.name));
  }
  if (c.name.isEmpty) return false;
  final key = chapterKey(url);
  final others = {
    if (n.data['web'] case final Map m)
      for (final x in m.values)
        if (x is Map && x['got'] is Map)
          for (final e in (x['got'] as Map).entries)
            if (chapterKey('${e.key}') != key) e.value,
  };
  return chaptersOf(n).any(
    (x) =>
        x.number.isEmpty &&
        x.name.toLowerCase() == c.name.toLowerCase() &&
        (x.volume == c.volume ||
            (x.volume.isEmpty || c.volume.isEmpty) && !others.contains(x.id)),
  );
}

/// Chapters of [n] that are known to have all of their pages: earlier
/// versions stopped before a site had shown them all, and did not know it.
Set<String> surelyWhole(Node n) => {
  if (n.data['web'] case final Map m)
    for (final x in m.values)
      if (x is Map && x['whole'] is List)
        for (final id in x['whole'] as List) '$id',
};

/// Those of [links] that [n] does not have, or not all pages of them.
List<WebFile> newChapters(Node? n, List<WebFile> links) {
  if (n == null) return links;
  final had = chaptersOf(n);
  final got = {
    if (n.data['web'] case final Map m)
      for (final x in m.values)
        if (x is Map && x['got'] is Map)
          for (final k in (x['got'] as Map).keys) chapterKey('$k'),
  };
  return [
    for (final MapEntry(key: f, value: c) in webChapters(links).entries)
      if ((cameFrom(n, f.url)?.lack ?? 0) > 0 ||
          !got.contains(chapterKey(f.url)) &&
              (c.number.isEmpty ||
                  !had.any((x) => x.isOf(c.number, c.volume, c.name))))
        f,
  ];
}

/// From a chapter to the page of its comic: the nearest address above it
/// that the page itself links to. Null = there is none.
String? listAbove(String chapter, List<WebFile> links) {
  String bare(String s) => s
      .split(RegExp('[?#]'))
      .first
      .replaceFirst(RegExp(r'/+$'), '')
      .replaceFirst(RegExp(r'\.html?$'), '');
  final to = {for (final f in links) bare(f.url): f.url};
  final u = Uri.tryParse(chapter);
  if (u == null || !u.hasScheme) return null;
  final parts = u.pathSegments.where((x) => x.isNotEmpty).toList();
  for (var i = parts.length - 1; i > 0; i--) {
    final at = bare(u.replace(pathSegments: parts.take(i)).toString());
    if (to[at] case final x?) return x;
  }
  return null;
}

/// The pages of a chapter among the pictures of its page. Adverts, covers of
/// others and portraits lead elsewhere or are much narrower.
List<WebPhoto> chapterPages(List<WebPhoto> l) {
  var own = [
    for (final p in l)
      if (p.page == null) p,
  ];
  if (own.length < 3 && own.length * 2 < l.length) own = [...l];
  final wide = [
    for (final p in own)
      if (p.width > 0) p.width,
  ]..sort();
  if (wide.length < 4) return own;
  final middle = wide[wide.length ~/ 2];
  return [
    for (final p in own)
      if (p.width == 0 || p.width * 2 >= middle) p,
  ];
}

/// The pages of the chapter that [g] was gathered on: without what the site
/// advises below it. The number of pages it names itself decides.
List<WebPhoto> chapterOn(WebGathering g) => g.marked
    ? chapterPages(g.photos)
    : withListed(_chapterOn(g), g.listed, all: g.photos);

/// [pages] with those of [listed], the page's own list of them, that were not
/// seen; in its order.
List<WebPhoto> withListed(
  List<WebPhoto> pages,
  List<String> listed, {
  List<WebPhoto> all = const [],
}) {
  String bare(String u) => u.split(RegExp('[?#]')).first;
  final own = {for (final u in listed) bare(u)};
  // Of the first pages alone it may not be seen that they are pages.
  if (!pages.any((p) => own.contains(bare(p.url)))) {
    final l = all.where((p) => own.contains(bare(p.url))).toList();
    if (l.isNotEmpty) pages = l;
  }
  final by = {for (final p in pages) bare(p.url): p};
  if (own.length <= by.keys.where(own.contains).length) return pages;
  final first = pages.indexWhere((p) => own.contains(bare(p.url)));
  if (first < 0) return pages;
  return [
    ...pages.take(first),
    for (final u in listed)
      by[bare(u)] ?? WebPhoto(key: bare(u), url: u, thumb: u),
    for (final p in pages.skip(first))
      if (!own.contains(bare(p.url))) p,
  ];
}

List<WebPhoto> _chapterOn(WebGathering g) {
  final all = g.photos;
  final above = [
    for (final p in all)
      if (!g.under(p)) p,
  ];
  final base = chapterPages(above.length < 3 ? all : above);
  if (base.length < 3) return base;
  final lists = <int, List<WebPhoto>>{};
  for (final p in base) {
    (lists[g.listOf(p)] ??= []).add(p);
  }
  final main = lists.values.reduce((a, b) => b.length > a.length ? b : a);
  for (final l in [base, main, chapterPages(all)]) {
    if (l.length == g.said) return l;
  }
  // A few pictures of another list are not pages; many may be the same
  // chapter put in pieces.
  return main.length * 5 >= base.length * 4 && main.length >= g.said
      ? main
      : base;
}

/// Whether [next] is the next page of the same chapter and not another one.
/// [others]: the addresses of chapters.
bool samePart(String chapter, String next, Set<String> others) {
  String bare(String s) => s.split('#').first.replaceFirst(RegExp(r'/+$'), '');
  final c = bare(chapter), n = bare(next);
  if (c == n || others.any((o) => bare(o) == n)) return false;
  if (n.startsWith('$c/') || n.startsWith('$c?') || n.startsWith('$c&')) {
    return true;
  }
  // «…/5/1» → «…/5/2», where chapters are not called so themselves.
  final tail = RegExp(r'^(.*?)(\d+)(\D*)$');
  final a = tail.firstMatch(c), b = tail.firstMatch(n);
  return a != null &&
      b != null &&
      a[1] == b[1] &&
      a[3] == b[3] &&
      int.parse(a[2]!) <= 1 &&
      !others.any((o) {
        final m = tail.firstMatch(bare(o));
        return bare(o) != c && m != null && m[1] == a[1];
      });
}
